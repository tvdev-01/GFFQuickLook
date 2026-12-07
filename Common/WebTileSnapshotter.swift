//
//  WebTileSnapshotter.swift
//  GFFQuickLook
//
//  Fetches Web Mercator (z/x/y) map tiles on demand for any location worldwide.
//  To avoid com.apple.security.temporary-exception.files.home-relative-path.read-only.
//  Incomplete - Not used.
//
//  Created by Michael Costello on 07/12/2026.
//

import AppKit
@preconcurrency import MapKit
import OSLog

final class WebTileSnapshotter: @unchecked Sendable {

    struct Snapshot {
        let image: NSImage
    }

    private static let log = Logger(subsystem: "mcs.gffquicklook", category: "web-tiles")

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 512
        return c
    }()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.httpAdditionalHeaders = [
            // Set a descriptive User-Agent per your tile provider's policy.
            "User-Agent": "FitRouteQuickLook/1.0 (macOS)"
        ]
        return URLSession(configuration: config)
    }()

    private let mapRect: MKMapRect
    private let size: CGSize
    private let maxZoom: Int
    private let maxTilesPerSnapshot: Int
    private let urlTemplate: (Int, Int, Int) -> URL?

    private let lock = NSLock()
    private var cancelled = false
    private var activeTasks: [URLSessionDataTask] = []

    init(mapRect: MKMapRect,
         size: CGSize,
         maxZoom: Int = 15,
         maxTilesPerSnapshot: Int = 36,
         urlTemplate: @escaping (Int, Int, Int) -> URL? = WebTileSnapshotter.defaultTileURL) {
        self.mapRect = mapRect
        self.size = size
        self.maxZoom = maxZoom
        self.maxTilesPerSnapshot = maxTilesPerSnapshot
        self.urlTemplate = urlTemplate
    }

    static func defaultTileURL(z: Int, x: Int, y: Int) -> URL? {
        URL(string: "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png")
    }

    static func takeSnapshot(mapRect: MKMapRect,
                             size: CGSize,
                             timeout: TimeInterval,
                             maxZoom: Int = 15,
                             maxTilesPerSnapshot: Int = 36) async -> Snapshot? {

        let snapshotter = WebTileSnapshotter(mapRect: mapRect,
                                             size: size,
                                             maxZoom: maxZoom,
                                             maxTilesPerSnapshot: maxTilesPerSnapshot)

        return await withCheckedContinuation { (continuation: CheckedContinuation<Snapshot?, Never>) in

            let stateLock = NSLock()
            var finished = false

            @discardableResult
            func finish(_ value: Snapshot?) -> Bool {
                stateLock.lock()
                defer { stateLock.unlock() }
                guard !finished else { return false }
                finished = true
                continuation.resume(returning: value)
                return true
            }

            snapshotter.start { snapshot, error in
                if let error {
                    log.error("Web map snapshot failed: \(error.localizedDescription)")
                }
                finish(snapshot)
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if finish(nil) {
                    log.error("Web map snapshot timed out after \(timeout) s")
                    snapshotter.cancel()
                }
            }

        }

    }

    func cancel() {

        lock.lock()
        cancelled = true
        let tasks = activeTasks
        activeTasks.removeAll()
        lock.unlock()

        for task in tasks {
            task.cancel()
        }

    }

    private var isCancelled: Bool {

        lock.lock()
        defer { lock.unlock() }
        return cancelled

    }

    private func registerTask(_ task: URLSessionDataTask) {

        lock.lock()

        if cancelled {
            lock.unlock()
            task.cancel()
            return
        }

        activeTasks.append(task)

        lock.unlock()

    }

    func start(completionHandler: @escaping (Snapshot?, Error?) -> Void) {

        guard !isCancelled else {
            completionHandler(nil, nil)
            return
        }

        guard size.width > 0, size.height > 0,
              !mapRect.isNull, !mapRect.isEmpty,
              mapRect.width > 0, mapRect.height > 0 else {
            completionHandler(nil, nil)
            return
        }

        let z = chooseZoom(for: mapRect, viewWidth: size.width)
        let maxIndex = (1 << z) - 1
        let tileWorldWidth = MKMapSize.world.width / Double(1 << z)

        let minTileX = max(0, Int(floor(mapRect.minX / tileWorldWidth)))
        let maxTileX = min(maxIndex, Int(floor(mapRect.maxX / tileWorldWidth)))
        let minTileY = max(0, Int(floor(mapRect.minY / tileWorldWidth)))
        let maxTileY = min(maxIndex, Int(floor(mapRect.maxY / tileWorldWidth)))

        let cols = maxTileX - minTileX + 1
        let rows = maxTileY - minTileY + 1
        guard cols > 0, rows > 0, cols * rows <= maxTilesPerSnapshot else {
            completionHandler(nil, nil)
            return
        }

        var coords: [(x: Int, y: Int)] = []
        coords.reserveCapacity(cols * rows)
        for ty in minTileY...maxTileY {
            for tx in minTileX...maxTileX {
                coords.append((tx, ty))
            }
        }

        let fetchQueue = DispatchQueue(label: "mcs.gffquicklook.tilefetch", attributes: .concurrent)
        let group = DispatchGroup()
        let resultsLock = NSLock()
        var fetched: [(x: Int, y: Int, image: NSImage)] = []
        fetched.reserveCapacity(coords.count)

        for coord in coords {
            if isCancelled { break }
            group.enter()
            fetchQueue.async {
                self.fetchTile(z: z, x: coord.x, y: coord.y) { image in
                    if let image {
                        resultsLock.lock()
                        fetched.append((coord.x, coord.y, image))
                        resultsLock.unlock()
                    }
                    group.leave()
                }
            }
        }

        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) { [weak self] in
            guard let self, !self.isCancelled else {
                completionHandler(nil, nil)
                return
            }

            resultsLock.lock()
            let tiles = fetched
            resultsLock.unlock()

            if tiles.isEmpty {
                Self.log.error("No tiles fetched for z=\(z) x=\(minTileX)...\(maxTileX) y=\(minTileY)...\(maxTileY)")
                completionHandler(nil, nil)
                return
            }

            let output = NSImage(size: self.size, flipped: true) { rect in
                for item in tiles {
                    let tileRect = MKMapRect(x: Double(item.x) * tileWorldWidth,
                                             y: Double(item.y) * tileWorldWidth,
                                             width: tileWorldWidth,
                                             height: tileWorldWidth)
                    let dest = self.destRect(for: tileRect, in: self.mapRect, imageSize: rect.size)
                    item.image.draw(in: dest,
                                    from: .zero,
                                    operation: .copy,
                                    fraction: 1,
                                    respectFlipped: true,
                                    hints: nil)
                }
                return true
            }

            completionHandler(Snapshot(image: output), nil)

        }

    }

    private func fetchTile(z: Int, x: Int, y: Int, completion: @escaping (NSImage?) -> Void) {

        let key = "\(z)/\(x)/\(y)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            completion(cached)
            return
        }

        guard let url = urlTemplate(z, x, y) else {
            completion(nil)
            return
        }

        let task = Self.session.dataTask(with: url) { data, response, error in

            if let error {
                let nsError = error as NSError
                if nsError.code != NSURLErrorCancelled {
                    Self.log.debug("Tile \(key) fetch failed: \(error.localizedDescription)")
                }
                completion(nil)
                return
            }

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                Self.log.error("Tile \(key) HTTP \(http.statusCode)")
                completion(nil)
                return
            }

            guard let data, let image = NSImage(data: data) else {
                completion(nil)
                return
            }

            Self.cache.setObject(image, forKey: key)
            completion(image)

        }

        registerTask(task)
        task.resume()

    }

    private func chooseZoom(for mapRect: MKMapRect, viewWidth: CGFloat) -> Int {

        let worldWidth = MKMapSize.world.width
        for z in stride(from: maxZoom, through: 1, by: -1) {
            let tileWorldWidth = worldWidth / Double(1 << z)
            let screenPixelsPerTile = viewWidth * (tileWorldWidth / mapRect.width)
            if (128...512).contains(screenPixelsPerTile) {
                return z
            }
        }

        return min(6, maxZoom)

    }

    private func destRect(for tileRect: MKMapRect,
                          in mapRect: MKMapRect,
                          imageSize: CGSize) -> CGRect {

        let x = CGFloat((tileRect.minX - mapRect.minX) / mapRect.width) * imageSize.width
        let y = CGFloat((tileRect.minY - mapRect.minY) / mapRect.height) * imageSize.height
        let w = CGFloat(tileRect.width / mapRect.width) * imageSize.width
        let h = CGFloat(tileRect.height / mapRect.height) * imageSize.height

        return CGRect(x: x, y: y, width: w, height: h)

    }

}
