import SwiftUI
import MultipeerConnectivity

struct PairingView: View {
    @ObservedObject var pair: PairSession
    var onCancel: () -> Void

    @State private var goCapture = false

    var body: some View {
        VStack(spacing: 20) {
            Text(headerText).font(.title2).bold()

            switch pair.role {
            case .host:
                ProgressView("Waiting for guest…")
                Text("Your device: \(pair.myPeerID.displayName)")
                    .foregroundStyle(.secondary)
            case .guest:
                if pair.discoveredPeers.isEmpty {
                    ProgressView("Searching…")
                } else {
                    List(pair.discoveredPeers, id: \.self) { peer in
                        Button {
                            pair.invite(peer)
                        } label: {
                            HStack {
                                Image(systemName: "iphone")
                                Text(peer.displayName)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            case .none:
                EmptyView()
            }

            stateBanner
        }
        .padding()
        .navigationTitle("Pair")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    pair.stop()
                    onCancel()
                }
            }
        }
        .onChange(of: pair.state) { _, new in
            switch new {
            case .connected: goCapture = true
            case .idle, .failed: goCapture = false
            default: break
            }
        }
        .navigationDestination(isPresented: $goCapture) {
            CaptureView(pair: pair)
        }
    }

    private var headerText: String {
        switch pair.role {
        case .host: return "Hosting"
        case .guest: return "Nearby phones"
        case .none: return ""
        }
    }

    @ViewBuilder
    private var stateBanner: some View {
        switch pair.state {
        case .connecting:
            ProgressView("Connecting…")
        case .failed(let msg):
            Text(msg).foregroundStyle(.red)
        default:
            EmptyView()
        }
    }
}
