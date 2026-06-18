import Foundation
import Combine

// Tiny UserDefaults-backed list of peer displayNames we've successfully paired with.
// Lets Home show "Quick Connect to <name>" when that name is currently advertising.
@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()

    private let key = "shotpair.favorites"

    @Published private(set) var names: [String]

    private init() {
        self.names = UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    func remember(_ name: String) {
        guard !name.isEmpty else { return }
        var s = names.filter { $0 != name }
        s.insert(name, at: 0)
        if s.count > 16 { s = Array(s.prefix(16)) }
        names = s
        UserDefaults.standard.set(s, forKey: key)
    }

    func forget(_ name: String) {
        names.removeAll { $0 == name }
        UserDefaults.standard.set(names, forKey: key)
    }

    func contains(_ name: String) -> Bool { names.contains(name) }
}
