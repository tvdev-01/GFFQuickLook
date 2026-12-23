//
//  WorkoutImageRenderer.swift
//  GFFQuickLook
//
//  Draws a workout as an interval chart with a table of steps.
//  Add to both the preview and thumbnail extension targets.
//

import AppKit

enum WorkoutImageRenderer {

    // Set these to your own numbers. FIT workouts often give targets as % of FTP.
    static let ftp: Double = 220
    static let maxHeartRate: Double = 185

    enum Appearance {
        case automatic   // follows the Mac's light / dark setting
        case light
        case dark
    }

    // Change to .light or .dark to force one look. macOS caches thumbnails, so existing
    // ones only change after the cache is cleared (qlmanage -r cache).
    static let appearance: Appearance = .automatic

    private static let width: CGFloat = 900
    private static let rowHeight: CGFloat = 32
    private static let maxRows = 22
    private static let tableCardTop: CGFloat = 422
    private static let tableHeaderHeight: CGFloat = 42

    private struct Theme {

        let background: NSColor
        let panel: NSColor
        let panelStroke: NSColor
        let divider: NSColor
        let subtleFill: NSColor
        let thumbnailBackground: NSColor
        let primaryText: NSColor
        let secondaryText: NSColor
        let axisLine: NSColor
        // Zones 1 to 6.
        let zones: [NSColor]

        // The light theme takes its colours from the Zwift workout editor.
        static let light = Theme(
            background: WorkoutImageRenderer.colour(0xF5F7F9),
            panel: WorkoutImageRenderer.colour(0xFFFFFF),
            panelStroke: WorkoutImageRenderer.colour(0xE0E1E4),
            divider: WorkoutImageRenderer.colour(0xEBEDEF),
            subtleFill: WorkoutImageRenderer.colour(0xF9FAFB),
            thumbnailBackground: WorkoutImageRenderer.colour(0xFFFFFF),
            primaryText: WorkoutImageRenderer.colour(0x26292D),
            secondaryText: WorkoutImageRenderer.colour(0x777B80),
            axisLine: WorkoutImageRenderer.colour(0x9B9FA4),
            zones: [0x807F80, 0x468DCF, 0x56C172, 0xF5CE3F, 0xEC703E, 0xD53219]
                .map { WorkoutImageRenderer.colour($0) })

        // Same zone hues, with a lighter grey and brighter blue and red for a dark page.
        static let dark = Theme(
            background: WorkoutImageRenderer.colour(0x111827),
            panel: WorkoutImageRenderer.colour(0x1B2435),
            panelStroke: WorkoutImageRenderer.colour(0x2A3547),
            divider: WorkoutImageRenderer.colour(0x2A3547),
            subtleFill: WorkoutImageRenderer.colour(0x202B3E),
            thumbnailBackground: WorkoutImageRenderer.colour(0x111827),
            primaryText: WorkoutImageRenderer.colour(0xF3F4F6),
            secondaryText: WorkoutImageRenderer.colour(0x94A3B8),
            axisLine: WorkoutImageRenderer.colour(0x64748B),
            zones: [0x9A9A9C, 0x4F9BE0, 0x56C172, 0xF5CE3F, 0xEC703E, 0xE0412A]
                .map { WorkoutImageRenderer.colour($0) })

    }

    private static var theme: Theme {
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        case .automatic:
            let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
            return style == "Dark" ? .dark : .light
        }
    }

    private struct Segment {
        let step: FitWorkout.Step
        let seconds: Double
        let isEstimate: Bool
        // Effort as % of FTP, or the nearest equivalent for other target types.
        let low: Double
        let high: Double
        // Start and end effort when the step is a ramp.
        var ramp: (start: Double, end: Double)? = nil
        var middle: Double { (low + high) / 2 }
    }

    private struct Row {
        let depth: Int
        let zone: Int?     // nil for the header of a repeat block
        let title: String
        let length: String
        let target: String
        let extra: String
    }

    static func previewSize(for workout: FitWorkout) -> CGSize {
        let all = rows(for: workout.nodes, in: workout)
        let shown = CGFloat(min(all.count, maxRows))
        let footer: CGFloat = all.count > maxRows ? 34 : 10
        return CGSize(width: width,
                      height: tableCardTop + tableHeaderHeight + shown * rowHeight + footer + 24)
    }

    static func render(workout: FitWorkout, size: CGSize, scale: CGFloat, detailed: Bool) -> CGImage? {

        let pixelWidth = Int((size.width * scale).rounded())
        let pixelHeight = Int((size.height * scale).rounded())

        guard
            pixelWidth > 0, pixelHeight > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        // Work in points with the origin at the top left.
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

        let segments = segments(for: workout)

        if detailed {
            drawPreview(workout, segments: segments, size: size)
        } else {
            drawThumbnail(segments: segments, size: size)
        }

        return context.makeImage()

    }

    // Layouts

    private static func drawThumbnail(segments: [Segment], size: CGSize) {

        let side = min(size.width, size.height)
        let bounds = CGRect(origin: .zero, size: size)
        drawPanel(bounds.insetBy(dx: 0.5, dy: 0.5), theme.thumbnailBackground, radius: side * 0.12)

        var chart = bounds.insetBy(dx: side * 0.09, dy: side * 0.13)

        if side >= 128 {
            let fontSize = side * 0.12
            draw(totalText(segments), at: CGPoint(x: chart.minX, y: chart.minY - fontSize * 0.2),
                 size: fontSize, weight: .semibold, colour: theme.secondaryText, mono: true)
            chart.origin.y += fontSize * 1.6
            chart.size.height -= fontSize * 1.6
        }

        drawBars(segments, in: chart, maximum: chartMaximum(segments))

    }

    private static func drawPreview(_ workout: FitWorkout, segments: [Segment], size: CGSize) {

        fill(CGRect(origin: .zero, size: size), theme.background)

        drawHeader(workout, segments: segments)
        drawChart(segments, in: CGRect(x: 32, y: 136, width: 836, height: 270), showWatts: workout.sport != 1)
        drawTable(workout)

    }

    private static func drawHeader(_ workout: FitWorkout, segments: [Segment]) {

        let card = CGRect(x: 32, y: 24, width: 836, height: 96)
        drawPanel(card, theme.panel, radius: 12)

        var stats: [(String, String)] = [("WORKOUT TIME", totalText(segments))]

        // Power figures only make sense when every step has a power target.
        let allPower = workout.sport != 1 && !segments.isEmpty && segments.allSatisfy { segment in
            switch segment.step.target {
            case .power, .powerZone, .powerRamp: return true
            default: return false
            }
        }

        let seconds = segments.reduce(0) { $0 + $1.seconds }

        if allPower && seconds > 0 {
            let average = segments.reduce(0) { $0 + $1.middle * $1.seconds } / seconds
            let fourth = segments.reduce(0) { $0 + pow($1.middle / 100, 4) * $1.seconds } / seconds
            let intensity = pow(fourth, 0.25)
            stats.append(("TRAINING LOAD", "\(Int((seconds / 3600 * intensity * intensity * 100).rounded()))"))
            stats.append(("AVG POWER", "\(Int((average / 100 * ftp).rounded())) W"))
            stats.append(("INTENSITY", String(format: "%.2f", intensity)))
        } else {
            let distance = segments.reduce(0.0) { total, segment in
                if case .distance(let metres) = segment.step.length { return total + metres }
                return total
            }
            if distance > 0 { stats.append(("SET DISTANCE", distanceText(distance))) }
        }

        // Title and sport on the left, figures on the right.
        let columnWidth: CGFloat = 132
        let statsLeft = card.maxX - 12 - columnWidth * CGFloat(stats.count)

        draw(workout.name, in: CGRect(x: card.minX + 24, y: card.minY + 26,
                                      width: statsLeft - card.minX - 40, height: 30),
             size: 22, weight: .bold, colour: theme.primaryText)
        draw("\(sportName(workout.sport)) · \(segments.count) steps",
             in: CGRect(x: card.minX + 24, y: card.minY + 58,
                        width: statsLeft - card.minX - 40, height: 18),
             size: 13, weight: .regular, colour: theme.secondaryText)

        for (index, stat) in stats.enumerated() {

            let x = statsLeft + CGFloat(index) * columnWidth

            fill(CGRect(x: x, y: card.minY + 22, width: 1, height: card.height - 44), theme.divider)
            draw(stat.0, at: CGPoint(x: x + 20, y: card.minY + 28),
                 size: 10, weight: .medium, colour: theme.secondaryText, tracking: 1.1)
            draw(stat.1, at: CGPoint(x: x + 20, y: card.minY + 46),
                 size: 22, weight: .semibold, colour: theme.primaryText, mono: true)

        }

    }

    private static func drawChart(_ segments: [Segment], in frame: CGRect, showWatts: Bool) {

        drawPanel(frame, theme.panel, radius: 12)

        let plot = CGRect(x: frame.minX + 64, y: frame.minY + 30,
                          width: frame.width - 64 - 24, height: frame.height - 30 - 44)
        let maximum = chartMaximum(segments)

        // Zone markers down the left, placed at the middle of each zone as in the Zwift editor.
        let zoneMiddles: [Double] = [27.5, 65.5, 83, 97.5, 112.5, 160]

        for (index, middle) in zoneMiddles.enumerated() where middle < maximum * 0.97 {
            let y = plot.maxY - plot.height * CGFloat(middle / maximum)
            draw("Z\(index + 1)", at: CGPoint(x: frame.minX + 20, y: y - 7),
                 size: 11, weight: .medium, colour: theme.secondaryText, mono: true)
            fill(CGRect(x: frame.minX + 46, y: y - 3.5, width: 7, height: 7),
                 theme.zones[index], radius: 3.5)
        }

        drawBars(segments, in: plot, maximum: maximum, labelled: showWatts)

        // Time axis with ticks.
        let total = segments.reduce(0) { $0 + $1.seconds }
        guard total > 0 else { return }

        let axisY = plot.maxY + 7
        fill(CGRect(x: plot.minX, y: axisY, width: plot.width, height: 1), theme.divider)

        let steps: [Double] = [60, 120, 300, 600, 900, 1800, 3600, 7200]
        let interval = steps.first { total / $0 <= 8 } ?? 14400

        for time in stride(from: 0, through: total, by: interval) {
            let x = plot.minX + plot.width * CGFloat(time / total)
            fill(CGRect(x: x, y: axisY, width: 1, height: 6), theme.axisLine)

            // Leave out a label that would run off the card.
            guard x + 52 < frame.maxX - 8 else { continue }

            draw(clock(time), at: CGPoint(x: x - 1, y: axisY + 12),
                 size: 10.5, weight: .regular, colour: theme.secondaryText, mono: true)
        }

    }

    private static func drawBars(_ segments: [Segment], in frame: CGRect,
                                 maximum: Double, labelled: Bool = false) {

        let total = segments.reduce(0) { $0 + $1.seconds }
        guard total > 0, maximum > 0 else { return }

        var x = frame.minX

        for segment in segments {

            let width = frame.width * CGFloat(segment.seconds / total)
            let gap: CGFloat = width >= 3 ? 0.75 : 0
            let barColour = zoneColour(segment.middle).withAlphaComponent(segment.isEstimate ? 0.55 : 1)
            let height = frame.height * CGFloat(min(segment.middle / maximum, 1))

            if let ramp = segment.ramp {
                drawRamp(ramp, in: frame, maximum: maximum, x: x, width: width - gap,
                         alpha: segment.isEstimate ? 0.55 : 1)
            } else {
                fill(CGRect(x: x, y: frame.maxY - height, width: width - gap, height: height), barColour)
            }

            // Watts above any bar wide enough to hold them.
            if labelled && width >= 40, case .power = segment.step.target {
                draw("\(Int((segment.middle / 100 * ftp).rounded())) W",
                     at: CGPoint(x: x + 4, y: frame.maxY - height - 16),
                     size: 11, weight: .semibold, colour: theme.primaryText, mono: true)
            }

            x += width

        }

    }

    // A sloping block, cut into thin slices so the colour follows the zone as the effort climbs or falls.
    private static func drawRamp(_ ramp: (start: Double, end: Double), in frame: CGRect, maximum: Double,
                                 x: CGFloat, width: CGFloat, alpha: CGFloat) {

        guard width > 0 else { return }

        let count = max(1, Int((width / 2).rounded(.up)))
        let slice = width / CGFloat(count)

        for index in 0..<count {

            let progress = (Double(index) + 0.5) / Double(count)
            let effort = ramp.start + (ramp.end - ramp.start) * progress
            let height = frame.height * CGFloat(min(effort / maximum, 1))

            // A hair of overlap stops light lines appearing between slices.
            fill(CGRect(x: x + CGFloat(index) * slice, y: frame.maxY - height,
                        width: slice + 0.5, height: height),
                 zoneColour(effort).withAlphaComponent(alpha))

        }

    }

    private static func drawTable(_ workout: FitWorkout) {

        let all = rows(for: workout.nodes, in: workout)
        let shown = all.prefix(maxRows)
        let footer: CGFloat = all.count > maxRows ? 34 : 10
        let card = CGRect(x: 32, y: tableCardTop, width: 836,
                          height: tableHeaderHeight + CGFloat(shown.count) * rowHeight + footer)

        drawPanel(card, theme.panel, radius: 12)

        for (text, x) in [("STEP", 52), ("DURATION", 330), ("TARGET", 450), ("ALSO", 740)] {
            draw(text, at: CGPoint(x: CGFloat(x), y: card.minY + 16),
                 size: 10, weight: .medium, colour: theme.secondaryText, tracking: 1.1)
        }

        for (index, row) in shown.enumerated() {

            let y = card.minY + tableHeaderHeight + CGFloat(index) * rowHeight
            let indent = CGFloat(row.depth) * 20
            let textY = y + 8

            if row.zone == nil {

                fill(CGRect(x: card.minX + 1, y: y, width: card.width - 2, height: rowHeight), theme.subtleFill)
                draw(row.title, in: CGRect(x: 52 + indent, y: textY, width: 260, height: 18),
                     size: 13, weight: .semibold, colour: theme.secondaryText)

            } else if let zone = row.zone {

                drawChip(zone: zone, at: CGPoint(x: 52 + indent, y: y + 6))

                draw(row.title, in: CGRect(x: 98 + indent, y: textY, width: 224 - indent, height: 18),
                     size: 13, weight: .medium, colour: theme.primaryText)
                draw(row.length, in: CGRect(x: 330, y: textY, width: 112, height: 18),
                     size: 13, weight: .regular, colour: theme.primaryText, mono: true)
                draw(row.target, in: CGRect(x: 450, y: textY, width: 282, height: 18),
                     size: 13, weight: .regular, colour: theme.primaryText, mono: true)
                draw(row.extra, in: CGRect(x: 740, y: textY, width: 112, height: 18),
                     size: 13, weight: .regular, colour: theme.secondaryText, mono: true)

            }

            fill(CGRect(x: card.minX + 1, y: y, width: card.width - 2, height: 1), theme.divider)

        }

        if all.count > maxRows {
            draw("+ \(all.count - maxRows) more rows",
                 at: CGPoint(x: 52, y: card.maxY - 26),
                 size: 13, weight: .medium, colour: theme.secondaryText)
        }

    }

    // A small rounded "Z4" badge in the zone's colour.
    private static func drawChip(zone: Int, at origin: CGPoint) {

        let chip = CGRect(x: origin.x, y: origin.y, width: 36, height: 20)
        fill(chip, theme.zones[zone - 1], radius: 6)

        // White on every zone except the pale yellow.
        let text = zone == 4 ? colour(0x26292D) : NSColor.white
        let label = "Z\(zone)" as NSString
        let style = attributes(size: 11, weight: .bold, colour: text, mono: true)
        let measured = label.size(withAttributes: style)
        label.draw(at: CGPoint(x: chip.midX - measured.width / 2, y: chip.midY - measured.height / 2),
                   withAttributes: style)

    }

    // Workout to numbers

    private static func segments(for workout: FitWorkout) -> [Segment] {

        let steps = workout.expandedSteps
        let fastest = fastestSpeed(steps)

        return steps.map { segment(for: $0, sport: workout.sport, fastest: fastest) }

    }

    private static func fastestSpeed(_ steps: [FitWorkout.Step]) -> Double {
        steps.reduce(0.0) { result, step in
            if case .speed(_, let high) = step.target { return max(result, high) }
            return result
        }
    }

    private static func segment(for step: FitWorkout.Step, sport: UInt32, fastest: Double) -> Segment {

        let seconds: Double
        var isEstimate = true

        switch step.length {
        case .time(let value):
            seconds = value
            isEstimate = false
        case .distance(let metres):
            // Use the target speed if there is one, otherwise a typical speed for the sport.
            var speed = sport == 1 ? 2.8 : sport == 5 ? 0.9 : 7.5
            if case .speed(let low, let high) = step.target, low + high > 0 {
                speed = (low + high) / 2
            }
            seconds = metres / speed
        default:
            seconds = 300
        }

        let zoneEffort: [Double] = [50, 66, 83, 98, 113, 135, 170]
        func effort(zone: Int) -> Double { zoneEffort[min(max(zone, 1), zoneEffort.count) - 1] }

        var low: Double
        var high: Double
        var ramp: (start: Double, end: Double)?

        switch step.target {
        case .powerRamp(let a, let b):
            let start = percentOfFTP(a)
            let end = percentOfFTP(b)
            low = min(start, end)
            high = max(start, end)
            ramp = (start, end)
        case .power(let a, let b):
            low = percentOfFTP(a)
            high = percentOfFTP(b)
        case .powerZone(let zone), .heartRateZone(let zone), .speedZone(let zone):
            low = effort(zone: zone)
            high = low
        case .heartRate(let a, let b):
            low = percentOfMaxHeartRate(a) * 1.15
            high = percentOfMaxHeartRate(b) * 1.15
        case .speed(let a, let b) where fastest > 0:
            low = a / fastest * 110
            high = b / fastest * 110
        default:
            // No target: go by the step's intensity (rest, warm up, cool down, recovery).
            switch step.intensity {
            case 1, 4: low = 45
            case 6: low = 50
            case 2: low = 55
            case 3: low = 45
            default: low = 75
            }
            high = low
        }

        return Segment(step: step, seconds: max(seconds, 1), isEstimate: isEstimate,
                       low: min(low, high), high: max(low, high), ramp: ramp)

    }

    // Power targets: up to 1000 is % of FTP, above that is watts + 1000.
    private static func percentOfFTP(_ value: UInt32) -> Double {
        value > 1000 ? Double(value - 1000) / ftp * 100 : Double(value)
    }

    // Heart rate targets: up to 100 is % of maximum, above that is bpm + 100.
    private static func percentOfMaxHeartRate(_ value: UInt32) -> Double {
        value > 100 ? Double(value - 100) / maxHeartRate * 100 : Double(value)
    }

    private static func chartMaximum(_ segments: [Segment]) -> Double {
        max(130, (segments.map { $0.ramp == nil ? $0.middle : $0.high }.max() ?? 0) * 1.12)
    }

    // Workout to text

    private static func rows(for nodes: [FitWorkout.Node], in workout: FitWorkout, depth: Int = 0) -> [Row] {

        let fastest = fastestSpeed(workout.expandedSteps)

        return nodes.flatMap { node -> [Row] in
            switch node {

            case .step(let step):
                let value = segment(for: step, sport: workout.sport, fastest: fastest)
                return [Row(depth: depth,
                            zone: zoneNumber(value.middle),
                            title: step.name ?? intensityName(step.intensity),
                            length: lengthText(step.length),
                            target: targetText(step.target, sport: workout.sport),
                            extra: extraText(step.secondaryTarget, sport: workout.sport))]

            case .block(let block, let children):
                let header = Row(depth: depth, zone: nil, title: "Repeat \(block.condition)",
                                 length: "", target: "", extra: "")
                return [header] + rows(for: children, in: workout, depth: depth + 1)

            }
        }

    }

    private static func lengthText(_ length: FitWorkout.Length) -> String {
        switch length {
        case .time(let seconds): return clock(seconds)
        case .distance(let metres): return distanceText(metres)
        case .calories(let kcal): return "\(kcal) kcal"
        case .heartRateBelow(let value): return "HR < " + heartRateText(value)
        case .heartRateAbove(let value): return "HR > " + heartRateText(value)
        case .powerBelow(let value): return "< " + powerText(value)
        case .powerAbove(let value): return "> " + powerText(value)
        case .reps(let count): return "\(count) reps"
        case .open: return "Lap press"
        }
    }

    private static func targetText(_ target: FitWorkout.Target, sport: UInt32) -> String {
        switch target {
        case .none:
            return "–"
        case .powerZone(let zone):
            return "Power zone \(zone)"
        case .powerRamp(let start, let end):
            let a = percentOfFTP(start)
            let b = percentOfFTP(end)
            if sport == 1 { return "\(Int(a.rounded()))→\(Int(b.rounded()))% threshold pace" }
            return "\(Int((a / 100 * ftp).rounded()))→\(Int((b / 100 * ftp).rounded())) W  ·  "
                + "\(Int(a.rounded()))→\(Int(b.rounded()))% FTP"
        case .power(let low, let high):
            let a = percentOfFTP(low)
            let b = percentOfFTP(high)
            // Zwift run workouts give effort as a share of threshold pace, not watts.
            if sport == 1 && low <= 1000 { return "\(range(Int(a.rounded()), Int(b.rounded())))% threshold pace" }
            return "\(range(Int((a / 100 * ftp).rounded()), Int((b / 100 * ftp).rounded()))) W  ·  "
                + "\(range(Int(a.rounded()), Int(b.rounded())))% FTP"
        case .heartRateZone(let zone):
            return "Heart rate zone \(zone)"
        case .heartRate(let low, let high):
            if low > 100 {
                return "\(range(Int(low) - 100, Int(high) - 100)) bpm"
            }
            return "\(range(Int(low), Int(high)))% max HR"
        case .speedZone(let zone):
            return "Speed zone \(zone)"
        case .speed(let low, let high):
            // Pace for running, walking and swimming; km/h for everything else.
            if sport == 1 || sport == 11 || sport == 5 {
                let unit: Double = sport == 5 ? 100 : 1000
                let suffix = sport == 5 ? "/100 m" : "/km"
                return "\(clock(unit / max(high, 0.1)))–\(clock(unit / max(low, 0.1))) \(suffix)"
            }
            return String(format: "%.1f–%.1f km/h", low * 3.6, high * 3.6)
        case .cadence(let low, let high):
            return "\(range(Int(low), Int(high))) rpm"
        }
    }

    private static func extraText(_ target: FitWorkout.Target, sport: UInt32) -> String {
        if case .none = target { return "" }
        return targetText(target, sport: sport)
    }

    private static func powerText(_ value: UInt32) -> String {
        "\(Int((percentOfFTP(value) / 100 * ftp).rounded())) W"
    }

    private static func heartRateText(_ value: UInt32) -> String {
        value > 100 ? "\(value - 100) bpm" : "\(value)%"
    }

    private static func range(_ low: Int, _ high: Int) -> String {
        low == high ? "\(low)" : "\(low)–\(high)"
    }

    private static func distanceText(_ metres: Double) -> String {
        metres < 1000 ? "\(Int(metres.rounded())) m" : String(format: "%.2f km", metres / 1000)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    // "≈" when some step lengths had to be guessed.
    private static func totalText(_ segments: [Segment]) -> String {
        let total = segments.reduce(0) { $0 + $1.seconds }
        return (segments.contains(where: { $0.isEstimate }) ? "≈" : "") + clock(total)
    }

    private static func sportName(_ sport: UInt32) -> String {
        switch sport {
        case 1: return "Running"
        case 2: return "Cycling"
        case 5: return "Swimming"
        case 10: return "Training"
        case 11: return "Walking"
        case 15: return "Rowing"
        default: return "Structured"
        }
    }

    private static func intensityName(_ intensity: UInt32) -> String {
        switch intensity {
        case 1: return "Rest"
        case 2: return "Warm up"
        case 3: return "Cool down"
        case 4: return "Recovery"
        case 5: return "Interval"
        default: return "Work"
        }
    }

    // Zones as in Zwift: under 60 % of FTP is 1, then 60-75, 76-89, 90-104, 105-118, over 118.
    private static func zoneNumber(_ percent: Double) -> Int {
        switch percent {
        case ..<60: return 1
        case ..<76: return 2
        case ..<90: return 3
        case ..<105: return 4
        case ..<119: return 5
        default: return 6
        }
    }

    private static func zoneColour(_ percent: Double) -> NSColor {
        theme.zones[zoneNumber(percent) - 1]
    }

    // Drawing helpers

    private static func colour(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }

    // A filled rounded rectangle with a hairline outline.
    private static func drawPanel(_ rect: CGRect, _ colour: NSColor, radius: CGFloat) {
        fill(rect, colour, radius: radius)
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        outline.lineWidth = 1
        theme.panelStroke.setStroke()
        outline.stroke()
    }

    private static func fill(_ rect: CGRect, _ colour: NSColor, radius: CGFloat = 0) {
        guard rect.width > 0, rect.height > 0 else { return }
        colour.setFill()
        if radius > 0 {
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        } else {
            NSBezierPath.fill(rect)
        }
    }

    private static func attributes(size: CGFloat, weight: NSFont.Weight, colour: NSColor,
                                   mono: Bool = false, tracking: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                        : NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        return [.font: font,
                .foregroundColor: colour,
                .kern: tracking,
                .paragraphStyle: paragraph]
    }

    private static func draw(_ text: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight,
                             colour: NSColor, mono: Bool = false, tracking: CGFloat = 0) {
        (text as NSString).draw(at: point, withAttributes: attributes(size: size, weight: weight, colour: colour,
                                                                      mono: mono, tracking: tracking))
    }

    private static func draw(_ text: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight,
                             colour: NSColor, mono: Bool = false) {
        (text as NSString).draw(in: rect, withAttributes: attributes(size: size, weight: weight, colour: colour,
                                                                     mono: mono))
    }

}
