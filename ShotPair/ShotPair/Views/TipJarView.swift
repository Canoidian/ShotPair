import SwiftUI
import StoreKit

struct TipJarView: View {
    @State private var jar = TipJar()

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                Text("Tip the Developer")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.text)
                Text("ShotPair is free. Tips keep it that way.")
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Group {
                    switch jar.state {
                    case .idle, .loading:
                        ProgressView().tint(Theme.accent)
                    case .ready, .purchasing:
                        if jar.products.isEmpty {
                            Text("No tips available right now.")
                                .font(.system(.footnote, design: .rounded))
                                .foregroundStyle(Theme.dim)
                        } else {
                            ForEach(jar.products, id: \.id) { product in
                                tipButton(product)
                            }
                        }
                    case .thanks:
                        VStack(spacing: 8) {
                            Image(systemName: "heart.fill").foregroundStyle(Theme.accent).font(.system(size: 36))
                            Text("Thank you.")
                                .font(.system(.headline, design: .rounded))
                                .foregroundStyle(Theme.text)
                        }
                        .onAppear { HapticManager.shared.heavy() }
                    case .failed(let msg):
                        Text(msg)
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
                Spacer()
            }
            .padding(.top, 24)
        }
        .task { await jar.load() }
        .navigationTitle("Tip Jar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
    }

    @ViewBuilder
    private func tipButton(_ product: Product) -> some View {
        Button {
            Task { await jar.buy(product) }
        } label: {
            HStack {
                Text(product.displayName)
                    .font(.system(.body, design: .rounded).weight(.medium))
                Spacer()
                Text(product.displayPrice)
                    .font(.system(.body, design: .monospaced))
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .foregroundStyle(Theme.text)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke))
            .padding(.horizontal, 24)
        }
        .buttonStyle(.plain)
    }
}

#Preview { NavigationStack { TipJarView() } }
