//
//  PreviewProvider.swift
//  GFFQuickLook
//
//  Generic preview provider.
//  Draws the image returned by FileKind.quickLook.
//

import OSLog
import Quartz

class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    private let log = Logger(subsystem: "mcs.gffquicklook", category: "preview")

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {

        let url = request.fileURL
        let kind = FileKind(url: url)

        log.trace("providePreview \(url.lastPathComponent) kind=\(String(describing: kind))")

        guard let quickLook = kind.quickLook else {
            log.error("Unsupported file \(url.lastPathComponent)")
            throw QuickLookError.unsupportedFile
        }

        do {

            let image = try await quickLook.preview(for: url)

            guard let pngData = image.cgImage.pngData else {
                throw QuickLookError.drawingFailed
            }

            return QLPreviewReply(dataOfContentType: .png, contentSize: image.size) { reply in
                return pngData
            }

        } catch {

            log.error("Preview failed for \(url.lastPathComponent): \(error)")
            throw error
            
        }

    }

}
