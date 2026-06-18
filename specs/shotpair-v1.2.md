# ShotPair v1.2 — Polish, Smart Shutter, Camera, Composition, Monetization

## Objective
Upgrade ShotPair from a working v1 paired-capture app into a premium-feeling iOS product: snappier startup and input, a clock-synced smart shutter, real lens/grid controls, animated composition, monetization via tip jar, themed UI with matching alternate app icons, and a local "Favorites" Quick Connect that needs no server. One spec, five phases. Used by two iPhone owners standing near each other who want a single combined photo without a tripod or third party.

## Requirements

### Phase 1 — Bugs & Snappiness

1. On the Join (pairing) screen, the code/name text field shall auto-focus when the view appears, using `@FocusState` bound and set to `true` inside `.onAppear`. The keyboard must be visible without the user tapping the field.
2. `AVCaptureSession` configuration (`beginConfiguration`, input/output wiring, `startRunning`) shall run on a background queue (`DispatchQueue.global(qos: .userInitiated)` or a dedicated session queue). Only UI updates (preview layer attach, state publishing) may hop back to the main thread. No `startRunning` call may execute on the main thread.
3. A `HapticManager` class (singleton or shared instance) shall wrap `UIImpactFeedbackGenerator` with three methods: `light()` for selection/toggle taps, `medium()` for peer-connected events, `heavy()` for shutter fire. Generators must be `prepare()`-d before triggering so the snap is crisp. All three call sites must be wired.

### Phase 2 — Smart Shutter & Synced Countdown

4. The shutter button shall recognize two gestures: short tap = instant capture, long press (≥ 0.4s) = start a 3-second countdown. Both gestures must be reachable from the same button without ghost-firing.
5. Countdown sync: on long-press the Host shall compute `fireAt = Date().addingTimeInterval(3)` and send that absolute timestamp (as `timeIntervalSince1970`) to the Guest in a `PairMessage` case. Both devices schedule the capture against their own system clock so they fire within the same millisecond regardless of MPC latency.
6. Both devices shall display a visible countdown (3 → 2 → 1) driven off the same target timestamp, not off a "received now" message.

### Phase 3 — Camera Hardware

7. `CameraController` shall enumerate available back lenses via `AVCaptureDevice.DiscoverySession` (ultra-wide `.builtInUltraWideCamera`, wide `.builtInWideAngleCamera`, telephoto `.builtInTelephotoCamera`) plus the front camera, and expose only the lenses the current device actually has.
8. A lens-picker UI shall appear above the shutter button showing the available zoom factors (e.g. `.5` / `1` / `2` or `3` or `5`) and a front-camera toggle. Tapping a factor switches the active `AVCaptureDevice` (or sets `videoZoomFactor` for digital steps if a dedicated lens is unavailable).
9. A rule-of-thirds grid overlay shall be available in the viewfinder, toggled by an `@AppStorage("showGrid")` boolean exposed in a settings affordance. The grid must not be captured into the photo.

### Phase 4 — Composition, Animation, Optimistic UI

10. After a paired shot completes, `PhotoStacker` shall accept a layout mode (`.vertical` / `.horizontal`) and produce the combined image accordingly. A toggle in the post-capture view shall switch between the two layouts live without re-requesting the photos.
11. The instant the shutter fires, the local `AVCaptureVideoPreviewLayer` shall freeze (snapshot the current frame and display it on top of the preview) so the UI does not appear to wait on the network.
12. When the guest photo arrives, the two frozen viewfinders shall animate via `.matchedGeometryEffect` into the chosen stacked layout, then shrink and slide into a "Photo Drawer" icon in a bottom corner. Tapping the drawer opens a gallery of past combined shots.

### Phase 5 — Monetization & Customization

13. A "Tip the Developer" view shall use StoreKit 2 with three consumable tip tiers (small / medium / large). Successful purchase shows a thank-you state and a heavy haptic; failures surface a readable error and leave no charge.
14. Primary SwiftUI colors (accent + background) shall read from a `@AppStorage("theme")` enum so changing the theme restyles the whole app without restart.
15. Each theme shall have a matching alternate app icon. Changing the theme calls `UIApplication.shared.setAlternateIconName(_:)` to swap the home-screen icon. The system confirmation alert is acceptable.

### Local Favorites (replaces cloud login)

16. On successful pairing, the peer's `MCPeerID.displayName` shall be persisted to a local Favorites store (`UserDefaults` or SwiftData — pick one, stay consistent).
17. On the Home/Join screen, if a saved favorite's display name is currently being advertised on the local network, surface a "Quick Connect to <name>" button that initiates the invitation handshake automatically. No accounts, no servers, no network calls beyond MPC.
18. The user shall be able to view and remove favorites.

## Edge Cases

- Pairing screen opened with no network permission yet → focus still fires, MPC errors surface a readable message.
- Camera permission denied → viewfinder shows a permission-prompt state, shutter disabled, no crash.
- Long-press starts countdown then user lifts and re-taps within the 3s window → ignore the tap, let the countdown complete (or expose a cancel affordance — pick one and stick to it).
- Clock skew between paired devices: if `fireAt` is already in the past on the Guest when received, fire immediately rather than skipping.
- Lens switch mid-countdown → block lens changes once countdown starts.
- Grid `@AppStorage` toggled mid-capture → grid state at shutter time wins; do not redraw captured photo.
- StoreKit: user cancels purchase, network drops, sandbox account → no crash, no double-charge, UI returns to idle.
- `setAlternateIconName` returns an error (icon asset missing) → revert theme selection or warn; never crash.
- Favorites: same `displayName` from two different devices → treat as one entry, allow rename or delete; do not silently auto-connect to the wrong one (require at least one confirmed prior pairing).
- Photo Drawer opened with zero saved combined shots → empty-state view, not a blank screen.

## Definition of Done

- [ ] Join screen keyboard appears immediately on view appear (verified on device).
- [ ] App launches without dropped frames in the first second after camera comes up (no main-thread `startRunning`; verify with Instruments or Xcode main-thread checker).
- [ ] Light/medium/heavy haptics fire at selection / peer-connect / shutter respectively.
- [ ] Tap = instant capture, long-press = 3s countdown; both reachable from the same button.
- [ ] Two paired devices fire within ~50ms of each other on the same Wi-Fi (manual stopwatch test across 5 trials).
- [ ] Lens picker shows only lenses present on the test device; switching changes the active feed.
- [ ] Rule-of-thirds grid toggles on/off via settings and persists across launches.
- [ ] Post-capture layout toggle switches vertical ↔ horizontal without re-requesting photos.
- [ ] Preview freezes at shutter; matched-geometry animation runs into the Photo Drawer; drawer opens a gallery.
- [ ] Three StoreKit tip tiers purchasable in sandbox; cancel/failure paths handled.
- [ ] Theme change restyles the app and offers to change the home-screen icon; alternate icons load.
- [ ] After one successful pairing, the peer appears as a "Quick Connect" favorite on next launch when advertising.
- [ ] All existing unit tests still pass; new logic (countdown timestamp scheduling, PhotoStacker layout, Favorites store) has at least one test each.
- [ ] App builds clean for iOS 17+ (or current minimum), no new warnings, no force-unwraps introduced in new code.
