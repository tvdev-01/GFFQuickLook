//
//  FileKind.swift
//  GFFQuickLook
//
//  This module defines the supported file types and corresponding Quick Look modules.
//
//  To support a new file / activity type:
//    1. Add a case below.
//    2. Add to `init(url:)`.
//    3. Add to `quickLook`, name Quick Look module.
//    4. Write that module (see RouteQuickLook.swift or WorkoutQuickLook.swift).
//    5. Add the file's UTI to QLSupportedContentTypes in both extensions' Info.plist.
//

import Foundation

enum FileKind {

    case fitActivity
    case fitCourse
    case fitWorkout
    case zwiftWorkout
    case unsupported

    init(url: URL) {

        let fileExtension = url.pathExtension.lowercased()

        if fileExtension == "fit" {

            switch FitFileType(url: url) {
            case .activity: self = .fitActivity
            case .course: self = .fitCourse
            case .workout: self = .fitWorkout
            case nil: self = .unsupported
            }

        } else if fileExtension == "zwo" {

            self = .zwiftWorkout

        } else {

            self = .unsupported

        }

    }

    var quickLook: (any FileQuickLook.Type)? {

        switch self {
        case .fitActivity: return RouteQuickLook.self
        case .fitCourse: return RouteQuickLook.self
        case .fitWorkout: return FitWorkoutQuickLook.self
        case .zwiftWorkout: return ZwoQuickLook.self
        case .unsupported: return nil
        }

    }

}
