import UIKit

// Single place that owns prepared UIImpactFeedbackGenerator instances so taps,
// peer-connect, and shutter snaps are crisp instead of warming up on first use.
@MainActor
final class HapticManager {
    static let shared = HapticManager()

    private let lightGen = UIImpactFeedbackGenerator(style: .light)
    private let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private let heavyGen = UIImpactFeedbackGenerator(style: .heavy)

    private init() {
        lightGen.prepare()
        mediumGen.prepare()
        heavyGen.prepare()
    }

    var enabled: Bool {
        UserDefaults.standard.object(forKey: "hapticsEnabled") as? Bool ?? true
    }

    func light()  { guard enabled else { return }; lightGen.impactOccurred();  lightGen.prepare() }
    func medium() { guard enabled else { return }; mediumGen.impactOccurred(); mediumGen.prepare() }
    func heavy()  { guard enabled else { return }; heavyGen.impactOccurred();  heavyGen.prepare() }
}
