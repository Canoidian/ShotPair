import SwiftUI

struct PairingView: View {
    @ObservedObject var pair: PairSession
    @EnvironmentObject private var camera: CameraController
    @State private var codeInput: String = ""
    @State private var goCapture = false
    @State private var hintEligible = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer(minLength: 24)

                if pair.pendingQuickTarget != nil {
                    quickConnectContent
                } else {
                    switch pair.role {
                    case .host:
                        hostContent
                    case .guest:
                        guestSearchingContent
                    case .none:
                        enterCodeContent
                    }
                }

                if pair.state != .idle {
                    stateChip
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }

                if shouldShowSettingsHint {
                    settingsHint
                        .transition(.opacity)
                }

                Spacer()
            }
            .padding(.vertical, 24)
            .animation(.spring(response: 0.45, dampingFraction: 0.7), value: pair.state)
            .animation(.easeInOut(duration: 0.25), value: hintEligible)
        }
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .task(id: pair.state) {
            // Settings hint only earns its place if we've been advertising/browsing
            // long enough that local-network permission is the likely culprit.
            switch pair.state {
            case .advertising, .browsing:
                hintEligible = false
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled { hintEligible = true }
            default:
                hintEligible = false
            }
        }
        .task {
            // Pop the keyboard immediately when entering the code-entry screen.
            if pair.role == .none && pair.pendingQuickTarget == nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                codeFocused = true
            }
        }
        .onChange(of: pair.state) { _, new in
            switch new {
            case .connecting, .connected:
                // ponytail: pre-warm camera so Pairing→Capture is instant. configure() is idempotent.
                Task { await camera.configure() }
            default: break
            }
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
            CaptureView(pair: pair, camera: camera)
        }
    }

    private var navTitle: String {
        if pair.pendingQuickTarget != nil { return "Quick Connect" }
        return pair.role == .host ? "Hosting" : "Join"
    }

    private var shouldShowSettingsHint: Bool {
        guard hintEligible else { return false }
        switch pair.state {
        case .advertising, .browsing: return true
        default: return false
        }
    }

    @ViewBuilder
    private var hostContent: some View {
        Text("Share this code")
            .font(.system(.title3, design: .rounded).weight(.medium))
            .foregroundStyle(Theme.dim)
        codeTiles(pair.roomCode)
        Text("Enter this on the other phone.")
            .font(.system(.footnote, design: .rounded))
            .foregroundStyle(Theme.dim)
            .multilineTextAlignment(.center)
    }

    @ViewBuilder
    private var guestSearchingContent: some View {
        Text("Searching")
            .font(.system(.title3, design: .rounded).weight(.medium))
            .foregroundStyle(Theme.dim)
        codeTiles(pair.roomCode)
    }

    @ViewBuilder
    private var enterCodeContent: some View {
        Text("Enter Code")
            .font(.system(.title3, design: .rounded).weight(.medium))
            .foregroundStyle(Theme.dim)
        Text("Ask your friend for their 6-digit code")
            .font(.system(.subheadline, design: .rounded))
            .foregroundStyle(Theme.dim)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
        ZStack {
            // Invisible capture field — keyboard target. Opacity must be > 0 or some
            // iOS versions stop routing keystrokes to it.
            TextField("", text: $codeInput)
                .keyboardType(.numberPad)
                .focused($codeFocused)
                .tint(.clear)
                .foregroundStyle(.clear)
                .accentColor(.clear)
                .frame(height: 60)
                .opacity(0.01)
                .onChange(of: codeInput) { _, new in
                    codeInput = String(new.filter(\.isNumber).prefix(6))
                }
            codeTiles(codeInput, activeIndex: codeInput.count)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { codeFocused = true }

        Button {
            pair.join(code: codeInput)
        } label: {
            Text("Join")
                .font(.system(.body, design: .rounded).weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .foregroundStyle(codeInput.count == 6 ? Theme.accent : Theme.dim)
                .background(Theme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(
                    codeInput.count == 6 ? Theme.accent.opacity(0.5) : Theme.stroke
                ))
        }
        .disabled(codeInput.count < 6)
        .padding(.horizontal, 24)

        if codeInput.count < 6 {
            Text("Both phones must be on the same Wi-Fi")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.dim)
        }
    }

    @ViewBuilder
    private var quickConnectContent: some View {
        VStack(spacing: 18) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(Theme.accent)
                .symbolEffect(.pulse, options: .repeating)
            Text("Connecting to \(pair.pendingQuickTarget ?? "")…")
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }

    @ViewBuilder
    private func codeTiles(_ code: String, activeIndex: Int? = nil) -> some View {
        let padded = code.padding(toLength: 6, withPad: " ", startingAt: 0)
        HStack(spacing: 8) {
            ForEach(Array(padded.enumerated()), id: \.offset) { idx, ch in
                let isActive = activeIndex == idx
                Text(String(ch))
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .frame(width: 44, height: 56)
                    .foregroundStyle(Theme.text)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isActive ? Theme.accent : Theme.stroke,
                                          lineWidth: isActive ? 1.5 : 1)
                    )
                    .shadow(color: isActive ? Theme.accent.opacity(0.35) : .clear,
                            radius: isActive ? 6 : 0)
            }
        }
    }

    @ViewBuilder
    private var settingsHint: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            Text("Not connecting? Enable Local Network in Settings")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.stroke))
        }
    }

    @ViewBuilder
    private var stateChip: some View {
        let (text, color, pulsing): (String, Color, Bool) = {
            switch pair.state {
            case .idle:        return ("Idle", Theme.dim, false)
            case .advertising: return ("Waiting for guest", Theme.accent, true)
            case .browsing:    return ("Looking for host", Theme.accent, true)
            case .connecting:  return ("Connecting", Theme.accent, true)
            case .connected:   return ("Connected", .green, false)
            case .failed(let m): return (m, .red, false)
            }
        }()
        HStack(spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(color)
                .symbolEffect(.pulse, options: .repeating, isActive: pulsing)
            Text(text)
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
    }
}
