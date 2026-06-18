import Foundation
import Combine
@preconcurrency import AVFoundation
import Photos
import UIKit

enum CaptureFormat {
    case jpeg
}

enum CameraError: Error {
    case notAuthorized
    case deviceUnavailable
    case captureFailed(String)
    case notImplemented
}

@MainActor
final class CameraController: NSObject, ObservableObject {
    nonisolated let session = AVCaptureSession()
    nonisolated private let photoOutput = AVCapturePhotoOutput()
    nonisolated private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated private let sessionQueue = DispatchQueue(label: "shotpair.camera.session")
    nonisolated private let videoQueue = DispatchQueue(label: "shotpair.camera.video")
    nonisolated let frameStore = LatestFrameStore()
    nonisolated let ciContext = CIContext()

    @Published var isReady = false
    @Published var lastError: String?
    @Published var availableLenses: [LensOption] = []
    @Published var currentLens: Lens = .wide
    @Published var interrupted: Bool = false

    struct LensOption: Identifiable, Equatable {
        let lens: Lens
        let label: String
        var id: String { lens.rawValue }
    }

    enum Lens: String, CaseIterable, Identifiable {
        case ultraWide, wide, telephoto, front
        var id: String { rawValue }
        var deviceType: AVCaptureDevice.DeviceType {
            switch self {
            case .ultraWide: return .builtInUltraWideCamera
            case .wide:      return .builtInWideAngleCamera
            case .telephoto: return .builtInTelephotoCamera
            case .front:     return .builtInWideAngleCamera
            }
        }
        var position: AVCaptureDevice.Position {
            self == .front ? .front : .back
        }
    }

    private var currentInput: AVCaptureDeviceInput?
    private var usingSyntheticCamera = false
    private var torn = false

    // Keyed by AVCapturePhotoSettings.uniqueID
    private var pending: [Int64: CheckedContinuation<Data, Error>] = [:]

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configure() async {
        // ponytail: idempotent — pre-warm during pairing may call this before CaptureView.
        if isReady { return }
        // Simulator has no real capture hardware — short-circuit to synthetic to
        // avoid the FigCaptureSourceRemote err=-12710 / -17281 noise that arises
        // when AVF tries to set up a remote camera that isn't there.
        #if targetEnvironment(simulator)
        usingSyntheticCamera = true
        isReady = true
        return
        #else
        let granted = await Self.requestAuthorization()
        guard granted else {
            lastError = "camera not authorized"
            usingSyntheticCamera = true
            isReady = true
            return
        }
        let configured = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            sessionQueue.async {
                let ok = self.configureSession()
                cont.resume(returning: ok)
            }
        }
        if !configured { usingSyntheticCamera = true }
        installSessionObservers()
        isReady = true
        #endif
    }

    private func installSessionObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleInterrupted(_:)),
                       name: AVCaptureSession.wasInterruptedNotification, object: session)
        nc.addObserver(self, selector: #selector(handleInterruptionEnded(_:)),
                       name: AVCaptureSession.interruptionEndedNotification, object: session)
        nc.addObserver(self, selector: #selector(handleRuntimeError(_:)),
                       name: AVCaptureSession.runtimeErrorNotification, object: session)
    }

    @objc nonisolated private func handleInterrupted(_ note: Notification) {
        Task { @MainActor in
            self.interrupted = true
            self.stopAndDrain()
        }
    }

    @objc nonisolated private func handleInterruptionEnded(_ note: Notification) {
        Task { @MainActor in
            self.interrupted = false
            self.start()
        }
    }

    @objc nonisolated private func handleRuntimeError(_ note: Notification) {
        let err = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
        Task { @MainActor in
            self.lastError = err?.localizedDescription ?? "camera runtime error"
            // mediaServicesWereReset requires a full reconfigure.
            if err?.code == .mediaServicesWereReset {
                self.sessionQueue.async {
                    _ = self.configureSession()
                    if !self.session.isRunning { self.session.startRunning() }
                }
            } else {
                self.start()
            }
        }
    }

    func start() {
        guard !usingSyntheticCamera else { return }
        torn = false
        sessionQueue.async {
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        guard !usingSyntheticCamera else { return }
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // Fail outstanding captures before stopping so AVFoundation isn't left
    // calling back into a delegate whose session is gone (FigCaptureSourceRemote -17281).
    func stopAndDrain() {
        // Order: mark torn first so any in-flight AVF callback bails before touching
        // `pending`. Then drain continuations. Then stop the session. This avoids the
        // FigCaptureSourceRemote err=-17281 chain that fires when callbacks land
        // after the XPC session has been torn down.
        torn = true
        let outstanding = pending
        pending.removeAll()
        for (_, cont) in outstanding {
            cont.resume(throwing: CameraError.captureFailed("session stopped"))
        }
        stop()
    }

    func resetTorn() { torn = false }

    nonisolated private static func requestAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    nonisolated private func configureSession() -> Bool {
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input),
            session.canAddOutput(photoOutput)
        else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        Task { @MainActor in self.currentInput = input }
        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = .balanced
        if session.canAddOutput(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            session.addOutput(videoOutput)
        }
        session.commitConfiguration()
        Task { @MainActor in self.discoverLenses() }
        return true
    }

    private func discoverLenses() {
        let backTypes: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera
        ]
        let backSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: backTypes, mediaType: .video, position: .back
        )
        let devicesByType = Dictionary(uniqueKeysWithValues: backSession.devices.map { ($0.deviceType, $0) })
        let wideFOV = devicesByType[.builtInWideAngleCamera]?.activeFormat.videoFieldOfView

        var options: [LensOption] = []
        if devicesByType[.builtInUltraWideCamera] != nil {
            options.append(LensOption(lens: .ultraWide, label: ".5"))
        }
        if devicesByType[.builtInWideAngleCamera] != nil {
            options.append(LensOption(lens: .wide, label: "1"))
        }
        if let tele = devicesByType[.builtInTelephotoCamera] {
            let mult = Self.zoomMultiplier(wide: wideFOV, tele: tele.activeFormat.videoFieldOfView)
            options.append(LensOption(lens: .telephoto, label: mult))
        }
        let frontSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .front
        )
        if !frontSession.devices.isEmpty {
            options.append(LensOption(lens: .front, label: "front"))
        }
        availableLenses = options
    }

    // FOV ratio gives the optical multiplier vs the wide lens. tan(fov/2) is proportional
    // to sensor width; the ratio of tangents is the magnification.
    private static func zoomMultiplier(wide: Float?, tele: Float) -> String {
        guard let wide, wide > 0, tele > 0 else { return "2" }
        let wRad = Double(wide) * .pi / 180.0
        let tRad = Double(tele) * .pi / 180.0
        let mult = tan(wRad / 2) / tan(tRad / 2)
        let rounded = Int(mult.rounded())
        return rounded >= 2 ? "\(rounded)" : "2"
    }

    func switchLens(_ lens: Lens) {
        guard !usingSyntheticCamera, lens != currentLens else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: lens.position),
                  let input = try? AVCaptureDeviceInput(device: device)
            else { return }
            self.session.beginConfiguration()
            if let cur = self.currentInputNonisolated() { self.session.removeInput(cur) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                Task { @MainActor in
                    self.currentInput = input
                    self.currentLens = lens
                }
            }
            self.session.commitConfiguration()
        }
    }

    nonisolated private func currentInputNonisolated() -> AVCaptureDeviceInput? {
        session.inputs.first as? AVCaptureDeviceInput
    }

    func capturePhoto(format: CaptureFormat = .jpeg, flash: FlashMode = .off) async throws -> Data {
        if usingSyntheticCamera { return syntheticJPEG() }
        // Race guard: start() dispatches startRunning() async; first shot can land before it flips.
        if !session.isRunning {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return try await captureJPEG(flash: flash)
    }

    private func captureJPEG(flash: FlashMode) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            guard session.isRunning else {
                cont.resume(throwing: CameraError.captureFailed("session not running"))
                return
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.flashMode = flash.av
            pending[settings.uniqueID] = cont
            sessionQueue.async { [photoOutput] in
                photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    // Solid-color JPEG for testing without real camera hardware.
    private func syntheticJPEG() -> Data {
        let size = CGSize(width: 1080, height: 1440)
        let color = UIColor(hue: .random(in: 0...1), saturation: 0.4, brightness: 0.85, alpha: 1)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ("Simulated\ncamera" as NSString).draw(
                in: CGRect(x: size.width * 0.25, y: size.height * 0.45, width: size.width * 0.5, height: size.height * 0.1),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.6)
                ]
            )
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }

}

// Threadsafe slot that the video-output queue writes into and any thread can read.
// ponytail: NSLock; upgrade to OSAllocatedUnfairLock if contention shows up.
nonisolated final class LatestFrameStore: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CMSampleBuffer?
    init() {}
    func store(_ b: CMSampleBuffer) { lock.lock(); buffer = b; lock.unlock() }
    func latest() -> CMSampleBuffer? { lock.lock(); defer { lock.unlock() }; return buffer }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        frameStore.store(sampleBuffer)
    }
}

extension CameraController {
    func latestFrame() -> UIImage? {
        guard let buf = frameStore.latest(),
              let pixel = CMSampleBufferGetImageBuffer(buf) else { return nil }
        let ci = CIImage(cvPixelBuffer: pixel)
        guard let cg = ciContext.createCGImage(ci, from: ci.extent) else { return nil }
        // Camera buffers are landscape-right by default; portrait UI needs a rotation.
        let orientation: UIImage.Orientation = .right
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = photo.fileDataRepresentation()
        let errStr = error?.localizedDescription
        Task { @MainActor in
            // Bail early if we've already torn down — late AVF callbacks otherwise
            // try to resume continuations that no longer exist and surface noise.
            guard !self.torn else { return }
            guard let cont = self.pending.removeValue(forKey: id) else { return }
            if let errStr {
                cont.resume(throwing: CameraError.captureFailed(errStr))
            } else if let data {
                cont.resume(returning: data)
            } else {
                cont.resume(throwing: CameraError.captureFailed("no data"))
            }
        }
    }
}
