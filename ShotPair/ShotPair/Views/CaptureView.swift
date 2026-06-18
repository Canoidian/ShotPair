import SwiftUI
import UIKit
import Combine
import Photos

@MainActor
final class CaptureViewModel: ObservableObject {
    @Published var axis: StackAxis = .horizontal
    @Published var capturing = false
    @Published var statusText: String = ""
    @Published var countdown: Int? = nil
    @Published var toast: String? = nil
    @Published var flash: FlashMode = .off
    @Published var photosDenied: Bool = false

    // Frozen preview frame shown over the live feed from shutter press until composite arrives.
    @Published var frozenFrame: UIImage? = nil

    @Published var trayThumb: UIImage? = nil

    enum CapturePhase: Equatable {
        case idle, awaiting, composed, docked
    }
    @Published var phase: CapturePhase = .idle
    @Published var localFrozen: UIImage? = nil
    @Published var remoteFrozen: UIImage? = nil
    @Published var composite: UIImage? = nil

    // ponytail: downscaled (~720px) copies fed to matchedGeometryEffect so
    // SwiftUI isn't asked to interpolate 4096px UIImages mid-animation.
    @Published var localFrozenPreview: UIImage? = nil
    @Published var remoteFrozenPreview: UIImage? = nil
    @Published var compositePreview: UIImage? = nil

    // Cached halves of the most recent paired shot — kept around so the layout
    // toggle can re-stack without re-requesting photos from the peer.
    @Published var lastLocal: UIImage? = nil
    @Published var lastRemote: UIImage? = nil

    let camera: CameraController
    let pair: PairSession
    let isHost: Bool

    var hostOrientation: UIDeviceOrientation = .portrait

    private var localPhotos: [UUID: Data] = [:]
    private var remotePhotos: [UUID: Data] = [:]
    private var activeTriggerID: UUID?
    private var countdownTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var captureTimeoutTask: Task<Void, Never>?
    private var booted = false
    private var nestedSinks: Set<AnyCancellable> = []

    private static let captureTimeoutSeconds: UInt64 = 20

    var hasSeenLongPressHint: Bool {
        get { UserDefaults.standard.bool(forKey: "hasSeenLongPressHint") }
        set { UserDefaults.standard.set(newValue, forKey: "hasSeenLongPressHint") }
    }

    init(pair: PairSession, camera: CameraController) {
        self.pair = pair
        self.camera = camera
        self.isHost = pair.role == .host
        pair.onMessage = { [weak self] msg in self?.handle(msg) }
        // SwiftUI doesn't auto-propagate nested ObservableObject changes —
        // forward pair/camera updates so the capture UI re-renders on flags
        // like reconnecting / camera.interrupted.
        pair.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &nestedSinks)
        camera.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &nestedSinks)
    }

    func bootCamera() async {
        pair.onMessage = { [weak self] msg in self?.handle(msg) }
        UIApplication.shared.isIdleTimerDisabled = true
        // ponytail: configure() is idempotent; PairingView pre-warms it.
        await camera.configure()
        camera.start()
        booted = true
        // Photos auth + tray thumb run in background — they must not block the live preview.
        Task { [weak self] in await self?.loadPhotosAuthAndThumb() }
    }

    private func loadPhotosAuthAndThumb() async {
        let initial = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch initial {
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            photosDenied = (status == .denied || status == .restricted)
        case .denied, .restricted:
            photosDenied = true
        default:
            photosDenied = false
        }
        if let asset = ShotPairLibrary.fetchAll().first {
            let img = await ShotPairLibrary.loadImage(for: asset, targetSize: CGSize(width: 240, height: 240))
            if let img { trayThumb = img }
        }
    }

    func teardown() {
        countdownTask?.cancel()
        toastTask?.cancel()
        captureTimeoutTask?.cancel()
        camera.stopAndDrain()
        pair.onMessage = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func setAxis(_ a: StackAxis) {
        axis = a
        HapticManager.shared.light()
        if isHost { pair.send(.axisChange(a)) }
        // Re-stack last shot if both halves are still around.
        if let l = lastLocal, let r = lastRemote {
            let host = isHost ? l : r
            let guest = isHost ? r : l
            let stacked = PhotoStacker.stack(top: host, bottom: guest, axis: a)
            composite = stacked
            trayThumb = stacked
        }
    }

    func cycleFlash() {
        guard isHost else { return }
        flash = flash.next()
        pair.send(.flashChange(flash))
        HapticManager.shared.light()
    }

    // Tap: fire immediately, no countdown.
    func shootInstant() {
        guard isHost, !capturing, countdown == nil, phase == .idle else { return }
        let snapped: StackAxis = hostOrientation.isLandscape ? .vertical : .horizontal
        axis = snapped
        pair.send(.axisChange(snapped))
        if let err = pair.lastSendError { showToast("Send failed — \(err)"); return }
        frozenFrame = camera.latestFrame()
        let id = UUID()
        activeTriggerID = id
        capturing = true
        statusText = ""
        HapticManager.shared.heavy()
        pair.send(.capture(triggerID: id))
        if let err = pair.lastSendError {
            capturing = false
            showToast("Send failed — \(err)")
            return
        }
        armCaptureTimeout(id: id)
        Task { await localCapture(id: id) }
    }

    // Long-press: 3s synced countdown. Lead time = 1500ms sync buffer + 3000ms countdown
    // so the guest has slack to receive the message and translate to local clock even
    // if clock-sync hasn't completed yet.
    func shootCountdown() {
        guard isHost, !capturing, countdown == nil, phase == .idle else { return }
        let snapped: StackAxis = hostOrientation.isLandscape ? .vertical : .horizontal
        axis = snapped
        pair.send(.axisChange(snapped))
        if let err = pair.lastSendError { showToast("Send failed — \(err)"); return }
        let id = UUID()
        activeTriggerID = id
        capturing = true
        statusText = ""
        Task { @MainActor in
            // Wait up to 800ms for clock sync if it hasn't landed yet.
            if !self.pair.clockSyncCompleted {
                self.showToast("Syncing…")
                for _ in 0..<8 {
                    if self.pair.clockSyncCompleted { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            let startsAtMs = Int64(Date().timeIntervalSince1970 * 1000) + 4500
            self.pair.send(.countdown(triggerID: id, startsAtMillis: startsAtMs))
            if let err = self.pair.lastSendError {
                self.capturing = false
                self.showToast("Send failed — \(err)")
                return
            }
            self.runCountdown(id: id, startsAtMs: startsAtMs, fireCapture: true, freezeAtEnd: true)
        }
    }

    private func armCaptureTimeout(id: UUID) {
        captureTimeoutTask?.cancel()
        captureTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.captureTimeoutSeconds * 1_000_000_000)
            await MainActor.run {
                guard let self else { return }
                guard self.activeTriggerID == id, self.composite == nil else { return }
                // Don't destroy collected data — MC sendResource for multi-MB JPEGs
                // can run >20s on weak links. Keep both halves so a late arrival
                // can still compose. Just surface a toast and unfreeze the UI.
                self.capturing = false
                self.statusText = ""
                self.frozenFrame = nil
                self.showToast("Slow connection — waiting…")
            }
        }
    }

    private func cancelCaptureTimeout() {
        captureTimeoutTask?.cancel()
        captureTimeoutTask = nil
    }

    private func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await MainActor.run { self?.toast = nil }
        }
    }

    func dismissLongPressHint() {
        hasSeenLongPressHint = true
        objectWillChange.send()
    }

    private func runCountdown(id: UUID, startsAtMs: Int64, fireCapture: Bool,
                              freezeAtEnd: Bool = false) {
        countdownTask?.cancel()
        let target = startsAtMs + (isHost ? 0 : pair.peerOffsetFromHostMillis)
        countdownTask = Task { [weak self] in
            // Show countdown numbers in the final 3s, regardless of total wait.
            let countdownStartMs = target - 3000
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let waitMs = max(0, countdownStartMs - nowMs)
            try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
            for n in [3, 2, 1] {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.countdown = n
                    HapticManager.shared.light()
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.countdown = nil
                if freezeAtEnd { self?.frozenFrame = self?.camera.latestFrame() }
                HapticManager.shared.heavy()
            }
            if fireCapture, let self {
                await self.fireCaptureAfterCountdown(id: id)
            }
        }
    }

    private func fireCaptureAfterCountdown(id: UUID) async {
        statusText = "Capturing…"
        pair.send(.capture(triggerID: id))
        if let err = pair.lastSendError {
            showToast("Send failed — \(err)")
            capturing = false
            statusText = ""
            return
        }
        armCaptureTimeout(id: id)
        await localCapture(id: id)
    }

    private func handle(_ msg: PairMessage) {
        switch msg {
        case .capture(let id):
            guard !isHost else { return }
            activeTriggerID = id
            capturing = true
            statusText = "Capturing…"
            HapticManager.shared.heavy()
            armCaptureTimeout(id: id)
            Task { await localCapture(id: id) }
        case .photo(let id, let data):
            remotePhotos[id] = data
            tryCompose(id: id)
        case .axisChange(let a):
            if !isHost { axis = a }
        case .countdown(let id, let startsAtMs):
            guard !isHost else { return }
            activeTriggerID = id
            capturing = true
            runCountdown(id: id, startsAtMs: startsAtMs, fireCapture: false)
        case .flashChange(let f):
            if !isHost { flash = f }
        case .ping, .pong, .clockOffset, .leave:
            break
        }
    }

    private func localCapture(id: UUID) async {
        do {
            let data = try await camera.capturePhoto(flash: flash)
            localPhotos[id] = data
            pair.sendPhoto(triggerID: id, jpeg: data)
            if let err = pair.lastSendError {
                showToast("Send failed — \(err)")
                capturing = false
                statusText = ""
                localPhotos.removeValue(forKey: id)
                return
            }
            capturing = false
            statusText = ""
            tryCompose(id: id)
        } catch {
            statusText = "capture failed: \(error)"
            capturing = false
            frozenFrame = nil
            cancelCaptureTimeout()
        }
    }

    private func tryCompose(id: UUID) {
        guard let local = localPhotos[id], let remote = remotePhotos[id] else { return }
        guard id == activeTriggerID else {
            localPhotos.removeValue(forKey: id)
            remotePhotos.removeValue(forKey: id)
            return
        }
        let currentAxis = axis
        let isHostLocal = isHost
        localPhotos.removeValue(forKey: id)
        remotePhotos.removeValue(forKey: id)

        Task { [weak self] in
            let composed = await Self.composeOffMain(
                localJPEG: local,
                remoteJPEG: remote,
                isHost: isHostLocal,
                axis: currentAxis
            )
            await MainActor.run {
                guard let self else { return }
                guard id == self.activeTriggerID else { return }
                guard let composed else {
                    self.statusText = "decode failed"
                    self.capturing = false
                    self.frozenFrame = nil
                    return
                }
                self.cancelCaptureTimeout()
                self.lastLocal = composed.localImg
                self.lastRemote = composed.remoteImg
                self.localFrozen = composed.localImg
                self.remoteFrozen = composed.remoteImg
                self.composite = composed.stacked
                self.localFrozenPreview = composed.localPreview
                self.remoteFrozenPreview = composed.remotePreview
                self.compositePreview = composed.stackedPreview
                self.capturing = false
                self.statusText = ""
                self.frozenFrame = nil

                Task {
                    if let assetID = await ShotPairLibrary.saveComposite(composed.stacked) {
                        ShotPairLibrary.saveHalves(
                            host: isHostLocal ? local : remote,
                            guest: isHostLocal ? remote : local,
                            for: assetID
                        )
                    }
                }

                self.runPostShotAnimation()
            }
        }
    }

    private struct ComposedResult {
        let localImg: UIImage
        let remoteImg: UIImage
        let stacked: UIImage
        let localPreview: UIImage
        let remotePreview: UIImage
        let stackedPreview: UIImage
    }

    // ponytail: detached. Decode + stack + thumbnail all happen off main.
    private static func composeOffMain(localJPEG: Data, remoteJPEG: Data,
                                       isHost: Bool, axis: StackAxis) async -> ComposedResult? {
        await Task.detached(priority: .userInitiated) { () -> ComposedResult? in
            guard let localImg = UIImage(data: localJPEG),
                  let remoteImg = UIImage(data: remoteJPEG) else { return nil }
            let hostImg = isHost ? localImg : remoteImg
            let guestImg = isHost ? remoteImg : localImg
            let stacked = PhotoStacker.stack(top: hostImg, bottom: guestImg, axis: axis)
            let previewSize = CGSize(width: 720, height: 720)
            let localPrev = localImg.preparingThumbnail(of: previewSize) ?? localImg
            let remotePrev = remoteImg.preparingThumbnail(of: previewSize) ?? remoteImg
            let stackedPrev = stacked.preparingThumbnail(of: previewSize) ?? stacked
            return ComposedResult(
                localImg: localImg, remoteImg: remoteImg, stacked: stacked,
                localPreview: localPrev, remotePreview: remotePrev, stackedPreview: stackedPrev
            )
        }.value
    }

    // Three-phase matched-geometry animation:
    //   awaiting -> composed: two halves snap from screen-half rects into the stacked composite frame.
    //   composed -> docked:   composite shrinks via matched-geometry into the tray drawer button.
    private func runPostShotAnimation() {
        phase = .awaiting
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                self?.phase = .composed
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                self?.phase = .docked
            }
            try? await Task.sleep(nanoseconds: 550_000_000)
            if let img = self?.composite { self?.trayThumb = img }
            self?.phase = .idle
            self?.localFrozen = nil
            self?.remoteFrozen = nil
            self?.composite = nil
            self?.localFrozenPreview = nil
            self?.remoteFrozenPreview = nil
            self?.compositePreview = nil
        }
    }
}

struct CaptureView: View {
    @StateObject private var vm: CaptureViewModel
    @ObservedObject private var favorites = FavoritesStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var shotNS
    @State private var showGallery = false
    @AppStorage("showGrid") private var showGrid: Bool = false

    init(pair: PairSession, camera: CameraController) {
        _vm = StateObject(wrappedValue: CaptureViewModel(pair: pair, camera: camera))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.bg.ignoresSafeArea()
                CameraPreviewView(session: vm.camera.session)
                    .ignoresSafeArea()

                if showGrid {
                    GridOverlay().ignoresSafeArea()
                }

                if let frozen = vm.frozenFrame {
                    // Without an explicit frame, scaledToFill lets the image overflow
                    // the ZStack's intrinsic size, which then pulls the VStack center
                    // off-axis and stays shifted after the image clears.
                    Image(uiImage: frozen)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .ignoresSafeArea()
                        .transition(.opacity)
                }

                if vm.countdown != nil || vm.capturing {
                    Color.black.opacity(0.4).ignoresSafeArea()
                }

                VStack {
                    topBar
                    Spacer()
                    if !vm.statusText.isEmpty {
                        Text(vm.statusText)
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    if vm.photosDenied {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("Enable Photos access in Settings to save shots")
                                .font(.system(.footnote, design: .rounded).weight(.medium))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .padding(.bottom, 10)
                    }

                    LensPickerView(camera: vm.camera)
                        .padding(.bottom, 10)
                        .opacity(vm.countdown == nil ? 1 : 0.4)
                        .disabled(vm.countdown != nil || vm.capturing)

                    bottomBar
                        .padding(.bottom, 36)
                }

                if let n = vm.countdown {
                    countdownNumber(n)
                }

                postShotOverlay(in: geo.size)
                    .allowsHitTesting(false)

                if vm.camera.interrupted || vm.pair.reconnecting {
                    VStack {
                        Text(vm.pair.reconnecting ? "Reconnecting…" : "Camera interrupted")
                            .font(.system(.footnote, design: .rounded).weight(.medium))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 8)
                        Spacer()
                    }
                    .transition(.opacity)
                }

                if let toast = vm.toast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(.footnote, design: .rounded).weight(.medium))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 200)
                            .transition(.opacity)
                    }
                }

                if !vm.hasSeenLongPressHint && vm.isHost && vm.countdown == nil {
                    VStack {
                        Spacer()
                        Text("Tap to shoot · Long-press for 3s countdown")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(Theme.dim)
                            .padding(.bottom, 200)
                    }
                    .task {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        vm.dismissLongPressHint()
                    }
                }
            }
        }
        .task { await vm.bootCamera() }
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            vm.hostOrientation = UIDevice.current.orientation
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
            vm.teardown()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            let o = UIDevice.current.orientation
            if o.isPortrait || o.isLandscape { vm.hostOrientation = o }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                vm.camera.start()
                UIApplication.shared.isIdleTimerDisabled = true
            case .background:
                vm.camera.stopAndDrain()
                UIApplication.shared.isIdleTimerDisabled = false
            case .inactive: break
            @unknown default: break
            }
        }
        .onChange(of: vm.pair.peerLeftReason) { _, reason in
            if reason != nil { dismiss() }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("End") {
                    vm.pair.stop()
                    dismiss()
                }
                .foregroundStyle(Theme.text)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showGrid.toggle()
                    HapticManager.shared.light()
                } label: {
                    Image(systemName: showGrid ? "grid" : "square.grid.3x3")
                        .foregroundStyle(showGrid ? Theme.accent : Theme.text)
                }
                .accessibilityLabel("Toggle grid")
            }
        }
        .navigationDestination(isPresented: $showGallery) {
            GalleryView()
        }
    }

    private var topBar: some View {
        HStack {
            peerChip

            Spacer()

            flashPill
                .allowsHitTesting(vm.countdown == nil)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var peerChip: some View {
        let name = vm.pair.peerDisplayName
        let canFavorite = !name.isEmpty
        let isFav = favorites.contains(name)
        return HStack(spacing: 6) {
            Circle().fill(Theme.accent).frame(width: 6, height: 6)
            Text(name.isEmpty ? "paired" : name)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.dim)
            if canFavorite {
                Button {
                    if isFav { favorites.forget(name) }
                    else { favorites.remember(name); HapticManager.shared.light() }
                } label: {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(isFav ? Theme.accent : Theme.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFav ? "Unfavorite peer" : "Favorite peer")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var flashPill: some View {
        Button { vm.cycleFlash() } label: {
            HStack(spacing: 4) {
                Image(systemName: vm.flash.icon)
                Text(vm.flash.label.lowercased())
                    .font(.system(.caption2, design: .rounded).weight(.medium))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(vm.flash == .off ? Theme.dim : Theme.accent)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke))
        }
        .disabled(!vm.isHost)
        .opacity(vm.isHost ? 1.0 : 0.5)
    }

    private var bottomBar: some View {
        // Shutter is centered by its own maxWidth: .infinity frame so no sibling
        // (tray thumbnail, post-shot overlays) can rebalance the row and shift it.
        ZStack {
            shutter
                .frame(maxWidth: .infinity)
            HStack {
                trayThumbnailButton
                    .frame(width: 56, height: 56)
                Spacer()
            }
            .padding(.horizontal, 28)
        }
    }

    private var trayThumbnailButton: some View {
        // Outer fixed-size box owns the HStack layout. The matched-geometry source
        // is an inert overlay anchor sized to the same fixed frame. isSource is
        // gated to .idle so SwiftUI can't pull the source anchor's geometry sideways
        // during the dock animation tail and drift the tray after it lands.
        Color.clear
            .frame(width: 56, height: 56)
            .overlay(
                Color.clear
                    .frame(width: 56, height: 56)
                    .matchedGeometryEffect(id: "shot", in: shotNS, isSource: vm.phase == .idle)
            )
            .overlay(
                Button { showGallery = true } label: {
                    ZStack {
                        if let img = vm.trayThumb {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "photo.on.rectangle.angled")
                                .foregroundStyle(Theme.dim)
                                .font(.system(size: 20))
                        }
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.text.opacity(0.7), lineWidth: 1.5))
                }
                .opacity(vm.trayThumb == nil ? 0.5 : 1.0)
            )
    }

    private var shutter: some View {
        // Locked while a shot is in flight or the dock animation is still running —
        // tapping during the .composed/.docked tail used to fire a second capture
        // that the peer couldn't service, surfacing "Peer didn't respond".
        let locked = !vm.isHost || vm.capturing || vm.countdown != nil || vm.phase != .idle
        return Button(action: {
            vm.shootInstant()
            vm.dismissLongPressHint()
        }) {
            ZStack {
                Circle().strokeBorder(locked ? Theme.dim : Theme.text, lineWidth: 3)
                Circle()
                    .fill(vm.capturing ? Theme.accent : (locked ? Theme.dim : Theme.text))
                    .padding(8)
                    .scaleEffect(vm.capturing ? 0.85 : 1.0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: vm.capturing)
            }
            .frame(width: 82, height: 82)
            .opacity(vm.isHost ? (locked ? 0.35 : 1) : 0.35)
        }
        .disabled(locked)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                guard !locked else { return }
                vm.shootCountdown()
                vm.dismissLongPressHint()
            }
        )
    }

    @ViewBuilder
    private func countdownNumber(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 180, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.accent)
            .shadow(color: .black.opacity(0.5), radius: 20)
            .transition(.scale.combined(with: .opacity))
            .id(n)
    }

    // Phase-driven overlay that drives the matched-geometry animation from
    // two split frozen halves -> stacked composite -> docked tray drawer icon.
    @ViewBuilder
    private func postShotOverlay(in size: CGSize) -> some View {
        switch vm.phase {
        case .idle:
            EmptyView()
        case .awaiting:
            twoHalvesView(size: size, sourceForShot: true)
        case .composed:
            composedView(size: size)
        case .docked:
            // composite carries the "shot" matched-id, dock target is trayThumbnailButton.
            if let img = vm.compositePreview ?? vm.composite {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .matchedGeometryEffect(id: "shot", in: shotNS, isSource: false)
            }
        }
    }

    @ViewBuilder
    private func twoHalvesView(size: CGSize, sourceForShot: Bool) -> some View {
        // Each half fills its screen-half rect; matched ids let them animate into
        // their composite positions in the .composed phase.
        let layout = vm.axis == .vertical
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            halfImage(vm.localFrozenPreview ?? vm.localFrozen, id: "half-local")
            halfImage(vm.remoteFrozenPreview ?? vm.remoteFrozen, id: "half-remote")
        }
        .frame(width: size.width, height: size.height)
        // The outer "shot" id starts at full-screen here so the docked phase
        // has a coherent source frame to interpolate from.
        .matchedGeometryEffect(id: "shot", in: shotNS, isSource: false)
    }

    @ViewBuilder
    private func composedView(size: CGSize) -> some View {
        let bigSize: CGFloat = min(size.width * 0.72, 360)
        let layout = vm.axis == .vertical
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            halfImage(vm.localFrozenPreview ?? vm.localFrozen, id: "half-local")
            halfImage(vm.remoteFrozenPreview ?? vm.remoteFrozen, id: "half-remote")
        }
        .frame(width: bigSize, height: bigSize)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.text.opacity(0.7), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.5), radius: 20)
        .matchedGeometryEffect(id: "shot", in: shotNS, isSource: false)
        .position(x: size.width / 2, y: size.height / 2)
    }

    @ViewBuilder
    private func halfImage(_ img: UIImage?, id: String) -> some View {
        Group {
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color.black.opacity(0.6)
            }
        }
        .clipped()
        .matchedGeometryEffect(id: id, in: shotNS)
    }
}
