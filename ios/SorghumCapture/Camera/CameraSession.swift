import AVFoundation
import Shared
import os

/// Why `CameraSession.start()` failed. `CaptureModel` maps each case to its own screen.
enum CameraStartError: Error {
    /// The user refused camera access; only the Settings app can change that.
    case permissionDenied
    /// No back camera, or it could not be configured (for example another app holds it).
    case cameraUnavailable
}

/// Why `CameraSession.takePhoto()` failed.
enum PhotoCaptureError: Error {
    /// The photo output reported an error or returned no pixels.
    case captureFailed(underlying: Error?)
}

/// Runs the back camera, measures how much green sample is inside the target frame of each
/// live video frame, and takes still photos.
///
/// Frames are analysed on `analysisQueue`; results are delivered to `onCoverageMeasured` on the
/// main thread so all UI state is only touched from one thread.
///
/// The measurement itself is the shared core's (`measureLiveFrame`); this class only turns
/// camera buffers into `PixelImage`s.
///
/// `@unchecked Sendable`: the session is configured and started only on `sessionQueue`, the
/// analysis region is guarded by a lock, and `onCoverageMeasured` is set once before `start()`.
///
/// Queues: `sessionQueue` (serial) owns configuration, start/stop, zoom and photo requests,
/// because those AVFoundation calls block. `analysisQueue` (serial) receives video frames; late
/// frames are dropped there rather than buffered. Nothing here touches UI state.
final class CameraSession: NSObject, @unchecked Sendable {
    /// Exposed only so `CameraPreview` can attach its preview layer; configure it only through
    /// this class, on `sessionQueue`.
    let captureSession = AVCaptureSession()

    /// Called on the main thread with the coverage of each analysed frame.
    var onCoverageMeasured: ((SampleCoverage) -> Void)?

    /// Pure shared function, safe to call on `analysisQueue`.
    private let measureLiveFrame: @Sendable (PixelImage) -> SampleCoverage
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    /// Keeps each in-flight photo's delegate alive; AVFoundation holds it only weakly.
    private var photoDelegates: [Int64: PhotoCaptureDelegate] = [:]
    private let sessionQueue = DispatchQueue(label: "com.sorghum.capture.session")
    private let analysisQueue = DispatchQueue(label: "com.sorghum.capture.analysis")
    /// Set on `sessionQueue` during configuration, before `start()` returns.
    private var videoDevice: AVCaptureDevice?

    /// The target frame in the video frames' own coordinates, as fractions of their size
    /// (AVFoundation's "metadata output" coordinates). Written by the preview on the main thread
    /// whenever its layout changes, read on `analysisQueue`. Nil until the preview has laid out.
    private let analysisRegion = OSAllocatedUnfairLock<CGRect?>(initialState: nil)

    init(measureLiveFrame: @escaping @Sendable (PixelImage) -> SampleCoverage) {
        self.measureLiveFrame = measureLiveFrame
        super.init()
    }

    /// Called by the preview on the main thread whenever its layout changes; safe from any
    /// thread because the region is behind a lock.
    func updateAnalysisRegion(_ region: CGRect) {
        analysisRegion.withLock { $0 = region }
    }

    /// The target frame in camera-buffer fractions, the same region the live check analyses.
    /// Photos are cropped to it so the final check looks at exactly what the guidance saw.
    var currentAnalysisRegion: CGRect? {
        analysisRegion.withLock { $0 }
    }

    /// Takes an uncompressed BGRA photo in sensor orientation, like the live frames, so the same
    /// converter can crop and turn it upright.
    ///
    /// The request is made on `sessionQueue`; AVFoundation calls the delegate on its own queue,
    /// where the continuation resumes. Callers must not assume they come back on main.
    func takePhoto() async throws -> CVPixelBuffer {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                guard self.photoOutput.availablePhotoPixelFormatTypes.contains(kCVPixelFormatType_32BGRA) else {
                    continuation.resume(throwing: PhotoCaptureError.captureFailed(underlying: nil))
                    return
                }
                let settings = AVCapturePhotoSettings(format: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                ])
                let delegate = PhotoCaptureDelegate { [weak self] result in
                    self?.sessionQueue.async { self?.photoDelegates[settings.uniqueID] = nil }
                    continuation.resume(with: result)
                }
                self.photoDelegates[settings.uniqueID] = delegate
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    /// Asks for camera permission if needed, then configures and starts the session.
    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw CameraStartError.permissionDenied
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    try self.configureSession()
                    // startRunning blocks until the camera is up, so it stays off the main thread.
                    self.captureSession.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// The camera's current zoom, 1 meaning no zoom.
    var zoomFactor: CGFloat {
        videoDevice?.videoZoomFactor ?? 1
    }

    /// Zooms the camera, clamped to what the camera supports and to `maxZoomFactor`.
    /// The preview and the analysed frames both show the zoomed image, so the green check
    /// keeps matching what the user sees inside the frame.
    func setZoomFactor(_ requestedFactor: CGFloat) {
        sessionQueue.async {
            guard let device = self.videoDevice else { return }
            let maxFactor = min(device.maxAvailableVideoZoomFactor, Self.maxZoomFactor)
            let factor = min(max(requestedFactor, device.minAvailableVideoZoomFactor), maxFactor)
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = factor
                device.unlockForConfiguration()
            } catch {
                // Another app holds the camera configuration; skipping one zoom step is harmless
                // because the next pinch update tries again.
            }
        }
    }

    /// Beyond this the zoom is purely digital on most iPhones and the image gets too soft for
    /// a reliable photo.
    private static let maxZoomFactor: CGFloat = 5

    /// Stops the session on `sessionQueue` (stopRunning blocks). Safe to call from main.
    func stop() {
        sessionQueue.async { self.captureSession.stopRunning() }
    }

    /// Runs on `sessionQueue`. Adds the back camera, the BGRA video output and the photo
    /// output once; later calls (after a stop and restart) return early.
    private func configureSession() throws {
        guard captureSession.inputs.isEmpty else { return }

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              captureSession.canAddInput(input),
              captureSession.canAddOutput(videoOutput),
              captureSession.canAddOutput(photoOutput)
        else {
            throw CameraStartError.cameraUnavailable
        }

        captureSession.beginConfiguration()
        captureSession.sessionPreset = .high
        captureSession.addInput(input)
        videoDevice = camera

        // BGRA lets the analyser read colour channels directly, with no YUV conversion.
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        // Drop frames when analysis falls behind, so guidance reflects the latest frame.
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: analysisQueue)
        captureSession.addOutput(videoOutput)
        captureSession.addOutput(photoOutput)
        captureSession.commitConfiguration()
    }
}

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on `analysisQueue` for each live frame. The frame is converted and measured
    /// synchronously and never kept: `uprightPixelImage` locks the buffer and unlocks it with
    /// `defer`, and the sample buffer is released when this returns. Only the small
    /// `SampleCoverage` result is posted to main.
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let region = analysisRegion.withLock({ $0 }),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let frame = uprightPixelImage(
                  of: pixelBuffer,
                  in: region,
                  maxLongSide: Int(GreenCoverageKt.LIVE_ANALYSIS_LONG_SIDE_PIXELS)
              )
        else { return }

        let coverage = measureLiveFrame(frame)
        DispatchQueue.main.async { self.onCoverageMeasured?(coverage) }
    }
}

/// Receives one photo and hands its pixel buffer (or the failure) to `completion`, once.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (Result<CVPixelBuffer, Error>) -> Void

    /// - Parameter completion: called once, on AVFoundation's delegate queue.
    init(completion: @escaping (Result<CVPixelBuffer, Error>) -> Void) {
        self.completion = completion
    }

    /// The photo's pixels are BGRA because `takePhoto` asked for that format, so they can go
    /// through the same conversion as live frames.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let pixelBuffer = photo.pixelBuffer, error == nil {
            completion(.success(pixelBuffer))
        } else {
            completion(.failure(PhotoCaptureError.captureFailed(underlying: error)))
        }
    }
}
