//
//  WorkoutQuickLook.swift
//  GFFQuickLook
//
//  Structured workouts: an interval chart with a table of steps.
//  Add to both extension targets.
//
//  Every workout format draws the same way. A format only has to say how to read its
//  files into a FitWorkout, so supporting another one means adding one small enum below.
//

import CoreGraphics
import Foundation

protocol WorkoutQuickLook: FileQuickLook {

    // Reads the file, throwing QuickLookError.unreadableFile if it is not a usable workout.
    static func readWorkout(at url: URL) throws -> FitWorkout

}

extension WorkoutQuickLook {

    static func preview(for url: URL) async throws -> PreviewImage {

        let workout = try readWorkout(at: url)
        let size = WorkoutImageRenderer.previewSize(for: workout)

        guard let image = WorkoutImageRenderer.render(workout: workout, size: size, scale: 2, detailed: true) else {
            throw QuickLookError.drawingFailed
        }

        return PreviewImage(cgImage: image, size: size)

    }

    // The chart is cheap to draw, so it is used at every thumbnail size.
    static func thumbnail(for url: URL, size: CGSize, scale: CGFloat) async throws -> CGImage {

        let workout = try readWorkout(at: url)

        guard let image = WorkoutImageRenderer.render(workout: workout, size: size, scale: scale, detailed: false) else {
            throw QuickLookError.drawingFailed
        }

        return image

    }

}

// Workout .fit files (from Garmin Connect, Wahoo and so on).
enum FitWorkoutQuickLook: WorkoutQuickLook {

    static func readWorkout(at url: URL) throws -> FitWorkout {
        guard let workout = FitWorkoutReader.readWorkout(at: url) else { throw QuickLookError.unreadableFile }
        return workout
    }

}

// Zwift .zwo workouts.
enum ZwoQuickLook: WorkoutQuickLook {

    static func readWorkout(at url: URL) throws -> FitWorkout {
        guard let workout = ZwoWorkoutReader.readWorkout(at: url) else { throw QuickLookError.unreadableFile }
        return workout
    }

}
