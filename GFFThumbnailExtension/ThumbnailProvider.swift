//
//  ThumbnailProvider.swift
//  GFFThumbnailExtension
//
//  Created by Michael Costello on 06/12/2026.
//

import AppKit
import CoreGraphics
import OSLog
import QuickLookThumbnailing

class ThumbnailProvider: QLThumbnailProvider {

    private let log = Logger(subsystem: "mcs.gffquicklook", category: "thumbnail")

    /// Baseline "normal" thumbnail size in points.
    /// Requests larger than 3x this trigger the detailed generator path.
    private let normalPointSize: CGFloat = 128
    private let highDetailMultiplier: CGFloat = 2

    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        log.trace(
            "provideThumbnail maxSize=\(request.maximumSize.debugDescription) minSize=\(request.minimumSize.debugDescription) scale=\(request.scale)"
        )

        let targetSize = clampedSize(for: request)
        let detailThreshold = normalPointSize * highDetailMultiplier
        let isHighDetail = max(targetSize.width, targetSize.height) >= detailThreshold

        log.info("targetSize - (\(targetSize.width)x\(targetSize.height))")
        log.info("detailThreshold - (\(detailThreshold)")
        log.info("isHighDetail - (\(isHighDetail)")

        if isHighDetail {

            Task { [weak self] in

                guard let self else {
                    handler(nil, CocoaError(.fileReadUnknown))
                    return
                }

                do {
                    let cgImage = try await self.renderDetailedCGImage(
                        for: request,
                        size: targetSize
                    )
                    let reply = QLThumbnailReply(contextSize: targetSize) { [weak self] context in
                        guard let self else { return false }
                        return self.draw(cgImage: cgImage, in: context, size: targetSize)
                    }
                    handler(reply, nil)

                } catch {

                    self.log.error("Detailed thumbnail generation failed: \(error.localizedDescription)")

                    if let fallbackImage = self.loadNormalCGImage() {
                        let reply = QLThumbnailReply(contextSize: targetSize) { [weak self] context in
                            guard let self else { return false }
                            return self.draw(cgImage: fallbackImage, in: context, size: targetSize)
                        }
                        handler(reply, nil)
                    } else {
                        handler(nil, error)
                    }
                }
            }

        } else {

            guard let cgImage = loadNormalCGImage() else {
                log.error("Failed to load normal thumbnail image from extension bundle")
                handler(nil, CocoaError(.fileReadNoSuchFile))
                return
            }

            let reply = QLThumbnailReply(contextSize: targetSize) { [weak self] context in
                guard let self else { return false }
                return self.draw(cgImage: cgImage, in: context, size: targetSize)
            }
            handler(reply, nil)

        }
    }

    // MARK: - Thumbnail Generation

    private func renderDetailedCGImage(
        for request: QLFileThumbnailRequest,
        size: CGSize
    ) async throws -> CGImage {
        let route = try FitReader.readRoute(at: request.fileURL)

        let renderScale: CGFloat = max(request.scale, 1)
        guard let cgImage = await FitRouteImageRenderer.render(
            route: route,
            title: "",
            size: size,
            scale: renderScale,
            detailed: true,
            mapTimeout: 10
        ) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        return cgImage
    }

    private func loadNormalCGImage() -> CGImage? {
        let bundle = Bundle(for: type(of: self))
        guard let image = bundle.image(forResource: "thumbnail") else {
            return nil
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: - Drawing & Helpers

    private func clampedSize(for request: QLFileThumbnailRequest) -> CGSize {
        let width = max(request.minimumSize.width, request.maximumSize.width)
        let height = max(request.minimumSize.height, request.maximumSize.height)
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    private func draw(cgImage: CGImage, in context: CGContext, size: CGSize) -> Bool {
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

    private func aspectFitRect(imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let scaledWidth = imageSize.width * scale
        let scaledHeight = imageSize.height * scale
        let originX = bounds.midX - scaledWidth * 0.5
        let originY = bounds.midY - scaledHeight * 0.5
        return CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)
    }

}
