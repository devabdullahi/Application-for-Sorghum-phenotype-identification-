import CoreImage
import Observation
import Shared
import UIKit

/// What the capture screen shows.
enum CaptureScreenState {
    case permissionDenied
    case cameraUnavailable
    case levelSensorUnavailable
    /// Live guidance. `guidance` is nil until the first tilt and frame readings arrive;
    /// `coverage` is the latest live measurement, shown as a readout.
    case guiding(guidance: GuidanceState?, coverage: SampleCoverage?)
    case checkingPhoto
    /// A photo was checked: accepted (with the species check) or rejected (with the reason).
    case result(CaptureRecord)
    case captureFailed
}

/// One checked photo, kept for this session's history. Held in memory only and gone when the
/// app closes: photos never leave the device and are not stored on it.
struct CaptureRecord: Identifiable {
    let id = UUID()
    /// Wall-clock time for display only; the shared core never sees it.
    let takenAt: Date
    /// The checked photo as the user framed it, or nil if it could not be turned into an image.
    let photo: UIImage?
    let verdict: CaptureVerdict
    /// The experimental basic race. The shared core reads it only for a photo it calls
    /// sorghum; nil otherwise, and for every rejected photo.
    var basicRace: BasicRaceReading?
}

/// iOS adapter for the shared `CaptureFlow`: forwards camera and motion events to it, takes the
/// photo when it says READY, and maps its state to screen state. The capture rules (guidance
/// order, steady hold, quality thresholds) all live in `shared/session`.
@MainActor
@Observable
final class CaptureModel {
    private(set) var state: CaptureScreenState = .guiding(guidance: nil, coverage: nil)
    /// Every photo checked since the app started, newest first.
    private(set) var history: [CaptureRecord] = []

    let camera: CameraSession
    let targetFrame: TargetFrame
    /// The shared capture rules. Its settings are the single source of every threshold.
    /// Without a bundled species model the flow reports the species check as unavailable and
    /// the screen says so.
    private let flow: CaptureFlow
    private let tiltSensor = TiltSensor()
    private var latestCoverage: SampleCoverage?
    /// The record for the result on screen. Kept here because the shared flow never holds
    /// platform images.
    private var currentRecord: CaptureRecord?
    private var isPermissionDenied = false

    init() {
        let flow = BundledSpeciesModel.loadGate().map { CaptureFlow(speciesGate: $0) } ?? CaptureFlow()
        self.flow = flow
        targetFrame = flow.settings.targetFrame
        // measureLiveFrame is pure and documented as safe on any thread.
        camera = CameraSession(measureLiveFrame: { [flow] frame in flow.measureLiveFrame(image: frame) })
        camera.onCoverageMeasured = { [weak self] coverage in
            self?.onCoverageMeasured(coverage)
        }
    }

    func startCamera() async {
        guard tiltSensor.isAvailable else {
            flow.onLevelSensorUnavailable()
            publishState()
            return
        }
        do {
            try await camera.start()
        } catch CameraStartError.permissionDenied {
            isPermissionDenied = true
            publishState()
            return
        } catch {
            flow.onCameraUnavailable()
            publishState()
            return
        }
        tiltSensor.start { [weak self] tilt, timestampMillis in
            self?.onTiltChanged(tilt, timestampMillis: timestampMillis)
        }
    }

    func stopCamera() {
        tiltSensor.stop()
        camera.stop()
    }

    /// Returns to live guidance, starting the steady hold from scratch.
    func retake() {
        currentRecord = nil
        latestCoverage = nil
        flow.retake()
        publishState()
    }

    private func onTiltChanged(_ tilt: DeviceTilt, timestampMillis: Int64) {
        flow.onTiltChanged(tilt: tilt, timestampMillis: timestampMillis)
        publishState()
        captureIfReady()
    }

    private func onCoverageMeasured(_ coverage: SampleCoverage) {
        latestCoverage = coverage
        flow.onSampleCoverageMeasured(coverage: coverage, timestampMillis: monotonicMillis())
        publishState()
        captureIfReady()
    }

    /// Takes a photo now, without waiting for guidance to say READY (the shutter button).
    /// The photo still goes through the same quality and species checks.
    func captureNow() {
        startCaptureAndCheck()
    }

    /// Analyses a photo picked from the photo library with the same shared checks as a camera
    /// photo. The whole photo is used, since it has no target frame. Works without a camera or
    /// level sensor (the shared flow decides); ignored while a photo is already being checked.
    func analyzeLibraryPhoto(_ photo: UIImage) {
        guard flow.startLibraryCheck() else { return }
        publishState()

        let flow = self.flow
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> PhotoCheckOutcome in
                let maxLongSide = Int(PhotoQualityKt.QUALITY_CHECK_LONG_SIDE_PIXELS)
                guard let analysisCopy = pixelImage(ofLibraryPhoto: photo, maxLongSide: maxLongSide) else {
                    return .unreadable
                }
                if let rejection = flow.checkPhoto(image: analysisCopy, source: .photoLibrary) {
                    return .rejected(rejection, photo)
                }
                return .accepted(photo, flow.identifyPhoto(image: analysisCopy))
            }.value
            record(outcome)
        }
    }

    private func captureIfReady() {
        guard let guiding = flow.state as? CaptureStateGuiding, guiding.guidance == .ready else { return }
        startCaptureAndCheck()
    }

    /// The flow ignores this unless live guidance is showing, so a second tap or a READY that
    /// arrives during a check never starts a second capture.
    private func startCaptureAndCheck() {
        guard flow.startCapture() else { return }
        publishState()
        Task { await captureAndCheckPhoto() }
    }

    private func captureAndCheckPhoto() async {
        let photo: CVPixelBuffer
        do {
            photo = try await camera.takePhoto()
        } catch {
            flow.onCaptureFailed()
            publishState()
            return
        }
        guard let region = camera.currentAnalysisRegion else {
            flow.onCaptureFailed()
            publishState()
            return
        }

        // Scaling and checking a full-resolution photo takes a moment; keep it off the main thread.
        let flow = self.flow
        let outcome = await Task.detached(priority: .userInitiated) { () -> PhotoCheckOutcome in
            let maxLongSide = Int(PhotoQualityKt.QUALITY_CHECK_LONG_SIDE_PIXELS)
            guard let analysisCopy = uprightPixelImage(of: photo, in: region, maxLongSide: maxLongSide) else {
                return .unreadable
            }
            if let rejection = flow.checkPhoto(image: analysisCopy, source: .cameraTargetFrame) {
                // Shown with the rejection so the user can see what went wrong.
                return .rejected(rejection, uprightImage(of: photo, in: region))
            }
            let identification = flow.identifyPhoto(image: analysisCopy)
            guard let displayImage = uprightImage(of: photo, in: region) else { return .unreadable }
            return .accepted(displayImage, identification)
        }.value

        record(outcome)
    }

    /// Hands the background check's outcome to the shared flow and shows the new state.
    private func record(_ outcome: PhotoCheckOutcome) {
        switch outcome {
        case .unreadable:
            flow.onCaptureFailed()
        case let .rejected(reason, displayImage):
            remember(CaptureRecord(takenAt: Date(), photo: displayImage, verdict: .rejected(reason)))
            // The species is ignored for a rejected photo; Swift cannot use the Kotlin default.
            flow.onPhotoChecked(rejection: reason, species: SpeciesCheckUnavailable(reason: .noModel))
        case let .accepted(displayImage, identification):
            remember(CaptureRecord(
                takenAt: Date(),
                photo: displayImage,
                verdict: .accepted(identification.species),
                basicRace: identification.basicRace
            ))
            flow.onPhotoChecked(rejection: nil, species: identification.species)
        }
        publishState()
    }

    /// Shows this record as the current result and adds it to the session history.
    private func remember(_ record: CaptureRecord) {
        currentRecord = record
        history.insert(record, at: 0)
    }

    private func publishState() {
        if isPermissionDenied {
            state = .permissionDenied
            return
        }
        switch flow.state {
        case let guiding as CaptureStateGuiding:
            state = .guiding(guidance: guiding.guidance, coverage: latestCoverage)
        case is CaptureStateCheckingPhoto:
            state = .checkingPhoto
        // currentRecord is always set before the flow is told the photo's verdict, and it holds
        // that same verdict, so the screen shows the flow's decision.
        case is CaptureStatePhotoAccepted, is CaptureStatePhotoRejected:
            state = currentRecord.map { .result($0) } ?? .captureFailed
        case is CaptureStateCameraUnavailable:
            state = .cameraUnavailable
        case is CaptureStateLevelSensorUnavailable:
            state = .levelSensorUnavailable
        default:
            state = .captureFailed
        }
    }
}

/// Result of the background photo check. The verdict is the shared check's; `unreadable` means
/// the photo's pixels could not be read at all, which is a capture failure, not a verdict.
private enum PhotoCheckOutcome: @unchecked Sendable {
    case unreadable
    case rejected(RejectionReason, UIImage?)
    case accepted(UIImage, PhotoIdentification)
}

/// The photo cropped to the target frame and turned upright, for showing to the user.
/// Display only: the quality check uses the `PixelImage` from `uprightPixelImage`.
private func uprightImage(of pixelBuffer: CVPixelBuffer, in region: CGRect) -> UIImage? {
    let photo = CIImage(cvPixelBuffer: pixelBuffer)
    let extent = photo.extent
    // Core Image's origin is bottom-left; the region's is top-left.
    let crop = CGRect(
        x: region.minX * extent.width,
        y: (1 - region.maxY) * extent.height,
        width: region.width * extent.width,
        height: region.height * extent.height
    )
    let upright = photo.cropped(to: crop).oriented(.right)
    guard let cgImage = CIContext().createCGImage(upright, from: upright.extent) else { return nil }
    return UIImage(cgImage: cgImage)
}
