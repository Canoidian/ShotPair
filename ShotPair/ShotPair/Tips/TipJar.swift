import Foundation
import StoreKit

// StoreKit 2 wrapper for three consumable tip tiers.
// Product IDs must be configured in App Store Connect or a local .storekit file.
// ponytail: no receipt validation, no purchase history — these are one-shot consumables.
@MainActor
@Observable
final class TipJar {
    enum State {
        case idle, loading, ready, purchasing, thanks, failed(String)
    }

    static let productIDs = [
        "com.shotpair.tip.small",
        "com.shotpair.tip.medium",
        "com.shotpair.tip.large",
    ]

    var products: [Product] = []
    var state: State = .idle

    func load() async {
        state = .loading
        do {
            products = try await Product.products(for: Self.productIDs)
                .sorted { $0.price < $1.price }
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func buy(_ product: Product) async {
        state = .purchasing
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let txn) = verification {
                    await txn.finish()
                    state = .thanks
                } else {
                    state = .failed("verification failed")
                }
            case .userCancelled:
                state = .ready
            case .pending:
                state = .ready
            @unknown default:
                state = .ready
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
