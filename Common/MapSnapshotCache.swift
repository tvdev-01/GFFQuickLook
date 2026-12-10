//
//  MapSnapshotCache.swift
//
//  Reuses whole Apple Maps snapshots between routes in the same area.
//  A cached map is used when it contains the new route and is not zoomed out
//  too far for it. Images are never cropped or stitched.
//
//  The area and size are stored in the file name, so there is no index file:
//      WIDTHxHEIGHT_x_y_w_h.png     (size in points, area in MKMapPoints)
//

import AppKit
@preconcurrency import MapKit
import OSLog

actor MapSnapshotCache {

    static let shared = MapSnapshotCache()

    struct Map: @unchecked Sendable {
        let image: CGImage
        let rect: MKMapRect   // area the image really covers: project the route with this
    }

    private let maxLooseness = 1.5                    // cached map may be this much wider than ideal
    private let growth = 1.2                          // fetch a bit extra so nearby routes fit too
    private let maxAge: TimeInterval = 7 * 24 * 3600  // temporary cache only
    private let maxFiles = 200

    private let log = Logger(subsystem: "mcs.gffquicklook", category: "map-cache")
    private var pending: [(size: CGSize, rect: MKMapRect, task: Task<CGImage?, Never>)] = []

    private let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("MapSnapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// need:  the area that must be visible.
    /// ideal: the framing you would request without a cache (same aspect as size).
    func map(need: MKMapRect,
             ideal: MKMapRect,
             size: CGSize,
             timeout: TimeInterval) async -> Map? {

        let size = CGSize(width: size.width.rounded(), height: size.height.rounded())
        let widest = ideal.width * maxLooseness
        func fits(_ rect: MKMapRect) -> Bool {
            rect.contains(need) && rect.width <= widest
        }

        // Check if cached.

        if let hit = cached(size: size, where: fits) {
            log.notice("Map cache hit")
            return hit
        }

        // Check if request pending.

        if let running = pending.first(where: { $0.size == size && fits($0.rect) }) {
            log.notice("Map cache: joining request in progress")
            guard let image = await running.task.value else { return nil }
            return Map(image: image, rect: running.rect)
        }

        // Cache miss - Download.

        log.notice("Map cache miss")

        let grown = ideal.insetBy(dx: -ideal.width * (growth - 1) / 2,
                                  dy: -ideal.height * (growth - 1) / 2)

        let rect = MKMapRect(x: grown.origin.x.rounded(),
                             y: grown.origin.y.rounded(),
                             width: grown.width.rounded(),
                             height: grown.height.rounded())

        let task = Task { await Self.snapshot(rect: rect, size: size, timeout: timeout) }
        pending.append((size: size, rect: rect, task: task))
        let image = await task.value
        pending.removeAll { $0.task == task }

        guard let image else { return nil }   // failures are not cached
        store(image, size: size, rect: rect)
        return Map(image: image, rect: rect)

    }

    // Disk

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    private func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }

    private func cached(size: CGSize, where fits: (MKMapRect) -> Bool) -> Map? {

        let sizeTag = "\(Int(size.width))x\(Int(size.height))"
        var best: (url: URL, rect: MKMapRect)?

        for url in files() {
            if Date().timeIntervalSince(modified(url)) > maxAge {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 5, String(parts[0]) == sizeTag else { continue }
            let n = parts.dropFirst().compactMap { Double($0) }
            guard n.count == 4 else { continue }

            let rect = MKMapRect(x: n[0], y: n[1], width: n[2], height: n[3])
            if fits(rect), rect.width < (best?.rect.width ?? .infinity) {
                best = (url: url, rect: rect)   // tightest framing wins
            }
        }

        guard let best,
              let data = try? Data(contentsOf: best.url),
              let image = NSBitmapImageRep(data: data)?.cgImage
        else { return nil }

        return Map(image: image, rect: best.rect)

    }

    private func store(_ image: CGImage, size: CGSize, rect: MKMapRect) {

        guard let data = NSBitmapImageRep(cgImage: image)
            .representation(using: .png, properties: [:]) else { return }

        let name = "\(Int(size.width))x\(Int(size.height))"
            + "_\(Int(rect.origin.x))_\(Int(rect.origin.y))"
            + "_\(Int(rect.width))_\(Int(rect.height)).png"

        do {
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            log.error("Could not write map cache: \(error.localizedDescription)")
        }

        let oldestLast = files().sorted { modified($0) > modified($1) }
        for url in oldestLast.dropFirst(maxFiles) {
            try? FileManager.default.removeItem(at: url)
        }

    }

    // Apple Maps

    /// Returns nil if Maps fails or does not answer within `timeout`.
    private static func snapshot(rect: MKMapRect,
                                 size: CGSize,
                                 timeout: TimeInterval) async -> CGImage? {

        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.mapType = .mutedStandard
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        options.appearance = NSAppearance(named: .aqua)

        let snapshotter = MKMapSnapshotter(options: options)
        let log = Logger(subsystem: "mcs.gffquicklook", category: "map-cache")

        return await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in

            let lock = NSLock()
            var finished = false

            // Returns true only for the first caller.
            func finish(_ value: CGImage?) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return false }
                finished = true
                continuation.resume(returning: value)
                return true
            }

            snapshotter.start(with: DispatchQueue.global(qos: .userInitiated)) { snapshot, error in
                if let error {
                    log.error("Map snapshot failed: \(error)")
                }
                _ = finish(snapshot?.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if finish(nil) {
                    log.error("Map snapshot timed out after \(timeout) s")
                    snapshotter.cancel()
                }
            }

        }

    }

}
