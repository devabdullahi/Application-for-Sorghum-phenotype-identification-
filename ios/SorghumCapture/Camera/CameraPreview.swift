import AVFoundation
import Shared
import SwiftUI

/// Shows the live camera feed full-screen and tells the camera session where the target frame
/// falls inside the video frames.
///
/// All of this runs on the main thread, like every UIKit view. The region it reports is handed
/// to `CameraSession.updateAnalysisRegion(_:)`, which guards it with a lock for the analysis queue.
struct CameraPreview: UIViewRepresentable {
    /// The running session to show; owned by `CaptureModel`, never started or stopped here.
    let camera: CameraSession
    /// The shared frame geometry; its on-screen rect is the one `CaptureScreen` draws.
    let targetFrame: TargetFrame

    /// Creates the preview once. SwiftUI must keep this view alive while a photo is checked:
    /// attaching the session to a new preview layer blocks the main thread (see `CaptureScreen`).
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = camera.captureSession
        view.previewLayer.videoGravity = .resizeAspectFill
        view.targetFrame = targetFrame
        view.onAnalysisRegionChanged = { [camera] region in camera.updateAnalysisRegion(region) }
        view.addGestureRecognizer(UIPinchGestureRecognizer(
            target: context.coordinator,
            action: #selector(PinchToZoom.pinchChanged(_:))
        ))
        return view
    }

    /// The pinch handler lives as long as the view, since gesture recognizers hold targets weakly.
    func makeCoordinator() -> PinchToZoom {
        PinchToZoom(camera: camera)
    }

    /// Keeps the view's target frame current. It is fixed by the shared settings today, so in
    /// practice the region is re-reported only on layout and when the session starts.
    func updateUIView(_ view: PreviewView, context: Context) {
        view.targetFrame = targetFrame
    }
}

/// Pinch to zoom, like the system Camera app: the zoom scales with the pinch, starting from
/// whatever zoom the camera had when the pinch began.
final class PinchToZoom: NSObject {
    private let camera: CameraSession
    private var zoomFactorAtPinchStart: CGFloat = 1

    /// - Parameter camera: the session whose zoom the pinch changes.
    init(camera: CameraSession) {
        self.camera = camera
    }

    /// Called on the main thread by the gesture recognizer. `setZoomFactor` hops to the
    /// session queue itself, so the gesture never waits on the camera.
    @objc func pinchChanged(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            zoomFactorAtPinchStart = camera.zoomFactor
        case .changed:
            camera.setZoomFactor(zoomFactorAtPinchStart * pinch.scale)
        default:
            break
        }
    }
}

/// A UIView backed by `AVCaptureVideoPreviewLayer`, so the layer resizes with the view and can
/// convert screen rects into the video buffer's coordinates.
final class PreviewView: UIView {
    /// Set by `CameraPreview` right after creation; nil only before that.
    var targetFrame: TargetFrame?
    /// Receives the target frame in buffer fractions (origin top-left of the sensor-oriented
    /// buffer) on the main thread, after each layout and after the session starts.
    var onAnalysisRegionChanged: ((CGRect) -> Void)?

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    /// The view's own layer, typed.
    var previewLayer: AVCaptureVideoPreviewLayer {
        // Safe: layerClass guarantees the layer type.
        layer as! AVCaptureVideoPreviewLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // The layer can only convert coordinates once it knows the camera's format, which may be
        // after the first layout, so convert again when the session starts.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionDidStartRunning),
            name: AVCaptureSession.didStartRunningNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("PreviewView is only created in code")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportAnalysisRegion()
    }

    /// The notification is posted on the camera's session queue, not main; layer and layout
    /// work must happen on main.
    @objc private func sessionDidStartRunning() {
        DispatchQueue.main.async { self.reportAnalysisRegion() }
    }

    /// Converts the on-screen target frame into the video frames' coordinates. The preview layer
    /// does this conversion itself, accounting for aspect-fill cropping and the sensor's
    /// landscape orientation, so live analysis looks at exactly what the user sees in the frame.
    private func reportAnalysisRegion() {
        guard let targetFrame, bounds.width > 0, bounds.height > 0 else { return }
        let frameOnScreen = targetFrame.rect(in: bounds.size)
        let region = previewLayer.metadataOutputRectConverted(fromLayerRect: frameOnScreen)
        guard !region.isEmpty, !region.isNull else { return }
        onAnalysisRegionChanged?(region)
    }
}
