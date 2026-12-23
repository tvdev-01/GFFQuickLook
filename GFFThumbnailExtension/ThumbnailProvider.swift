//
//  ThumbnailProvider.swift
//  GFFThumbnailExtension
//
//  Created by Michael Costello on 06/12/2026.
//
//  Decides nothing about files itself: FileKind says what the file is and which module
//  draws it (see FileKind.swift). This just asks that module for the image.
//

import AppKit
import CoreGraphics
import OSLog
import QuickLookThumbnailing

class ThumbnailProvider: QLThumbnailProvider {

    private let log = Logger(subsystem: "mcs.gffquicklook", category: "thumbnail")

    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {

        let url = request.fileURL
        let size = ThumbnailProvider.clampedSize(for: request)
        let scale = max(request.scale, 1)
        let kind = FileKind(url: url)

        log.trace("provideThumbnail \(url.lastPathComponent) kind=\(String(describing: kind)) size=\(size.debugDescription) scale=\(scale)")

        guard let quickLook = kind.quickLook else {
            log.error("Unsupported file \(url.lastPathComponent)")
            handler(nil, QuickLookError.unsupportedFile)
            return
        }

        Task { [log] in

            do {

                let image = try await quickLook.thumbnail(for: url, size: size, scale: scale)

                let reply = QLThumbnailReply(contextSize: size) { context in
                    return ThumbnailProvider.draw(cgImage: image, in: context, size: size)
                }

                handler(reply, nil)

            } catch {

                log.error("Thumbnail failed for \(url.lastPathComponent): \(error)")
                handler(nil, error)

            }

        }

    }

    // Drawing & Helpers

    private static func clampedSize(for request: QLFileThumbnailRequest) -> CGSize {
        let width = max(request.minimumSize.width, request.maximumSize.width)
        let height = max(request.minimumSize.height, request.maximumSize.height)
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    private static func draw(cgImage: CGImage, in context: CGContext, size: CGSize) -> Bool {

        let bounds = CGRect(origin: .zero, size: size)

        // Convert from backing pixels to `size` in points so drawing fills the full thumbnail.
        let scaleX = CGFloat(context.width) / max(size.width, 1)
        let scaleY = CGFloat(context.height) / max(size.height, 1)

        context.saveGState()
        defer { context.restoreGState() }

        context.scaleBy(x: scaleX, y: scaleY)
        context.clear(bounds)

        let drawRect = aspectFitRect(
            imageSize: CGSize(width: cgImage.width, height: cgImage.height),
            in: bounds
        )
        context.draw(cgImage, in: drawRect)

        return true

    }

    private static func aspectFitRect(imageSize: CGSize, in bounds: CGRect) -> CGRect {

        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }

        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let scaledWidth = imageSize.width * scale
        let scaledHeight = imageSize.height * scale
        let originX = bounds.midX - scaledWidth * 0.5
        let originY = bounds.midY - scaledHeight * 0.5

        return CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)

    }

}
