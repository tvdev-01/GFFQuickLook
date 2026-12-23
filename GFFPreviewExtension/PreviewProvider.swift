//
//  PreviewProvider.swift
//  GFFQuickLook
//
//
//  Decides nothing about files itself: FileKind says what the file is and which module
//  draws it (see FileKind.swift). This just asks that module for the image.
//

import OSLog
import Quartz
import UniformTypeIdentifiers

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
