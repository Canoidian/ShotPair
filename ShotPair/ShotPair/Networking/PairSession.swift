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

    var peerDisplayName: String { connectedPeer?.displayName ?? "" }

    var onMessage: ((PairMessage) -> Void)?

    let myPeerID: MCPeerID
    private(set) var session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    override init() {
        let name = UIDevice.current.name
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
        role = .guest
        state = .browsing
        browser = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        browser?.delegate = self
        browser?.startBrowsingForPeers()
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session.disconnect()
        onMessage = nil
        advertiser = nil
        browser = nil
        connectedPeer = nil
        roomCode = ""
        state = .idle
        role = .none
    }

    func send(_ message: PairMessage) {
        guard !session.connectedPeers.isEmpty else { return }
        do {
            let data = try JSONEncoder().encode(message)
            // Preview frames are best-effort — drop them rather than clog the reliable channel.
            let mode: MCSessionSendDataMode = message.isPreview ? .unreliable : .reliable
            try session.send(data, toPeers: session.connectedPeers, with: mode)
        } catch {
            if !message.isPreview {
                state = .failed("send: \(error.localizedDescription)")
            }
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
            case .connecting:
                break
            case .notConnected:
                if self.state == .connected {
                    self.state = .failed("peer disconnected")
                }
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let msg = try? JSONDecoder().decode(PairMessage.self, from: data) else { return }
        Task { @MainActor in
            self.onMessage?(msg)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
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
            guard info?["code"] == self.roomCode, self.state == .browsing else { return }
            // Stop browsing immediately so foundPeer can't fire again for the same host.
            self.state = .connecting
            self.browser?.stopBrowsingForPeers()
            browser.invitePeer(peerID, to: self.session, withContext: nil, timeout: 15)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
