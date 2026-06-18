import SwiftUI

struct Palette: Identifiable, Equatable {
    let id: String
    let name: String
    let bg: Color
    let surface: Color
    let stroke: Color
    let text: Color
    let dim: Color
    let accent: Color
    let colorScheme: ColorScheme
}

extension Palette {
    static let all: [Palette] = [
        Palette(
            id: "midnight-green", name: "Midnight Green",
            bg:      Color(red: 0.043, green: 0.122, blue: 0.078),
            surface: Color(red: 0.078, green: 0.188, blue: 0.141),
            stroke:  Color(red: 0.122, green: 0.227, blue: 0.165),
            text:    Color(red: 0.949, green: 0.957, blue: 0.933),
            dim:     Color(red: 0.561, green: 0.659, blue: 0.604),
            accent:  Color(red: 0.310, green: 0.749, blue: 0.482),
            colorScheme: .dark
        ),
        Palette(
            id: "paper", name: "Paper",
            bg:      Color(red: 0.972, green: 0.965, blue: 0.945),
            surface: Color(red: 0.929, green: 0.918, blue: 0.890),
            stroke:  Color(red: 0.847, green: 0.831, blue: 0.792),
            text:    Color(red: 0.122, green: 0.118, blue: 0.106),
            dim:     Color(red: 0.412, green: 0.396, blue: 0.357),
            accent:  Color(red: 0.769, green: 0.349, blue: 0.180),
            colorScheme: .light
        ),
        Palette(
            id: "sunset", name: "Sunset",
            bg:      Color(red: 0.149, green: 0.063, blue: 0.118),
            surface: Color(red: 0.231, green: 0.102, blue: 0.180),
            stroke:  Color(red: 0.318, green: 0.149, blue: 0.243),
            text:    Color(red: 0.984, green: 0.945, blue: 0.910),
            dim:     Color(red: 0.776, green: 0.624, blue: 0.643),
            accent:  Color(red: 0.984, green: 0.580, blue: 0.310),
            colorScheme: .dark
        ),
        Palette(
            id: "mono", name: "Mono",
            bg:      Color(red: 0.063, green: 0.063, blue: 0.071),
            surface: Color(red: 0.110, green: 0.110, blue: 0.122),
            stroke:  Color(red: 0.180, green: 0.180, blue: 0.196),
            text:    Color(red: 0.949, green: 0.949, blue: 0.953),
            dim:     Color(red: 0.604, green: 0.604, blue: 0.620),
            accent:  Color(red: 0.949, green: 0.949, blue: 0.953),
            colorScheme: .dark
        ),
        Palette(
            id: "film", name: "Film",
            bg:      Color(red: 0.094, green: 0.082, blue: 0.067),
            surface: Color(red: 0.157, green: 0.137, blue: 0.110),
            stroke:  Color(red: 0.227, green: 0.196, blue: 0.157),
            text:    Color(red: 0.961, green: 0.918, blue: 0.851),
            dim:     Color(red: 0.667, green: 0.620, blue: 0.553),
            accent:  Color(red: 0.910, green: 0.749, blue: 0.357),
            colorScheme: .dark
        ),
        Palette(
            id: "neon", name: "Neon",
            bg:      Color(red: 0.039, green: 0.027, blue: 0.067),
            surface: Color(red: 0.078, green: 0.063, blue: 0.137),
            stroke:  Color(red: 0.149, green: 0.122, blue: 0.231),
            text:    Color(red: 0.937, green: 0.953, blue: 0.988),
            dim:     Color(red: 0.561, green: 0.580, blue: 0.745),
            accent:  Color(red: 0.243, green: 0.886, blue: 0.831),
            colorScheme: .dark
        ),
        Palette(
            id: "sky", name: "Sky",
            bg:      Color(red: 0.929, green: 0.957, blue: 0.984),
            surface: Color(red: 0.851, green: 0.910, blue: 0.969),
            stroke:  Color(red: 0.737, green: 0.835, blue: 0.929),
            text:    Color(red: 0.071, green: 0.118, blue: 0.180),
            dim:     Color(red: 0.357, green: 0.439, blue: 0.553),
            accent:  Color(red: 0.165, green: 0.451, blue: 0.890),
            colorScheme: .light
        ),
    ]

    static func byID(_ id: String) -> Palette {
        all.first { $0.id == id } ?? all[0]
    }
}

// ponytail: global mutable palette + .id() rebuild at root.
// upgrade path: @Observable ThemeStore in @Environment if partial reactive
// updates are needed (animations across theme switch, etc).
enum Theme {
    static let storageKey = "shotpair.themeID"
    static let defaultID = Palette.all[0].id

    static var current: Palette = Palette.byID(
        UserDefaults.standard.string(forKey: storageKey) ?? defaultID
    )

    static var bg:      Color { current.bg }
    static var surface: Color { current.surface }
    static var stroke:  Color { current.stroke }
    static var text:    Color { current.text }
    static var dim:     Color { current.dim }
    static var accent:  Color { current.accent }
}
