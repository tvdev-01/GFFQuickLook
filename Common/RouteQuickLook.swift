//
//  RouteQuickLook.swift
//  GFFQuickLook
//
//  Activities and courses: draws the recorded or planned route on a map.
//  Add to both extension targets.
//

import AppKit
import OSLog

enum RouteQuickLook: FileQuickLook {

    private static let log = Logger(subsystem: "mcs.gffquicklook", category: "route")

    // Below this size the map would be unreadable, so a thumbnail is the plain icon instead.
    private static let mapThumbnailMinimumSize: CGFloat = 64 * 4

    static func preview(for url: URL) async throws -> PreviewImage {

        let route = try FitReader.readRoute(at: url)
        let size = CGSize(width: 900, height: 700)

        // Draw the image (see FitRouteImageRenderer.swift).

        guard let image = await FitRouteImageRenderer.render(route: route, size: size,
                                                             scale: 2, detailed: true, mapTimeout: 10) else {
            throw QuickLookError.drawingFailed
        }

        return PreviewImage(cgImage: image, size: size)

    }

    static func thumbnail(for url: URL, size: CGSize, scale: CGFloat) async throws -> CGImage {

        if max(size.width, size.height) >= mapThumbnailMinimumSize {

            do {

                let route = try FitReader.readRoute(at: url)

                if let image = await FitRouteImageRenderer.render(route: route, size: size,
                                                                  scale: scale, detailed: false, mapTimeout: 10) {
                    return image
                }

            } catch {
                log.error("Map thumbnail failed for \(url.lastPathComponent): \(error.localizedDescription)")
            }

        }

        // Small sizes, or the map could not be drawn: the icon bundled with the extension.

        guard let icon = bundledThumbnail() else {
            log.error("No bundled thumbnail image in the extension")
            throw QuickLookError.drawingFailed
        }

        return icon

    }

    private final class BundleAnchor {}

    private static func bundledThumbnail() -> CGImage? {
        let bundle = Bundle(for: BundleAnchor.self)
        return bundle.image(forResource: "thumbnail")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

}
