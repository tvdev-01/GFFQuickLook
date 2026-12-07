//
//  FitReader.swift
//  Shared by the Preview and Thumbnail extension targets.
//
//  A deliberately small FIT decoder: it only pulls out what a Finder preview needs
//  (GPS track, altitude, distance, time, ascent). If you would rather not carry two
//  decoders, replace `readRoute(at:)` with a call into FITKit; nothing else changes.
//

import Foundation
import CoreLocation

struct FitRoute {
    var coordinates: [CLLocationCoordinate2D]
    var elevations: [Double]      // metres, one per coordinate
    var distances: [Double]       // cumulative metres along the track, one per coordinate
    var hasElevation: Bool
    var totalDistance: Double     // metres
    var movingTime: TimeInterval? // seconds, nil if the file does not say
    var totalAscent: Double       // metres
}

enum FitReaderError: Error {
    case notAFitFile
    case corrupt
    case noGPSData
}

enum FitReader {

    private struct Field { let num: Int; let size: Int }

    private struct Definition {
        let bigEndian: Bool
        let global: Int
        let fields: [Field]
        let devBytes: Int
        var dataSize: Int { fields.reduce(devBytes) { $0 + $1.size } }
    }

    // MARK: - Public

    static func readRoute(at url: URL) throws -> FitRoute {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let b = [UInt8](data)

        guard b.count >= 14, Array(b[8..<12]) == [0x2E, 0x46, 0x49, 0x54] else {   // ".FIT"
            throw FitReaderError.notAFitFile
        }

        let headerSize = Int(b[0])
        let dataSize = Int(uint(b, 4, 4, big: false))
        let end = min(headerSize + dataSize, b.count)

        var defs: [Int: Definition] = [:]
        var coords: [CLLocationCoordinate2D] = []
        var rawElevations: [Double?] = []
        var firstTime: UInt32?
        var lastTime: UInt32?
        var sessionTimer: Double?
        var sessionDistance: Double?
        var sessionAscent: Double?

        let semicircles = 180.0 / 2_147_483_648.0
        var pos = headerSize

        while pos < end {
            let header = b[pos]
            pos += 1
            let local: Int

            if header & 0x80 != 0 {
                // Compressed-timestamp data message: local type is in bits 5-6.
                local = Int((header >> 5) & 0x03)
            } else if header & 0x40 != 0 {
                // Definition message.
                let hasDeveloperFields = header & 0x20 != 0
                guard pos + 5 <= end else { throw FitReaderError.corrupt }
                let big = b[pos + 1] == 1
                let global = Int(uint(b, pos + 2, 2, big: big))
                let count = Int(b[pos + 4])
                pos += 5

                guard pos + count * 3 <= end else { throw FitReaderError.corrupt }
                var fields: [Field] = []
                fields.reserveCapacity(count)
                for _ in 0..<count {
                    fields.append(Field(num: Int(b[pos]), size: Int(b[pos + 1])))
                    pos += 3
                }

                var devBytes = 0
                if hasDeveloperFields {
                    guard pos < end else { throw FitReaderError.corrupt }
                    let n = Int(b[pos])
                    pos += 1
                    guard pos + n * 3 <= end else { throw FitReaderError.corrupt }
                    for _ in 0..<n {
                        devBytes += Int(b[pos + 1])
                        pos += 3
                    }
                }
                defs[Int(header & 0x0F)] = Definition(bigEndian: big, global: global,
                                                      fields: fields, devBytes: devBytes)
                continue
            } else {
                local = Int(header & 0x0F)
            }

            // Data message.
            guard let def = defs[local] else { throw FitReaderError.corrupt }
            let total = def.dataSize
            guard pos + total <= end else { break }   // truncated file: use what we have

            if def.global == 20 {                      // record
                var lat: Int32?
                var lon: Int32?
                var altitude: Double?
                var timestamp: UInt32?
                var o = pos
                for f in def.fields {
                    if f.size <= 8 {
                        let raw = uint(b, o, f.size, big: def.bigEndian)
                        switch f.num {
                        case 0:  if f.size == 4, raw != 0x7FFF_FFFF { lat = Int32(truncatingIfNeeded: raw) }
                        case 1:  if f.size == 4, raw != 0x7FFF_FFFF { lon = Int32(truncatingIfNeeded: raw) }
                        case 2:  if f.size == 2, raw != 0xFFFF { altitude = Double(raw) / 5 - 500 }
                        case 78: if f.size == 4, raw != 0xFFFF_FFFF { altitude = Double(raw) / 5 - 500 }   // enhanced_altitude
                        case 253: if f.size == 4, raw != 0xFFFF_FFFF { timestamp = UInt32(raw) }
                        default: break
                        }
                    }
                    o += f.size
                }
                if let timestamp {
                    if firstTime == nil { firstTime = timestamp }
                    lastTime = timestamp
                }
                if let lat, let lon, !(lat == 0 && lon == 0) {
                    coords.append(CLLocationCoordinate2D(latitude: Double(lat) * semicircles,
                                                         longitude: Double(lon) * semicircles))
                    rawElevations.append(altitude)
                }

            } else if def.global == 18 {               // session
                var o = pos
                for f in def.fields {
                    if f.size <= 8 {
                        let raw = uint(b, o, f.size, big: def.bigEndian)
                        switch f.num {
                        case 8:  if f.size == 4, raw != 0xFFFF_FFFF { sessionTimer = (sessionTimer ?? 0) + Double(raw) / 1000 }
                        case 9:  if f.size == 4, raw != 0xFFFF_FFFF { sessionDistance = (sessionDistance ?? 0) + Double(raw) / 100 }
                        case 22: if f.size == 2, raw != 0xFFFF { sessionAscent = (sessionAscent ?? 0) + Double(raw) }
                        default: break
                        }
                    }
                    o += f.size
                }
            }
            pos += total
        }

        guard coords.count >= 2 else { throw FitReaderError.noGPSData }

        // Fill altitude gaps (carry forward, back-fill the start).
        let hasElevation = rawElevations.contains { $0 != nil }
        var elevations: [Double] = []
        elevations.reserveCapacity(rawElevations.count)
        if hasElevation {
            var last = rawElevations.compactMap { $0 }.first ?? 0
            for e in rawElevations {
                if let e { last = e }
                elevations.append(last)
            }
        } else {
            elevations = Array(repeating: 0, count: coords.count)
        }

        // Cumulative distance along the track.
        var distances: [Double] = [0]
        distances.reserveCapacity(coords.count)
        var previous = CLLocation(latitude: coords[0].latitude, longitude: coords[0].longitude)
        var running = 0.0
        for c in coords.dropFirst() {
            let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
            running += here.distance(from: previous)
            distances.append(running)
            previous = here
        }

        var time: TimeInterval? = sessionTimer
        if time == nil, let firstTime, let lastTime, lastTime > firstTime {
            time = TimeInterval(lastTime - firstTime)
        }

        return FitRoute(coordinates: coords,
                        elevations: elevations,
                        distances: distances,
                        hasElevation: hasElevation,
                        totalDistance: sessionDistance ?? running,
                        movingTime: time,
                        totalAscent: sessionAscent ?? (hasElevation ? ascent(of: elevations) : 0))
    }

    // MARK: - Helpers

    /// Sum of climbs, ignoring wobbles smaller than 3 m.
    private static func ascent(of elevations: [Double]) -> Double {
        guard var reference = elevations.first else { return 0 }
        var total = 0.0
        for e in elevations {
            if e > reference + 3 {
                total += e - reference
                reference = e
            } else if e < reference - 3 {
                reference = e
            }
        }
        return total
    }

    @inline(__always)
    private static func uint(_ b: [UInt8], _ offset: Int, _ size: Int, big: Bool) -> UInt64 {
        var v: UInt64 = 0
        if big {
            for i in 0..<size { v = (v << 8) | UInt64(b[offset + i]) }
        } else {
            for i in stride(from: size - 1, through: 0, by: -1) { v = (v << 8) | UInt64(b[offset + i]) }
        }
        return v
    }
}
