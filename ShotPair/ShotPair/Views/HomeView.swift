import SwiftUI

struct HomeView: View {
    @StateObject private var pair = PairSession()
    @StateObject private var favorites = FavoritesStore.shared
    @State private var route: Route?
    @State private var breathe = false
    @State private var showSettings = false
    @State private var showFirstLaunchName = false
    @AppStorage(PairSession.displayNameKey) private var savedDisplayName: String = ""

    enum Route: Hashable { case host, join, quick }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                if let reason = pair.peerLeftReason {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                .foregroundStyle(Theme.accent)
                            Text("\(reason) — reconnect to continue")
                                .font(.system(.footnote, design: .rounded))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Button("Dismiss") { pair.clearPeerLeft() }
                                .font(.system(.footnote, design: .rounded).weight(.medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.stroke))
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
                }

                VStack(spacing: 28) {
                    Spacer()

                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 10, height: 10)
                        .opacity(breathe ? 1.0 : 0.25)
                        .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: breathe)
                        .onAppear { breathe = true }

                    VStack(spacing: 8) {
                        Text("Shot Pair")
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .tracking(-0.5)
                            .foregroundStyle(Theme.text)
                        Text("Two phones. One shot.")
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(Theme.dim)
                    }

                    Spacer()

                    VStack(spacing: 12) {
                        pillButton(title: "Host a Pair", icon: "antenna.radiowaves.left.and.right", accent: true) {
                            HapticManager.shared.light()
                            pair.host()
                            route = .host
                        }
                        pillButton(title: "Join a Pair", icon: "person.2.fill", accent: false) {
                            HapticManager.shared.light()
                            route = .join
                        }
                        if !favorites.names.isEmpty {
                            favoritesList(names: favorites.names)
                        }
                    }
                    .padding(.bottom, 40)
                }
                .padding(.horizontal, 28)
            }
            .navigationDestination(item: $route) { _ in
                PairingView(pair: pair)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(Theme.accent)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack { SettingsView() }
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showFirstLaunchName) {
                NavigationStack { DisplayNameView(isFirstLaunch: true) }
                    .presentationDetents([.medium])
                    .interactiveDismissDisabled(savedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .onChange(of: pair.role) { _, new in
                // Role dropping to .none means either the user tapped End on capture
                // or the peer left — in both cases pop all the way back to Home.
                if new == .none {
                    route = nil
                    pair.startPresenceWatch()
                }
            }
            .onAppear {
                pair.startPresenceWatch()
                if savedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    showFirstLaunchName = true
                }
            }
            .onDisappear { pair.stopPresenceWatch() }
            .onChange(of: route) { _, new in
                if new != nil { pair.stopPresenceWatch() }
            }
        }
    }

    @ViewBuilder
    private func favoritesList(names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Friends")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.dim)
                .padding(.horizontal, 4)
            ForEach(names, id: \.self) { name in
                let nearby = pair.nearbyAdvertisingNames.contains(name)
                HStack {
                    Button {
                        guard nearby else { return }
                        HapticManager.shared.light()
                        pair.quickJoin(favoriteName: name)
                        route = .quick
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: nearby ? "bolt.fill" : "bolt.slash")
                                .foregroundStyle(nearby ? Theme.accent : Theme.dim)
                            Text(nearby ? "Quick Connect to \(name)" : name)
                                .font(.system(.footnote, design: .rounded).weight(.medium))
                                .foregroundStyle(nearby ? Theme.text : Theme.dim)
                            Spacer()
                            if !nearby {
                                Text("offline")
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Theme.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.stroke))
                    }
                    .buttonStyle(.plain)
                    .disabled(!nearby)
                    Button {
                        favorites.forget(name)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.dim)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func pillButton(title: String, icon: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                Text(title).font(.system(.body, design: .rounded).weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(accent ? Theme.accent : Theme.text)
            .background(Theme.surface, in: Capsule())
            .overlay(
                Capsule().strokeBorder(accent ? Theme.accent.opacity(0.5) : Theme.stroke, lineWidth: 1)
            )
        }
    }
}

#Preview { HomeView() }
