//
//  ShotPairApp.swift
//  ShotPair
//
//  Created by William Isaak on 2026-06-16.
//

import SwiftUI

@main
struct ShotPairApp: App {
    @AppStorage(Theme.storageKey) private var themeID: String = Theme.defaultID
    @StateObject private var camera = CameraController()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .id(themeID) // ponytail: rebuild tree on theme change. cheap, works.
                .environmentObject(camera)
                .preferredColorScheme(Theme.current.colorScheme)
                .onChange(of: themeID) { old, new in
                    Theme.current = Palette.byID(new)
                    AlternateIcons.setForTheme(new, previousID: old)
                }
        }
    }
}
