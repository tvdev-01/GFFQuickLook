//
//  FitFileType.swift
//  GFFQuickLook
//
//  Fit file type - activity || workout || course.
//

import Foundation

enum FitFileType: UInt32 {

    case activity = 4
    case workout = 5
    case course = 6

    // Reads only the first kilobyte, so it is cheap to call on any .fit file.
    // Nil for other FIT types (settings, monitoring and so on) and for unreadable files.
    init?(url: URL) {

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1024) else { return nil }

        let fileIdMessage: UInt16 = 0
        var rawType: UInt32?

        FitRecords.read([UInt8](head)) { message in
            guard message.number == fileIdMessage else { return true }
            rawType = message.values[0]
            return false
        }

        guard let rawType, let type = FitFileType(rawValue: rawType) else { return nil }
        self = type

    }

}
