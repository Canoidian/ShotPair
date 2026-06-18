import SwiftUI

struct PairingView: View {
    @ObservedObject var pair: PairSession
    @State private var codeInput: String = ""
    @State private var goCapture = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            switch pair.role {
            case .host:
                Text("Share this code")
                    .font(.title2).bold()
                Text(pair.roomCode)
                    .font(.system(size: 56, weight: .bold, design: .monospaced))
                    .tracking(8)
                Text("Have your partner enter this code on their phone.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ProgressView("Waiting for guest…")
                    .padding(.top, 8)

            case .guest:
                Text("Searching…")
                    .font(.title2).bold()
                ProgressView("Looking for host with code \(pair.roomCode)…")
                    .multilineTextAlignment(.center)

            case .none:
                Text("Join a Pair")
                    .font(.title2).bold()
                Text("Enter the 6-digit code shown on the host's phone.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                TextField("000000", text: $codeInput)
                    .keyboardType(.numberPad)
                    .font(.system(size: 48, weight: .bold, design: .monospaced))
                    .tracking(8)
                    .multilineTextAlignment(.center)
                    .onChange(of: codeInput) { _, new in
                        codeInput = String(new.filter(\.isNumber).prefix(6))
                    }

                Button("Join") {
                    pair.join(code: codeInput)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(codeInput.count < 6)
            }

            stateBanner

            Spacer()
        }
        .padding(32)
        .navigationTitle(pair.role == .host ? "Hosting" : "Join")
        .onChange(of: pair.state) { _, new in
            switch new {
            case .connected: goCapture = true
            case .idle, .failed: goCapture = false
            default: break
            }
        }
        .onDisappear {
            if case .connected = pair.state { return }
            pair.stop()
        }
        .navigationDestination(isPresented: $goCapture) {
            CaptureView(pair: pair)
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
