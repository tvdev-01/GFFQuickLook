//
//  FitRecords.swift
//  GFFQuickLook
//
//  A minimal reader for the records inside a .fit file: just enough to pull out the few
//  message types the workout and file type code need.
//

import Foundation

enum FitRecords {

    struct Message {
        let number: UInt16
        var values: [UInt8: UInt32] = [:]
        var strings: [UInt8: String] = [:]
    }

    private struct Definition {
        let number: UInt16
        let bigEndian: Bool
        let fields: [(number: UInt8, size: Int, baseType: UInt8)]
        let developerBytes: Int
    }

    // Calls body for each data message until it returns false or the data runs out.

    static func read(_ bytes: [UInt8], body: (Message) -> Bool) {

        guard bytes.count >= 12, bytes[8...11].elementsEqual(".FIT".utf8) else { return }

        let dataSize = (0..<4).reduce(0) { $0 | Int(bytes[4 + $1]) << (8 * $1) }
        let end = min(bytes.count, Int(bytes[0]) + dataSize)
        var position = Int(bytes[0])
        var definitions: [UInt8: Definition] = [:]

        while position < end {

            let header = bytes[position]
            position += 1

            let compressed = header & 0x80 != 0

            if !compressed && header & 0x40 != 0 {

                guard position + 5 <= end else { return }

                let bigEndian = bytes[position + 1] == 1
                let first = UInt16(bytes[position + 2])
                let second = UInt16(bytes[position + 3])
                let number = bigEndian ? first << 8 | second : second << 8 | first
                let fieldCount = Int(bytes[position + 4])
                position += 5

                guard position + 3 * fieldCount <= end else { return }

                let fields = (0..<fieldCount).map { i in
                    (number: bytes[position + 3 * i],
                     size: Int(bytes[position + 3 * i + 1]),
                     baseType: bytes[position + 3 * i + 2])
                }
                position += 3 * fieldCount

                var developerBytes = 0

                if header & 0x20 != 0 {
                    guard position < end else { return }
                    let count = Int(bytes[position])
                    position += 1
                    guard position + 3 * count <= end else { return }
                    developerBytes = (0..<count).reduce(0) { $0 + Int(bytes[position + 3 * $1 + 1]) }
                    position += 3 * count
                }

                definitions[header & 0x0F] = Definition(number: number, bigEndian: bigEndian,
                                                        fields: fields, developerBytes: developerBytes)

            } else {

                let local = compressed ? (header >> 5) & 0x03 : header & 0x0F
                guard let definition = definitions[local] else { return }

                var message = Message(number: definition.number)

                for field in definition.fields {

                    guard position + field.size <= end else { return }
                    let raw = bytes[position..<position + field.size]
                    position += field.size

                    if field.baseType == 0x07 {

                        let text = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
                        if !text.isEmpty { message.strings[field.number] = text }

                    } else if [1, 2, 4].contains(field.size) {

                        let ordered: [UInt8] = definition.bigEndian ? Array(raw) : Array(raw.reversed())
                        let value = ordered.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }

                        // All ones means "not set" (zero for the "z" types).
                        let invalid = UInt32.max >> (32 - 8 * field.size)
                        let zeroIsInvalid = [0x0A, 0x8B, 0x8C].contains(field.baseType)

                        if value != invalid && !(zeroIsInvalid && value == 0) {
                            message.values[field.number] = value
                        }

                    }

                }

                position += definition.developerBytes

                if !body(message) { return }

            }

        }

    }

}
