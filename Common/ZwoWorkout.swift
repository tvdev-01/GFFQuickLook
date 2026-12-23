//
//  ZwoWorkout.swift
//  GFFQuickLook
//
//  Reads Zwift .zwo workouts into the same model the FIT workout reader uses, so one
//  renderer draws both. Add to both the preview and thumbnail extension targets.
//

import Foundation

enum ZwoWorkoutReader {

    static func readWorkout(at url: URL) -> FitWorkout? {

        guard let data = try? Data(contentsOf: url) else { return nil }

        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder

        // Hand-edited files are often slightly malformed; show whatever was read before the error.
        _ = parser.parse()

        guard !builder.nodes.isEmpty else { return nil }

        return FitWorkout(name: builder.name, sport: builder.sport, nodes: builder.nodes)

    }

    private final class Builder: NSObject, XMLParserDelegate {

        var name = "Workout"
        var sport: UInt32 = 2
        var nodes: [FitWorkout.Node] = []

        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {

            path.append(elementName.lowercased())
            text = ""

            // Only direct children of <workout> are steps.
            guard path.count == 3, path[1] == "workout" else { return }

            let attributes = Dictionary(attributeDict.map { ($0.key.lowercased(), $0.value) },
                                        uniquingKeysWith: { first, _ in first })

            if let node = node(for: path[2], attributes) {
                nodes.append(node)
            }

        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {

            if path.count == 2 {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if path[1] == "name", !value.isEmpty {
                    name = value
                } else if path[1] == "sporttype" {
                    sport = value.lowercased() == "run" ? 1 : 2
                }
            }

            path.removeLast()
            text = ""

        }

        // Zwift states power as a fraction of FTP (0.75 = 75 %); the model wants whole percent.
        private func percent(_ attributes: [String: String], _ key: String) -> UInt32? {
            guard let text = attributes[key], let value = Double(text), value >= 0 else { return nil }
            return UInt32((value * 100).rounded())
        }

        private func number(_ attributes: [String: String], _ key: String) -> Double? {
            attributes[key].flatMap { Double($0) }
        }

        private func cadence(_ attributes: [String: String], _ key: String) -> FitWorkout.Target {
            guard let value = number(attributes, key), value > 0 else { return .none }
            return .cadence(low: UInt32(value.rounded()), high: UInt32(value.rounded()))
        }

        private func step(_ name: String?, seconds: Double, intensity: UInt32,
                          target: FitWorkout.Target, cadence: FitWorkout.Target = .none) -> FitWorkout.Node {
            .step(FitWorkout.Step(name: name,
                                  intensity: intensity,
                                  length: .time(seconds: seconds),
                                  target: target,
                                  secondaryTarget: cadence))
        }

        private func ramp(_ attributes: [String: String]) -> FitWorkout.Target {
            guard let start = percent(attributes, "powerlow"), let end = percent(attributes, "powerhigh") else {
                return .none
            }
            return start == end ? .power(low: start, high: end) : .powerRamp(start: start, end: end)
        }

        private func node(for element: String, _ attributes: [String: String]) -> FitWorkout.Node? {

            let seconds = number(attributes, "duration") ?? 0

            switch element {

            case "warmup":
                return seconds > 0 ? step(nil, seconds: seconds, intensity: 2, target: ramp(attributes),
                                          cadence: cadence(attributes, "cadence")) : nil

            case "cooldown":
                return seconds > 0 ? step(nil, seconds: seconds, intensity: 3, target: ramp(attributes),
                                          cadence: cadence(attributes, "cadence")) : nil

            case "ramp":
                return seconds > 0 ? step("Ramp", seconds: seconds, intensity: 0, target: ramp(attributes),
                                          cadence: cadence(attributes, "cadence")) : nil

            case "steadystate", "solidsteadystate":
                guard seconds > 0 else { return nil }
                let target = percent(attributes, "power").map { FitWorkout.Target.power(low: $0, high: $0) } ?? .none
                return step("Steady state", seconds: seconds, intensity: 0, target: target,
                            cadence: cadence(attributes, "cadence"))

            case "maxeffort":
                return seconds > 0 ? step("Max effort", seconds: seconds, intensity: 5, target: .powerZone(6)) : nil

            case "freeride":
                return seconds > 0 ? step("Free ride", seconds: seconds, intensity: 6, target: .none,
                                          cadence: cadence(attributes, "cadence")) : nil

            case "intervalst":

                let count = Int(number(attributes, "repeat") ?? 1)
                let on = number(attributes, "onduration") ?? 0
                let off = number(attributes, "offduration") ?? 0
                guard count > 0, on > 0 || off > 0 else { return nil }

                func target(_ key: String) -> FitWorkout.Target {
                    percent(attributes, key).map { FitWorkout.Target.power(low: $0, high: $0) } ?? .none
                }

                var children: [FitWorkout.Node] = []

                if on > 0 {
                    children.append(step("On", seconds: on, intensity: 5, target: target("onpower"),
                                         cadence: cadence(attributes, "cadence")))
                }
                if off > 0 {
                    children.append(step("Off", seconds: off, intensity: 4, target: target("offpower"),
                                         cadence: cadence(attributes, "cadenceresting")))
                }

                return .block(FitWorkout.Repeat(count: count, condition: "\(count)×"), children)

            default:
                // textevent, tags and so on.
                return nil

            }

        }

    }

}
