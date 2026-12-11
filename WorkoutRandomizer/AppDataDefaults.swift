//  AppDataDefaults.swift
//  Bodyweight WorkoutRandomizer
//
//  Where the app's own stores (saved routines, favourites, the My List queue, generator toggles)
//  keep their data. Always the standard defaults, except in a DEBUG screenshot run, which uses a
//  throwaway suite so seeded demo data never touches real data.

import Foundation

extension UserDefaults {
    static var appData: UserDefaults {
        #if DEBUG
        return ScreenshotMode.isActive ? ScreenshotMode.defaults : .standard
        #else
        return .standard
        #endif
    }
}
