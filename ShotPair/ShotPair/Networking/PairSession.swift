import Foundation
import Combine
import MultipeerConnectivity
import UIKit

enum PairRole {
    case none, host, guest
}

enum ConnectionState: Equatable {
    case idle, advertising, browsing, connecting, connected, failed(String)
}

@MainActor
final class PairSession: NSObject, ObservableObject {
    static let serviceType = "shot-parry"

    @Published var state: ConnectionState = .idle
    @Published var role: PairRole = .none
    @Published var connectedPeer: MCPeerID?
    @Published var roomCode: String = ""

    // Peer wall-clock minus host wall-clock, in ms. Set on the guest after one ping/pong with the host.
    // Guest adds this to any host-scheduled timestamp to translate it into local clock.
    // ponytail: single-round estimate; upgrade to NTP-style averaging if drift matters.
    @Published var peerOffsetFromHostMillis: Int64 = 0

    // Non-fatal send error. Callers check this right after pair.send(...) to surface UI.
    @Published var lastSendError: String?

    // Non-nil when the peer dropped out (explicit .leave or session.notConnected after we'd been connected).
    // HomeView reads this to show a banner; CaptureView reads it to bail back to Home.
    @Published var peerLeftReason: String?

    // True once clock-sync's ping/pong has produced a valid offset (host: pong received,
    // guest: clockOffset received). CaptureView gates the long-press countdown on this.
    @Published var clockSyncCompleted: Bool = false

    // True while we're trying to re-establish a dropped connection without bailing.
    @Published var reconnecting: Bool = false
    private var reconnectTask: Task<Void, Never>?

    // Names currently advertising on the local network. Driven by a passive browser
    // that runs only while HomeView is visible; lets the UI gate "Quick Connect to <name>"
    // chips on actual proximity.
    @Published var nearbyAdvertisingNames: Set<String> = []
    private var presenceBrowser: MCNearbyServiceBrowser?

    var peerDisplayName: String { connectedPeer?.displayName ?? "" }

    var onMessage: ((PairMessage) -> Void)?

    let myPeerID: MCPeerID
    private(set) var session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    static let displayNameKey = "shotpair.displayName"

    override init() {
        let custom = (UserDefaults.standard.string(forKey: Self.displayNameKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = custom.isEmpty ? UIDevice.current.name : custom
        self.myPeerID = MCPeerID(displayName: name)
        self.session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        self.session.delegate = self
    }

    func host() {
        resetSession()
        roomCode = String(format: "%06d", Int.random(in: 0...999999))
        role = .host
        state = .advertising
        advertiser = MCNearbyServiceAdvertiser(peer: myPeerID, discoveryInfo: ["code": roomCode], serviceType: Self.serviceType)
        advertiser?.delegate = self
        advertiser?.startAdvertisingPeer()
    }

    func join(code: String) {
        resetSession()
        roomCode = code
        pendingQuickTarget = nil
        role = .guest
        state = .browsing
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        browser?.delegate = self
        browser?.startBrowsingForPeers()
    }

    // Skip the code-entry dance — accept whatever code the saved favorite is broadcasting.
    func quickJoin(favoriteName: String) {
        resetSession()
        roomCode = ""
        pendingQuickTarget = favoriteName
        role = .guest
        state = .browsing
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        browser?.delegate = self
        browser?.startBrowsingForPeers()
    }

    // Non-nil while a quick-connect attempt is pending. PairingView reads this to
    // render the minimal "Connecting to NAME" screen instead of code tiles.
    @Published private(set) var pendingQuickTarget: String?

    func stop() {
        // Snapshot the current owned objects. If the user re-pairs in the next 250 ms
        // the snapshot prevents the delayed cleanup from clobbering the new session.
        let oldSession = session
        let oldAdv = advertiser
        let oldBrowser = browser
        cancelInFlightSends()
        if state == .connected, !oldSession.connectedPeers.isEmpty,
           let data = try? JSONEncoder().encode(PairMessage.leave) {
            try? oldSession.send(data, toPeers: oldSession.connectedPeers, with: .reliable)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                oldAdv?.stopAdvertisingPeer()
                oldBrowser?.stopBrowsingForPeers()
                oldSession.disconnect()
            }
        } else {
            oldAdv?.stopAdvertisingPeer()
            oldBrowser?.stopBrowsingForPeers()
            oldSession.disconnect()
        }
        advertiser = nil
        browser = nil
        onMessage = nil
        connectedPeer = nil
        roomCode = ""
        peerOffsetFromHostMillis = 0
        clockSyncCompleted = false
        reconnecting = false
        reconnectTask?.cancel()
        reconnectTask = nil
        pendingQuickTarget = nil
        state = .idle
        role = .none
    }

    // Mirrors stop() minus the outbound .leave — used when the peer drops on us.
    private func localTeardown() {
        cancelInFlightSends()
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session.disconnect()
        onMessage = nil
        advertiser = nil
        browser = nil
        connectedPeer = nil
        roomCode = ""
        peerOffsetFromHostMillis = 0
        clockSyncCompleted = false
        reconnecting = false
        reconnectTask?.cancel()
        reconnectTask = nil
        pendingQuickTarget = nil
        state = .idle
        role = .none
    }

    func clearPeerLeft() { peerLeftReason = nil }

    func startPresenceWatch() {
        guard presenceBrowser == nil else { return }
        let b = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        b.delegate = self
        b.startBrowsingForPeers()
        presenceBrowser = b
    }

    func stopPresenceWatch() {
        presenceBrowser?.stopBrowsingForPeers()
        presenceBrowser = nil
        nearbyAdvertisingNames.removeAll()
    }

    private func startClockSync() {
        guard role == .host else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        send(.ping(id: UUID(), sentAtMillis: now))
    }

    func send(_ message: PairMessage) {
        guard !session.connectedPeers.isEmpty else {
            lastSendError = "no peer connected"
            return
        }
        do {
            let data = try JSONEncoder().encode(message)
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
            lastSendError = nil
        } catch {
            // Keep the session alive — a single failed send shouldn't tear pairing down.
            // Caller checks lastSendError to recover the UI.
            lastSendError = error.localizedDescription
        }
    }

    // Large binary payloads (multi-MB JPEGs) go via sendResource — MC's reliable JSON
    // path quietly drops them when the channel hasn't warmed up. Resource sends stream
    // through a stable transport and retry internally. The triggerID is embedded in
    // the resource name so the receiver can match it to the in-flight capture.
    func sendPhoto(triggerID: UUID, jpeg: Data) {
        guard let peer = session.connectedPeers.first else {
            lastSendError = "no peer connected"
            return
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-\(triggerID.uuidString).jpg")
        do {
            try jpeg.write(to: tmp, options: .atomic)
        } catch {
            lastSendError = error.localizedDescription
            return
        }
        let name = "photo-\(triggerID.uuidString)"
        session.sendResource(at: tmp, withName: name, toPeer: peer) { err in
            try? FileManager.default.removeItem(at: tmp)
            if let err {
                Task { @MainActor in self.lastSendError = err.localizedDescription }
            }
        }
        lastSendError = nil
    }

    // One-shot reconnect: re-arm advertiser/browser for 6s with the same code/target name
    // before giving up and showing "peer left". Triggered by .notConnected after we were connected.
    private func attemptReconnect() {
        guard reconnectTask == nil else { return }
        let savedRole = role
        let savedCode = roomCode
        let savedTarget = pendingQuickTarget
        reconnecting = true
        // Replace the disconnected session so a fresh invite can land on it.
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        switch savedRole {
        case .host:
            advertiser?.stopAdvertisingPeer()
            advertiser = MCNearbyServiceAdvertiser(peer: myPeerID, discoveryInfo: ["code": savedCode], serviceType: Self.serviceType)
            advertiser?.delegate = self
            advertiser?.startAdvertisingPeer()
            state = .advertising
        case .guest:
            browser?.stopBrowsingForPeers()
            browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
            browser?.delegate = self
            browser?.startBrowsingForPeers()
            pendingQuickTarget = savedTarget
            state = .browsing
        case .none:
            reconnecting = false
            return
        }
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6 * 1_000_000_000)
            await MainActor.run {
                guard let self else { return }
                guard self.reconnecting, self.state != .connected else { return }
                self.reconnecting = false
                self.reconnectTask = nil
                self.peerLeftReason = "Peer left the session"
                self.localTeardown()
            }
        }
    }

    // Remove temp-dir photo files we wrote for sendResource so we don't leave MC
    // chasing buffered sends after disconnect ("Not in connected state, so giving up
    // for participant ... channel [N]"). Pure cleanup — the resource handles
    // themselves can't be cancelled, but yanking the files reduces the noise window.
    private func cancelInFlightSends() {
        let tmp = FileManager.default.temporaryDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: tmp.path) else { return }
        for name in contents where name.hasPrefix("photo-") && name.hasSuffix(".jpg") {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(name))
        }
    }

    // MCSession must be replaced fresh each attempt — a disconnected session cannot reconnect.
    private func resetSession() {
        session.disconnect()
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
    }
}

extension PairSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.state = .connected
                self.connectedPeer = peerID
                self.advertiser?.stopAdvertisingPeer()
                self.browser?.stopBrowsingForPeers()
                self.reconnectTask?.cancel()
                self.reconnectTask = nil
                self.reconnecting = false
                self.startClockSync()
                HapticManager.shared.medium()
                FavoritesStore.shared.remember(peerID.displayName)
            case .connecting:
                break
            case .notConnected:
                if self.state == .connected || self.reconnecting {
                    self.attemptReconnect()
                }
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let msg = try? JSONDecoder().decode(PairMessage.self, from: data) else { return }
        Task { @MainActor in
            // Clock-sync messages are protocol plumbing — handle here, don't forward.
            switch msg {
            case .ping(let id, let sentAtMillis):
                guard self.role == .guest else { return }
                let peerNow = Int64(Date().timeIntervalSince1970 * 1000)
                self.send(.pong(id: id, hostSentAtMillis: sentAtMillis, peerNowMillis: peerNow))
            case .pong(_, let hostSentAtMillis, let peerNowMillis):
                guard self.role == .host else { return }
                let hostNow = Int64(Date().timeIntervalSince1970 * 1000)
                let rtt = hostNow - hostSentAtMillis
                // Peer's clock at the instant its pong was generated corresponds to (hostSentAtMillis + rtt/2) in host clock.
                let peerMinusHost = peerNowMillis - (hostSentAtMillis + rtt / 2)
                self.send(.clockOffset(peerMinusHostMillis: peerMinusHost))
                self.clockSyncCompleted = true
            case .clockOffset(let off):
                guard self.role == .guest else { return }
                self.peerOffsetFromHostMillis = off
                self.clockSyncCompleted = true
            case .leave:
                self.peerLeftReason = "Peer left the session"
                self.localTeardown()
            default:
                self.onMessage?(msg)
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        guard error == nil, let localURL,
              resourceName.hasPrefix("photo-"),
              let id = UUID(uuidString: String(resourceName.dropFirst("photo-".count))),
              let data = try? Data(contentsOf: localURL)
        else { return }
        Task { @MainActor in
            self.onMessage?(.photo(triggerID: id, jpeg: data))
        }
    }
}

extension PairSession: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            // Only accept the first invitation — ignore any that arrive after we're already connecting.
            guard self.state == .advertising else {
                invitationHandler(false, nil)
                return
            }
            self.state = .connecting
            invitationHandler(true, self.session)
        }
    }
}

extension PairSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            // Presence-watch browser just records visible advertisers.
            if browser === self.presenceBrowser {
                self.nearbyAdvertisingNames.insert(peerID.displayName)
                return
            }
            guard self.state == .browsing else { return }
            let matchCode = !self.roomCode.isEmpty && info?["code"] == self.roomCode
            let matchName = self.pendingQuickTarget != nil && peerID.displayName == self.pendingQuickTarget
            guard matchCode || matchName else { return }
            // Stop browsing immediately so foundPeer can't fire again for the same host.
            self.state = .connecting
            self.browser?.stopBrowsingForPeers()
            browser.invitePeer(peerID, to: self.session, withContext: nil, timeout: 15)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            if browser === self.presenceBrowser {
                self.nearbyAdvertisingNames.remove(peerID.displayName)
            }
        }
    }
}
