//
//  PreviewProvider.swift
//  GFFQuickLook
//
//

import OSLog
import Quartz
import UniformTypeIdentifiers

class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    private let log = Logger(subsystem: "mcs.gffquicklook", category: "preview")

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {

        log.trace("ThumbnailProvider.providePreview")

        do {

            // Decode the track from the .fit file.

            let route = try FitReader.readRoute(at: request.fileURL)

            // Draw the image (see FitRouteImageRenderer.swift).

            let size = CGSize(width: 900, height: 700)
            let title = request.fileURL.deletingPathExtension().lastPathComponent

            guard
                let image = await FitRouteImageRenderer.render(route: route, title: title, size: size,
                                                               scale: 2, detailed: true, mapTimeout: 10),
                let pngData = image.pngData
            else {
                throw CocoaError(.fileReadCorruptFile)
            }

            // Create the reply.

            return QLPreviewReply(dataOfContentType: .png, contentSize: size) { reply in
                return pngData
            }

        } catch {
            log.error("Preview failed for \(request.fileURL.lastPathComponent): \(error)")
            throw error
        }
        
    }

}
