import SwiftUI

struct HomeView: View {
    @StateObject private var pair = PairSession()
    @State private var route: Route?

    enum Route: Hashable { case host, join }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                Text("Shot Pair")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                Text("Two phones. One shot.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    pair.host()
                    route = .host
                } label: {
                    Label("Host a Pair", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.borderedProminent)

                Button {
                    pair.join()
                    route = .join
                } label: {
                    Label("Join a Pair", systemImage: "person.2.fill")
                        .frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.bordered)
                Spacer()
            }
            .padding(32)
            .navigationDestination(item: $route) { _ in
                PairingView(pair: pair) { route = nil }
            }
        }
    }
}

#Preview { HomeView() }
