# ShotPair

ShotPair is an iOS app that pairs two iPhones over the local network (MultipeerConnectivity / Bonjour) so a tap on the host phone triggers a simultaneous photo capture on both devices, then exchanges JPEGs and renders a single deterministic vertical-or-horizontal composite on both phones. Host always renders on top/left; guest on bottom/right.

## Screenshot

_Screenshot pending._

## Requirements

- iOS 17 or later on both devices
- Both phones on the same Wi-Fi network
- Bonjour / Local Network permission accepted on first launch
- Camera and Photo Library Add permissions

## Build

```bash
xcodebuild -project ShotPair/ShotPair.xcodeproj \
  -scheme ShotPair \
  -destination 'generic/platform=iOS' \
  -configuration Debug build \
  CODE_SIGNING_ALLOWED=NO
```

Open `ShotPair/ShotPair.xcodeproj` in Xcode 26+ and run on a real device for camera access.

## Pairing two devices

1. Phone A: tap **Host**. It begins advertising over Bonjour.
2. Phone B: tap **Join**. A list of nearby hosts appears.
3. Phone B: tap Phone A's name to connect. Both phones move to the capture screen.
4. Phone A (host): pick vertical or horizontal stacking axis at the bottom of the screen.
5. Phone A: tap the shutter. Both phones capture, exchange JPEGs, and show the same composite.
6. Either phone: **Save** to write the composite to Photos, **Share** to invoke the system share sheet, or **Done** to return for another shot.

## Architecture

- `Networking/PairSession.swift` — MultipeerConnectivity host/join + reliable message channel
- `Networking/PairMessage.swift` — Codable wire protocol (`capture`, `photo`, `axisChange`)
- `Camera/CameraController.swift` — `AVCaptureSession` wrapper with async JPEG capture
- `Composition/PhotoStacker.swift` — pure deterministic image composition
- `Views/` — SwiftUI screens (Home / Pairing / Capture / Result)

## Roadmap

- v1.2: RAW (DNG) capture alongside the JPEG composite
