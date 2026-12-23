//
//  FitRouteImageRenderer.swift
//  Shared by the Preview and Thumbnail extension targets.
//
//  Draws a FitRoute on an Apple Maps snapshot (MKMapSnapshotter).
//    detailed == false : map + route + start/finish dots          (Finder thumbnails)
//    detailed == true  : the same, plus a panel with distance, time,
//                        climbing and an elevation profile          (Quick Look preview)
//  If Maps cannot deliver a snapshot in time (offline, throttled) the route is drawn
//  on a plain gradient instead, so you always get an image.
//
//  All AppKit drawing happens synchronously after the last `await`, because
//  NSGraphicsContext.current is thread-local.
//

import AppKit
@preconcurrency import MapKit
import OSLog
import SwiftUI

enum FitRouteImageRenderer {

    private static let log = Logger(subsystem: "mcs.gffquicklook", category: "renderer")

    private static let routeColor = NSColor(srgbRed: 1.0, green: 0.38, blue: 0.05, alpha: 1)
    private static let startColor = NSColor(srgbRed: 0.18, green: 0.72, blue: 0.34, alpha: 1)
    private static let finishColor = NSColor(srgbRed: 0.88, green: 0.17, blue: 0.20, alpha: 1)

    /// Parameters:
    ///   size: image size in points
    ///   scale: pixels per point (1, 2 ...)
    ///   mapTimeout: seconds to wait for Apple Maps before falling back to the plain background
    static func render(route: FitRoute,
                       size: CGSize,
                       scale: CGFloat,
                       detailed: Bool,
                       mapTimeout: TimeInterval) async -> CGImage? {

        let panelHeight = (size.height * 0.27).rounded()

        let mapSize: CGSize
        if detailed {
            mapSize = CGSize(width: size.width, height: size.height - panelHeight)
        } else {
            mapSize = CGSize(width: size.width, height: size.height)
        }

        let ideal = fittedMapRect(route.coordinates,
                                  aspect: mapSize.width / mapSize.height,
                                  padding: detailed ? 0.14 : 0.12)

        var coords = route.coordinates
        let bounds = MKPolyline(coordinates: &coords, count: coords.count).boundingMapRect
        let need = bounds.insetBy(dx: -ideal.width * 0.04, dy: -ideal.height * 0.04)

        // One 256 pt version serves all thumbnail sizes.
        let snapshotSize = detailed ? mapSize : CGSize(width: 256, height: 256 * mapSize.height / mapSize.width)

        let cached = await MapSnapshotCache.shared.map(need: need, ideal: ideal,
                                                       size: snapshotSize, timeout: mapTimeout)

        return compose(route: route, size: size, scale: scale, detailed: detailed,
                       mapImage: cached.map { NSImage(cgImage: $0.image, size: mapSize) },
                       mapRect: cached?.rect ?? ideal,
                       mapSize: mapSize, panelHeight: panelHeight)

    }

    /// Map rectangle that contains the whole route, padded, at least ~1 km across,
    /// and with the same aspect ratio as the image (so nothing gets re-fitted).
    private static func fittedMapRect(_ coords: [CLLocationCoordinate2D],
                                      aspect: CGFloat,
                                      padding: Double) -> MKMapRect {

        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for c in coords {
            let p = MKMapPoint(c)
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }

        let midLatitude = coords[coords.count / 2].latitude
        let minSpan = MKMapPointsPerMeterAtLatitude(midLatitude) * 1000

        var w = max(maxX - minX, minSpan) * (1 + 2 * padding)
        var h = max(maxY - minY, minSpan) * (1 + 2 * padding)
        let a = Double(aspect)
        if w / h < a { w = h * a } else { h = w / a }

        return MKMapRect(x: (minX + maxX) / 2 - w / 2,
                         y: (minY + maxY) / 2 - h / 2,
                         width: w,
                         height: h)

    }

    private static func compose(route: FitRoute,
                                size: CGSize,
                                scale: CGFloat,
                                detailed: Bool,
                                mapImage: NSImage?,
                                mapRect: MKMapRect,
                                mapSize: CGSize,
                                panelHeight: CGFloat) -> CGImage? {

        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil,
                                 width: pixelsWide,
                                 height: pixelsHigh,
                                 bitsPerComponent: 8,
                                 bytesPerRow: 0,
                                 space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                 | CGBitmapInfo.byteOrder32Little.rawValue)
                else { return nil }

        // Work in points with the origin at the top-left.
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)

        let previousContext = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        defer { NSGraphicsContext.current = previousContext }

        // Line widths, radii and fonts are all multiples of u.

        let u = detailed ? size.width / 900 : size.width / 256
        let mapArea = CGRect(origin: .zero, size: mapSize)

        // 1. Background: Apple Maps, or a plain gradient if Maps was not available.

        if let mapImage {
            mapImage.draw(in: mapArea,
                          from: .zero,
                          operation: .copy,
                          fraction: 1,
                          respectFlipped: true,
                          hints: nil)
        } else {
            NSGradient(starting: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1),
                       ending: NSColor(srgbRed: 0.82, green: 0.87, blue: 0.93, alpha: 1))?
                .draw(in: mapArea, angle: 90)
        }

        // 2. Route line.

        let project: (CLLocationCoordinate2D) -> CGPoint = { c in
            let p = MKMapPoint(c)
            return CGPoint(x: (p.x - mapRect.minX) / mapRect.width * mapSize.width,
                           y: (p.y - mapRect.minY) / mapRect.height * mapSize.height)
        }

        let step = max(1, route.coordinates.count / 1500)
        var points = stride(from: 0, to: route.coordinates.count, by: step).map { project(route.coordinates[$0]) }
        if let last = route.coordinates.last {
            points.append(project(last))
        }

        if let first = points.first {

            let path = NSBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: first)
            for p in points.dropFirst() {
                path.line(to: p)
            }

            path.lineWidth = 9 * u
            NSColor.white.withAlphaComponent(0.92).setStroke()
            path.stroke()

            path.lineWidth = 5 * u
            routeColor.setStroke()
            path.stroke()

            // 3. Start (green) and finish (red) dots.

            if let end = points.last {
                drawDot(at: end, radius: 8 * u, color: finishColor, ring: 3 * u)
            }
            drawDot(at: first, radius: 8 * u, color: startColor, ring: 3 * u)

        }

        // 4. Details panel.

        if detailed {
            let panel = CGRect(x: 0, y: mapSize.height, width: size.width, height: panelHeight)
            drawPanel(route: route, in: panel, u: u)
        } else {
            let panel = CGRect(x: 0, y: mapSize.height - panelHeight, width: size.width, height: panelHeight)
            overlayPanel(route: route, in: panel, u: u)
        }

        return cg.makeImage()

    }

    private static func drawDot(at p: CGPoint, radius: CGFloat, color: NSColor, ring: CGFloat) {

        let diameter = 2 * (radius + ring)
        let outer = CGRect(x: p.x - radius - ring,
                           y: p.y - radius - ring,
                           width: diameter,
                           height: diameter)

        NSColor.white.setFill()
        NSBezierPath(ovalIn: outer).fill()

        color.setFill()
        NSBezierPath(ovalIn: outer.insetBy(dx: ring, dy: ring)).fill()

    }

    private static func drawPanel(route: FitRoute, in panel: CGRect, u: CGFloat) {

        NSColor(white: 0.985, alpha: 1).setFill()
        NSBezierPath(rect: panel).fill()

        NSColor(white: 0, alpha: 0.10).setFill()
        NSBezierPath(rect: CGRect(x: panel.minX,
                                  y: panel.minY,
                                  width: panel.width,
                                  height: max(1, u))).fill()

        let pad = 28 * u
        let content = panel.insetBy(dx: pad, dy: pad * 0.8)
        let isFlipped = NSGraphicsContext.current?.isFlipped ?? false

        let statsHeight: CGFloat = 68 * u
        let gap: CGFloat = 12 * u

        let profileRect: CGRect
        let statsRect: CGRect

        if route.hasElevation {

            let clampedStatsHeight = min(statsHeight, max(0, content.height - gap))
            let availableForProfile = max(0, content.height - clampedStatsHeight - gap)

            if isFlipped {
                profileRect = CGRect(x: content.minX, y: content.minY, width: content.width, height: availableForProfile)
                statsRect = CGRect(x: content.minX, y: profileRect.maxY + gap, width: content.width, height: clampedStatsHeight)
            } else {
                statsRect = CGRect(x: content.minX, y: content.minY, width: content.width, height: clampedStatsHeight)
                profileRect = CGRect(x: content.minX, y: statsRect.maxY + gap, width: content.width, height: availableForProfile)
            }

            drawProfile(route: route, in: profileRect, u: u)

        } else {

            statsRect = content

        }

        let stats: [(label: String, value: String)] = [
            ("Distance", String(format: "%.1f km", route.totalDistance / 1000)),
            ("Time", route.movingTime.map(formatDuration) ?? "–"),
            ("Climbing", String(format: "%.0f m", route.totalAscent)),
        ]

        let columnWidth = statsRect.width / CGFloat(stats.count)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 30 * u, weight: .semibold)
        let labelFont = NSFont.systemFont(ofSize: 14 * u, weight: .regular)
        let labelColor = NSColor(white: 0.45, alpha: 1)

        for (i, stat) in stats.enumerated() {

            let x = statsRect.minX + CGFloat(i) * columnWidth
            let valueRect = CGRect(x: x,
                                   y: isFlipped ? statsRect.minY : statsRect.minY + 20 * u,
                                   width: columnWidth - 8 * u,
                                   height: 40 * u)
            let labelRect = CGRect(x: x,
                                   y: isFlipped ? statsRect.minY + ceil(valueFont.ascender - valueFont.descender) : statsRect.minY,
                                   width: columnWidth,
                                   height: 20 * u)

            drawText(stat.value, in: valueRect, font: valueFont, color: .black)
            drawText(stat.label, in: labelRect, font: labelFont, color: labelColor)

        }

    }

    private static func overlayPanel(route: FitRoute, in panel: CGRect, u: CGFloat) {

        let xPadding = 16 * u
        let yPadding = 16 * u
        let statsRect = panel.insetBy(dx: xPadding, dy: yPadding)
        let isFlipped = NSGraphicsContext.current?.isFlipped ?? false

//        NSColor(.green).setFill()
//        panel.fill()

        let value = String(format: "%.1f km", route.totalDistance / 1000)
//        let value = route.movingTime.map(formatDuration) ?? "–")
//        let value = String(format: "%.0f m", route.totalAscent))

        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 30 * u, weight: .semibold)

        let x = statsRect.minX
        let valueRect = CGRect(x: x,
                               y: isFlipped ? statsRect.minY : statsRect.minY + statsRect.height,
                               width: statsRect.width,
                               height: statsRect.height)

        drawText(value, in: valueRect, font: valueFont, color: .black)

    }

    private static func drawProfile(route: FitRoute, in rect: CGRect, u: CGFloat) {

        // Thin to ~300 samples, then smooth GPS altitude noise.
        let step = max(1, route.coordinates.count / 300)
        let indices = Array(stride(from: 0, to: route.coordinates.count, by: step))
        let xs = indices.map { route.distances[$0] }
        let raw = indices.map { route.elevations[$0] }
        let es = movingAverage(raw, window: 5)

        guard let minE = es.min(),
              let maxE = es.max(),
              let totalDistance = xs.last,
              totalDistance > 0
                else { return }

        let range = max(maxE - minE, 30) // don't blow a flat ride up into mountains

        func point(_ i: Int) -> CGPoint {
            CGPoint(x: rect.minX + CGFloat(xs[i] / totalDistance) * rect.width,
                    y: rect.maxY - CGFloat((es[i] - minE) / range) * rect.height * 0.92)
        }

        let line = NSBezierPath()
        line.lineJoinStyle = .round
        for i in es.indices {
            if i == 0 { line.move(to: point(i)) } else { line.line(to: point(i)) }
        }

        let fill = line.copy() as! NSBezierPath
        fill.line(to: CGPoint(x: point(es.count - 1).x, y: rect.maxY))
        fill.line(to: CGPoint(x: point(0).x, y: rect.maxY))
        fill.close()
        routeColor.withAlphaComponent(0.22).setFill()
        fill.fill()

        line.lineWidth = 2.5 * u
        routeColor.setStroke()
        line.stroke()

        NSColor(white: 0, alpha: 0.18).setFill()
        NSBezierPath(rect: CGRect(x: rect.minX,
                                  y: rect.maxY,
                                  width: rect.width,
                                  height: max(1, u))).fill()

    }

    /// Draws one line of text (truncated with "…") and returns the line height used.
    @discardableResult
    private static func drawText(_ text: String, in rect: CGRect, font: NSFont, color: NSColor) -> CGFloat {

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ]

        (text as NSString).draw(in: rect, withAttributes: attributes)

        return ceil(font.ascender - font.descender)

    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes) min"
    }

    private static func movingAverage(_ values: [Double], window: Int) -> [Double] {
        guard window > 1, values.count > window else { return values }
        let half = window / 2
        return values.indices.map { i in
            let lo = max(0, i - half), hi = min(values.count - 1, i + half)
            return values[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
    }

}

extension CGImage {

    var pngData: Data? {
        NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:])
    }

}
