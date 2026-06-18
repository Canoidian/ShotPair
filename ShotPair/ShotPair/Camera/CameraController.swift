import Foundation
import Combine
@preconcurrency import AVFoundation
import UIKit
import CoreImage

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
    nonisolated private let photoOutput = AVCapturePhotoOutput()
    nonisolated private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated private let sessionQueue = DispatchQueue(label: "shotpair.camera.session")

    // Accessed only from sessionQueue — safe without actor isolation.
    nonisolated(unsafe) private var ciContext = CIContext(options: [.useSoftwareRenderer: false])
    nonisolated(unsafe) private var lastPreviewTime: CFTimeInterval = 0

    @Published var isReady = false
    @Published var lastError: String?

    var onPreviewFrame: ((Data) -> Void)?
    private var usingSyntheticCamera = false

    // Keyed by AVCapturePhotoSettings.uniqueID
    private var pending: [Int64: CheckedContinuation<Data, Error>] = [:]

    func configure() async {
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
        isReady = true
    }

    func start() {
        guard !usingSyntheticCamera else { return }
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

    nonisolated private static func requestAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    // Returns true if the session was configured successfully.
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
        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = .balanced

        // Live preview frames streamed to the paired peer.
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
        }

        session.commitConfiguration()
        return true
    }

    func capturePhoto(format: CaptureFormat) async throws -> Data {
        switch format {
        case .rawPlusJPEG:
            throw CameraError.notImplemented
        case .jpeg:
            if usingSyntheticCamera { return syntheticJPEG() }
            return try await withCheckedThrowingContinuation { cont in
                guard session.isRunning else {
                    cont.resume(throwing: CameraError.captureFailed("session not running"))
                    return
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.flashMode = .off
                pending[settings.uniqueID] = cont
                sessionQueue.async { [photoOutput] in
                    photoOutput.capturePhoto(with: settings, delegate: self)
                }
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

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    // Fires on sessionQueue. Throttled to ~8 fps and downscaled for low-bandwidth preview.
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastPreviewTime >= 0.125 else { return }
        lastPreviewTime = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let scale = 240.0 / ciImage.extent.width
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return }
        guard let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.35) else { return }

        Task { @MainActor in
            self.onPreviewFrame?(jpeg)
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
