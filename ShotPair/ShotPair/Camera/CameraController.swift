import Foundation
import Combine
@preconcurrency import AVFoundation

enum CaptureFormat {
    case jpeg
    case rawPlusJPEG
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
    nonisolated private let output = AVCapturePhotoOutput()
    nonisolated private let sessionQueue = DispatchQueue(label: "shotpair.camera.session")

    @Published var isReady = false
    @Published var lastError: String?

    // Keyed by AVCapturePhotoSettings.uniqueID; unique per settings *instance*, so a future "reuse settings" refactor would silently collide.
    private var pending: [Int64: CheckedContinuation<Data, Error>] = [:]

    func configure() async {
        let granted = await Self.requestAuthorization()
        guard granted else {
            self.lastError = "camera not authorized"
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.configureSession()
                cont.resume()
            }
        }
        self.isReady = true
    }

    func start() {
        sessionQueue.async {
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    nonisolated private static func requestAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    nonisolated private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input),
            session.canAddOutput(output)
        else {
            session.commitConfiguration()
            Task { @MainActor in self.lastError = "camera device unavailable" }
            return
        }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .balanced
        session.commitConfiguration()
    }

    func capturePhoto(format: CaptureFormat) async throws -> Data {
        switch format {
        case .rawPlusJPEG:
            throw CameraError.notImplemented
        case .jpeg:
            return try await withCheckedThrowingContinuation { cont in
                guard session.isRunning else {
                    cont.resume(throwing: CameraError.captureFailed("session not running"))
                    return
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.flashMode = .off
                pending[settings.uniqueID] = cont
                sessionQueue.async { [output] in
                    output.capturePhoto(with: settings, delegate: self)
                }
            }
        }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = photo.fileDataRepresentation()
        let errStr = error?.localizedDescription
        Task { @MainActor in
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
