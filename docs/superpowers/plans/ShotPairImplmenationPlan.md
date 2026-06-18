# Shot Parry — implementation plan

## Context

The repo is empty except for a one-line README. We're building **Shot Parry**, a SwiftUI iOS app where two iPhones pair up over a local peer-to-peer connection; the host taps the shutter and both phones capture simultaneously, exchange photos, and each device displays/saves the same horizontally- or vertically-stacked composite. Aimed at two friends pointing phones at each other to capture both sides of a scene (e.g. hikers + view). UI is intentionally minimal. Code is structured so RAW capture can be added later without restructuring.

## Architecture

```
                        HomeView
                       /        \
                  Host           Join
                    \             /
                     PairingView          (MultipeerConnectivity discovery)
                          │ both peers connected
                          ▼
                     CaptureView ──────────► AxisPicker (segmented)
                     │   ▲    │
        host shutter │   │    │ preview
                     ▼   │    ▼
       PairSession ◄─┐   │   CameraPreviewView  (UIViewRepresentable
       send .capture│   │                       over AVCaptureVideoPreviewLayer)
                    │   │    ▲
                    │   │    │
                    ▼   │    │
              (both phones receive .capture)
                          │
                          ▼
                  CameraController.capturePhoto()  →  jpeg Data
                          │
                          ▼
              PairSession.send(.photo(triggerID, data))
                          │ both halves arrive
                          ▼
              PhotoStacker.stack(host, guest, axis)  → UIImage
                          │
                          ▼
                     ResultView ──► Share sheet / Save to Photos / New Shot
```

Networking and camera each live behind a single `ObservableObject` so SwiftUI views stay thin.

## Files to create

Single iOS app target, SwiftUI lifecycle, iOS 17 deployment target.

- `ShotParry.xcodeproj/project.pbxproj` — minimal single-target project (one app target, no tests/extensions).
- `ShotParry.xcodeproj/project.xcworkspace/contents.xcworkspacedata`
- `ShotParry/ShotParryApp.swift` — `@main App` with `WindowGroup { HomeView() }`.
- `ShotParry/Info.plist` — usage descriptions + Bonjour services (see Permissions).
- `ShotParry/Assets.xcassets/{AppIcon.appiconset, AccentColor.colorset, Contents.json}` — empty placeholders so the project builds.
- `ShotParry/Views/HomeView.swift` — two buttons: **Host a Pair** / **Join a Pair**.
- `ShotParry/Views/PairingView.swift` — host: shows own peer name + "waiting for guest"; guest: list of discovered peers, tap to invite. Auto-advances to `CaptureView` on `MCSessionState.connected`.
- `ShotParry/Views/CaptureView.swift` — full-screen preview, segmented Axis toggle (host only; pushes via `.axisChange`), shutter (host only). Shows a small "guest connected" pip; guest sees "waiting for host to shoot".
- `ShotParry/Views/CameraPreviewView.swift` — `UIViewRepresentable` wrapping a `UIView` whose layer is an `AVCaptureVideoPreviewLayer` connected to the session from `CameraController`.
- `ShotParry/Views/ResultView.swift` — displays composite; buttons: **Share** (`UIActivityViewController`), **Save to Photos** (`PHPhotoLibrary.shared().performChanges`), **New Shot** (pops back to `CaptureView`).
- `ShotParry/Camera/CameraController.swift` — `ObservableObject` owning `AVCaptureSession`, back wide-angle `AVCaptureDevice`, `AVCapturePhotoOutput`. Exposes `start()`, `stop()`, `capturePhoto(format:) async throws -> Data`. `CaptureFormat` enum (`.jpeg`, `.rawPlusJPEG` — only `.jpeg` wired up in v1, raw case stubbed with `fatalError("not implemented")` to lock the shape).
- `ShotParry/Networking/PairSession.swift` — `ObservableObject` wrapping `MCSession` + `MCNearbyServiceAdvertiser` + `MCNearbyServiceBrowser`. Service type `"shot-parry"`. Publishes `state: ConnectionState`, `discoveredPeers: [MCPeerID]`, `role: Role`. Methods `host()`, `join()`, `invite(_:)`, `send(_ message: PairMessage)`. Routes incoming `Data` through `JSONDecoder` and calls an `onMessage: (PairMessage) -> Void` closure set by the owning view model.
- `ShotParry/Networking/PairMessage.swift` — `Codable` enum:
  - `.capture(triggerID: UUID)`
  - `.photo(triggerID: UUID, jpeg: Data)`
  - `.axisChange(Axis)`
  Designed so RAW can be added later as `.rawPhoto(triggerID:, dng: Data)` without breaking the v1 cases (decoder ignores unknown cases on the receive side by returning `nil`).
- `ShotParry/Composition/PhotoStacker.swift` — pure function `stack(top: UIImage, bottom: UIImage, axis: Axis) -> UIImage` using `UIGraphicsImageRenderer`. Vertical: scale both to a common width = min(width₁, width₂), draw stacked. Horizontal: same with common height. Host's image is always top/left so both devices produce a byte-identical composite from the same inputs.
- `ShotParry/Model/Axis.swift` — `enum Axis: String, Codable { case vertical, horizontal }`.

## Capture flow specifics

1. **Pairing** — Host calls `MCNearbyServiceAdvertiser.startAdvertisingPeer()` immediately on entering `PairingView`. Guest calls `MCNearbyServiceBrowser.startBrowsingForPeers()`. On guest tap, browser invites with default `MCSession`. Both views observe `PairSession.state` and navigate to `CaptureView` on `.connected`.

2. **Synchronized trigger** — Host shutter generates a `UUID` and calls a single function that both (a) sends `.capture(triggerID)` to the peer and (b) starts its own local capture on the same code path the guest takes on receive. Sync is "best effort" — no clock alignment — which is fine for v1.

3. **Photo exchange** — Each device, in the `AVCapturePhotoCaptureDelegate` completion, sends `.photo(triggerID, jpeg)` to the peer and stores its own JPEG keyed by `triggerID` in a small in-memory dictionary on the view model. When both halves are present for a `triggerID`, the view model runs `PhotoStacker.stack` and navigates to `ResultView`.

4. **Axis change** — Segmented picker in `CaptureView` (host-only enabled). On change, host sends `.axisChange(axis)`; guest applies it to its own view model so both compose the same axis.

5. **Result** — Each device composes locally (deterministic from inputs + role); composite is not re-transmitted. Both share/save independently via standard system sheets.

## Permissions (Info.plist)

- `NSCameraUsageDescription` — "Shot Parry needs the camera to take your half of the shot."
- `NSPhotoLibraryAddUsageDescription` — "Save your paired shots to Photos."
- `NSLocalNetworkUsageDescription` — "Shot Parry pairs with a nearby phone over the local network."
- `NSBonjourServices` — `["_shot-parry._tcp", "_shot-parry._udp"]`.

## RAW groundwork (deliberately minimal for v1)

- `CaptureFormat` enum on `CameraController` exists with `.jpeg` and `.rawPlusJPEG` cases.
- `PairMessage` is a `Codable` enum so adding `.rawPhoto` later is additive.
- `capturePhoto(format:)` takes the enum so adding the raw branch later doesn't touch call sites.
- No UI toggle yet; no DNG exchange yet — explicitly out of scope.

## Verification

Cannot fully test in the simulator (real camera + Bluetooth/Wi-Fi peer discovery). The implementer should:

1. `xcodebuild -project ShotParry.xcodeproj -scheme ShotParry -destination 'generic/platform=iOS' build` — confirms the project builds and links.
2. Add one unit test for `PhotoStacker.stack` with two synthetic `UIImage`s of known sizes — assert composite dimensions and that pixel (0,0) comes from the host image. (Test target optional; skip if it complicates the pbxproj — verify in a temporary scratch file instead.)
3. Manual smoke test on two physical iPhones on the same Wi-Fi: Host on A, Join on B, point at each other, tap shutter on A, both phones show the same composite within ~1–2 s. Tap Save on each — confirm matching image in Photos on both. Flip axis on host, repeat.

Order of implementation: pbxproj + Info.plist + asset stubs → `Axis` + `PairMessage` → `PairSession` → `CameraController` + `CameraPreviewView` → `PhotoStacker` → views (`HomeView` → `PairingView` → `CaptureView` → `ResultView`) → build → manual test.
