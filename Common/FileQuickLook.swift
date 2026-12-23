//
//  FileQuickLook.swift
//  GFFQuickLook
//
//  Quick Look module protocol.
//

import CoreGraphics
import Foundation

struct PreviewImage {
    let cgImage: CGImage
    let size: CGSize
}

enum QuickLookError: Error {
    case unsupportedFile
    case unreadableFile
    case drawingFailed
}

protocol FileQuickLook {

    // The image for the Quick Look preview.
    static func preview(for url: URL) async throws -> PreviewImage

    // The image for a Finder icon or thumbnail. It is drawn to fit inside `size` points,
    // so return an image with the same proportions, at `scale` pixels per point.
    static func thumbnail(for url: URL, size: CGSize, scale: CGFloat) async throws -> CGImage

}
