//
//  FitWorkout.swift
//  GFFQuickLook
//
//  Reads structured workouts from .fit files. No SDK needed.
//  Add to both the preview and thumbnail extension targets.
//

import Foundation

struct FitWorkout {

    enum Length {
        case time(seconds: Double)
        case distance(metres: Double)
        case calories(Int)
        case heartRateBelow(UInt32)
        case heartRateAbove(UInt32)
        case powerBelow(UInt32)
        case powerAbove(UInt32)
        case reps(Int)
        case open
    }

    enum Target {
        case none
        case powerZone(Int)
        case power(low: UInt32, high: UInt32)
        case heartRateZone(Int)
        case heartRate(low: UInt32, high: UInt32)
        case speedZone(Int)
        case speed(low: Double, high: Double)
        case cadence(low: UInt32, high: UInt32)
        // Power that changes smoothly from start to end, both in % of FTP (Zwift warm-ups and cool-downs).
        case powerRamp(start: UInt32, end: UInt32)
    }

    struct Step {
        let name: String?
        let intensity: UInt32
        let length: Length
        let target: Target
        let secondaryTarget: Target
    }

    struct Repeat {
        // nil when the block repeats until something other than a count.
        let count: Int?
        let condition: String
    }

    indirect enum Node {
        case step(Step)
        case block(Repeat, [Node])
    }

    let name: String
    let sport: UInt32
    let nodes: [Node]

    // All the steps in riding order, with counted repeats written out.
    var expandedSteps: [Step] {
        var result: [Step] = []
        expand(nodes, into: &result)
        return result
    }

    private func expand(_ nodes: [Node], into result: inout [Step]) {
        for node in nodes {
            guard result.count < 600 else { return }
            switch node {
            case .step(let step):
                result.append(step)
            case .block(let block, let children):
                for _ in 0..<min(max(block.count ?? 1, 1), 200) {
                    expand(children, into: &result)
                }
            }
        }
    }

}

enum FitWorkoutReader {

    private static let workoutMessage: UInt16 = 26
    private static let workoutStepMessage: UInt16 = 27

    // Reads a workout .fit file. Returns nil if it has no workout steps or cannot be read.
    static func readWorkout(at url: URL) -> FitWorkout? {

        guard let data = try? Data(contentsOf: url) else { return nil }

        var name = "Workout"
        var sport: UInt32 = 0
        var entries: [(index: Int, node: FitWorkout.Node)] = []
        var stepNumber = 0

        FitRecords.read([UInt8](data)) { message in

            if message.number == workoutMessage {

                name = message.strings[8] ?? name
                sport = message.values[4] ?? sport

            } else if message.number == workoutStepMessage {

                let index = message.values[254].map { Int($0) } ?? stepNumber
                stepNumber += 1

                let durationType = message.values[1] ?? 5
                let durationValue = message.values[2] ?? 0

                if let block = repeatBlock(type: durationType, value: message.values[4] ?? 0) {

                    // duration_value is the index of the first step in the block.
                    let first = entries.firstIndex(where: { $0.index >= Int(durationValue) }) ?? entries.endIndex
                    let children = entries[first...].map { $0.node }
                    guard !children.isEmpty else { return true }
                    let blockIndex = entries[first].index
                    entries.removeSubrange(first...)
                    entries.append((index: blockIndex, node: FitWorkout.Node.block(block, children)))

                } else {

                    let step = FitWorkout.Step(
                        name: message.strings[0],
                        intensity: message.values[7] ?? 0,
                        length: length(type: durationType, value: durationValue),
                        target: target(type: message.values[3],
                                       zone: message.values[4],
                                       low: message.values[5],
                                       high: message.values[6]),
                        secondaryTarget: target(type: message.values[19],
                                                zone: message.values[20],
                                                low: message.values[21],
                                                high: message.values[22]))

                    entries.append((index: index, node: FitWorkout.Node.step(step)))

                }

            }

            return true

        }

        guard !entries.isEmpty else { return nil }

        return FitWorkout(name: name, sport: sport, nodes: entries.map { $0.node })

    }

    private static func repeatBlock(type: UInt32, value: UInt32) -> FitWorkout.Repeat? {
        switch type {
        case 6:
            return FitWorkout.Repeat(count: Int(value), condition: "\(value)×")
        case 7:
            return FitWorkout.Repeat(count: nil, condition: "until \(Int(value) / 60000) min")
        case 8:
            return FitWorkout.Repeat(count: nil, condition: String(format: "until %.1f km", Double(value) / 100_000))
        case 9:
            return FitWorkout.Repeat(count: nil, condition: "until \(value) kcal")
        case 10...13, 17, 18, 27:
            return FitWorkout.Repeat(count: nil, condition: "until target met")
        default:
            return nil
        }
    }

    private static func length(type: UInt32, value: UInt32) -> FitWorkout.Length {
        switch type {
        case 0, 28, 31: return .time(seconds: Double(value) / 1000)
        case 1: return .distance(metres: Double(value) / 100)
        case 2: return .heartRateBelow(value)
        case 3: return .heartRateAbove(value)
        case 4: return .calories(Int(value))
        case 14, 19...21, 25: return .powerBelow(value)
        case 15, 22...24, 26: return .powerAbove(value)
        case 29: return .reps(Int(value))
        default: return .open
        }
    }

    private static func target(type: UInt32?, zone: UInt32?, low: UInt32?, high: UInt32?) -> FitWorkout.Target {

        guard let type else { return .none }

        let zoneNumber = Int(zone ?? 0)
        let low = low ?? 0
        let high = high ?? low
        let hasRange = low > 0 || high > 0

        switch type {
        case 0, 12:
            if zoneNumber > 0 { return .speedZone(zoneNumber) }
            return hasRange ? .speed(low: Double(low) / 1000, high: Double(high) / 1000) : .none
        case 1, 13:
            if zoneNumber > 0 { return .heartRateZone(zoneNumber) }
            return hasRange ? .heartRate(low: low, high: high) : .none
        case 3:
            return hasRange ? .cadence(low: low, high: high) : .none
        case 4, 7...10:
            if zoneNumber > 0 { return .powerZone(zoneNumber) }
            return hasRange ? .power(low: low, high: high) : .none
        default:
            return .none
        }

    }

}
