import UIKit

// Maps theme palette IDs to alternate app icon asset names. The Info.plist
// CFBundleAlternateIcons dict must list these names with matching files added
// to the app bundle. Missing icons are tolerated — swap just fails silently.
// ponytail: silent failure; if a theme has no matching icon we keep the current one.
enum AlternateIcons {
    static let iconForTheme: [String: String?] = [
        "midnight-green": "AppIcon-MidnightGreen",
        "paper":          "AppIcon-Paper",
        "sunset":         "AppIcon-Sunset",
        "mono":           "AppIcon-Mono",
        "film":           "AppIcon-Film",
        "neon":           "AppIcon-Neon",
        "sky":            "AppIcon-Sky",
    ]

    @MainActor
    static func setForTheme(_ themeID: String, previousID: String) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let name = iconForTheme[themeID] ?? nil
        // nil restores primary icon.
        UIApplication.shared.setAlternateIconName(name) { err in
            guard let err else { return }
            print("[ShotPair] alt-icon set failed: \(err.localizedDescription)")
            // Revert theme so the user's stored choice matches what's actually shown.
            DispatchQueue.main.async {
                UserDefaults.standard.set(previousID, forKey: Theme.storageKey)
            }
        }
    }
}
