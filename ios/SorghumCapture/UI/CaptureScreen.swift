import PhotosUI
import Shared
import SwiftUI

/// Screens reachable from the camera's top bar.
private enum Destination: Hashable {
    case history
    case settings
}

/// The app's root: live camera with guidance, the result of each check, and navigation to the
/// history and settings. Renders `CaptureModel.state` and forwards taps; every capture decision
/// is the shared core's.
///
/// Owns the one `CaptureModel` for the app's lifetime (`@State`), so the camera session, shared
/// flow and history survive navigation to History and Settings and back.
struct CaptureScreen: View {
    /// The adapter to the shared capture flow; the only source of what this screen shows.
    @State private var model = CaptureModel()
    /// Navigation stack for the top-bar destinations; empty while the camera is showing.
    @State private var path: [Destination] = []
    /// The photo-library pick in progress; cleared once its image is handed to the model.
    @State private var pickedPhoto: PhotosPickerItem?
    /// Opens the app's page in the system Settings app when camera access was denied.
    @Environment(\.openURL) private var openURL

    /// Camera, result or status message, with the top bar and navigation around it.
    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.background.ignoresSafeArea()
                content
            }
            .safeAreaInset(edge: .top) {
                // The result's photo runs under the status bar, so it has no top bar.
                if !isShowingResult { topBar }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .history:
                    HistoryScreen(records: model.history)
                case .settings:
                    SettingsScreen()
                }
            }
        }
        .tint(Theme.accent)
        // The root view disappears while History or Settings is open: the camera and level
        // sensor stop, so nothing is captured unseen, and start again on return.
        .task { await model.startCamera() }
        .onDisappear { model.stopCamera() }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                // The system picker runs out of process, so no photo-library permission is needed.
                // A photo that cannot be loaded or decoded is ignored; the picker can be used again.
                if let data = try? await item.loadTransferable(type: Data.self), let photo = UIImage(data: data) {
                    model.analyzeLibraryPhoto(photo)
                }
                pickedPhoto = nil
            }
        }
    }

    /// One branch per `CaptureScreenState`. The state is decided by the shared flow and mapped
    /// in `CaptureModel.publishState()`; this switch only picks the view for it.
    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .permissionDenied:
            StatusMessage(
                systemImage: "camera",
                title: "Camera access needed",
                detail: "Allow camera access in Settings to photograph samples."
            ) {
                Button("Open Settings") {
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settingsURL)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        // Live capture cannot run, but a library photo needs neither camera nor sensor.
        case .cameraUnavailable:
            StatusMessage(
                systemImage: "camera.badge.ellipsis",
                title: "Camera unavailable",
                detail: "Close other camera apps and try again, or check a photo from your library."
            ) {
                libraryPickerButton
            }
        case .levelSensorUnavailable:
            StatusMessage(
                systemImage: "gyroscope",
                title: "No motion sensor",
                detail: "This device cannot run the level guide. You can still check a photo from your library."
            ) {
                libraryPickerButton
            }
        // One branch for both states, so SwiftUI keeps the same camera preview while the
        // photo is checked. A new preview would re-attach the running capture session to a
        // new layer, which blocks the main thread for seconds.
        case .guiding, .checkingPhoto:
            liveCamera
        case let .result(record):
            ResultScreen(record: record, playsScanReveal: true)
                .safeAreaInset(edge: .bottom) {
                    Button("Take another photo") { model.retake() }
                        .buttonStyle(PrimaryButtonStyle())
                        .padding(.horizontal, Theme.screenPadding)
                        .padding(.top, 12)
                }
        case .captureFailed:
            StatusMessage(
                systemImage: "exclamationmark.triangle",
                title: "Photo not taken",
                detail: "The photo could not be taken. Please try again."
            ) {
                Button("Try again") { model.retake() }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: Top bar

    /// History, the live instruction and Settings. Shown on every screen except the result.
    private var topBar: some View {
        HStack(spacing: 12) {
            Button { path.append(.history) } label: {
                FloatingIconButtonLabel(systemImage: "clock.arrow.circlepath")
            }
            .accessibilityLabel("History")

            Spacer(minLength: 0)
            if let guidance = liveGuidance {
                GuidancePill(message: guidance.message, tone: guidance.tone)
            }
            Spacer(minLength: 0)

            Button { path.append(.settings) } label: {
                FloatingIconButtonLabel(systemImage: "gearshape")
            }
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(.spring(duration: 0.35), value: liveGuidance?.message)
    }

    /// The instruction in the top bar while the camera is live, or nil on other screens.
    private var liveGuidance: (message: String, tone: Tone)? {
        switch model.state {
        case let .guiding(guidance, _): guidanceWording(guidance)
        case .checkingPhoto: ("Checking photo…", .neutral)
        default: nil
        }
    }

    // MARK: Live camera

    /// Preview, target frame, legibility gradient, coverage readout and shutter. Shown both
    /// while guiding and while a photo is checked (then without guidance or coverage).
    private var liveCamera: some View {
        let guidance: GuidanceState?
        let coverage: SampleCoverage?
        let isChecking: Bool
        if case let .guiding(currentGuidance, currentCoverage) = model.state {
            (guidance, coverage, isChecking) = (currentGuidance, currentCoverage, false)
        } else {
            (guidance, coverage, isChecking) = (nil, nil, true)
        }

        return ZStack {
            CameraPreview(camera: model.camera, targetFrame: model.targetFrame)
                .ignoresSafeArea()

            // Same full-screen area as the preview, so the drawn frame matches the analysed one.
            GeometryReader { geometry in
                TargetFrameOverlay(
                    frameRect: model.targetFrame.rect(in: geometry.size),
                    tone: frameTone(for: guidance)
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // Darkens the edges behind the controls so white icons stay legible over a bright scene.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.75),
                    .init(color: .black.opacity(0.6), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack {
                Spacer()
                if let coverage {
                    Text("Green \(wholePercent(coverage.greenFraction)) · Confidence \(wholePercent(coverage.greenConfidence))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassBackground(in: Capsule())
                }
                captureControls(isChecking: isChecking, isAligned: frameTone(for: guidance) == .positive)
            }
        }
    }

    /// Library button, shutter, and a spacer the library button's size.
    private func captureControls(isChecking: Bool, isAligned: Bool) -> some View {
        HStack {
            libraryButton(isEnabled: !isChecking)
            Spacer()
            ShutterButton(isChecking: isChecking, isAligned: isAligned) { model.captureNow() }
            Spacer()
            // Balances the library button so the shutter stays centred.
            Color.clear.frame(width: Theme.iconButtonSize, height: Theme.iconButtonSize)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// Picks a photo from the library to check instead of taking one.
    private func libraryButton(isEnabled: Bool) -> some View {
        PhotosPicker(selection: $pickedPhoto, matching: .images) {
            FloatingIconButtonLabel(systemImage: "photo.on.rectangle")
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel("Choose photo from library")
    }

    /// The full-width library picker offered when live capture cannot run.
    private var libraryPickerButton: some View {
        PhotosPicker(selection: $pickedPhoto, matching: .images) {
            Label("Choose from library", systemImage: "photo.on.rectangle")
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    /// Green once the user is aligned, orange when the sample is cut off, white otherwise.
    /// Only a colour for a state the shared guidance already decided; no reading is compared here.
    private func frameTone(for guidance: GuidanceState?) -> Tone {
        switch guidance {
        case .holdSteady, .ready: .positive
        case .sampleCutOff: .caution
        default: .neutral
        }
    }

    /// Whether the result screen is up, which hides the top bar.
    private var isShowingResult: Bool {
        if case .result = model.state { true } else { false }
    }
}

/// The single live instruction, with a dot in its tone so the state reads before the words do.
private struct GuidancePill: View {
    /// The wording of the shared guidance state (`guidanceWording(_:)`).
    let message: String
    let tone: Tone

    /// Fades between messages rather than sliding, since the instruction can change several
    /// times a second as the phone moves. Marked as updating frequently for VoiceOver.
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Theme.color(for: tone))
                .frame(width: 8, height: 8)
            Text(message)
                .font(.subheadline.weight(Theme.emphasis))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .contentTransition(.opacity)
                .id(message)
                .transition(.opacity)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: Theme.iconButtonSize)
        .glassBackground(in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Dims everything outside the target frame and marks its corners, so the area that is
/// analysed is unmistakable. The corners take the guidance tone.
private struct TargetFrameOverlay: View {
    /// The target frame in this view's points, from `TargetFrame.rect(in:)`.
    let frameRect: CGRect
    let tone: Tone

    /// Points. Shared by the dimmed cut-out and the corner marks so their curves line up.
    private static let cornerRadius: CGFloat = 16

    /// Dimmed surround with the frame cut out, and the four corners on top.
    var body: some View {
        ZStack {
            // Even-odd fill leaves a hole where the frame is.
            Path { path in
                path.addRect(.infinite)
                path.addRoundedRect(in: frameRect, cornerSize: CGSize(width: Self.cornerRadius, height: Self.cornerRadius))
            }
            .fill(.black.opacity(0.35), style: FillStyle(eoFill: true))

            FrameCorners(cornerRadius: Self.cornerRadius)
                .stroke(Theme.color(for: tone), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: frameRect.width, height: frameRect.height)
                .position(x: frameRect.midX, y: frameRect.midY)
                .shadow(color: .black.opacity(0.3), radius: 4)
        }
        .animation(.easeInOut(duration: 0.25), value: tone)
    }
}

/// The four rounded corners of a rectangle, without the edges between them.
private struct FrameCorners: Shape {
    /// Must match the cut-out's corner radius in `TargetFrameOverlay`.
    let cornerRadius: CGFloat
    /// How far each corner's arms reach along the edges.
    private let armLength: CGFloat = 32

    /// Four separate sub-paths, one per corner: an arm, a curve, then the other arm.
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = cornerRadius
        let arm = armLength
        // Top left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + r + arm, y: rect.minY))
        // Top right
        path.move(to: CGPoint(x: rect.maxX - r - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r + arm))
        // Bottom right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - r - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - r - arm, y: rect.maxY))
        // Bottom left
        path.move(to: CGPoint(x: rect.minX + r + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r - arm))
        return path
    }
}

/// Takes the photo by hand. Guidance still captures on its own when everything is aligned; the
/// ring turns green then, and a spinner shows while the photo is checked.
private struct ShutterButton: View {
    /// A photo is being checked: the button is disabled and shows a spinner.
    let isChecking: Bool
    /// Guidance reports the user aligned (hold steady or ready): the ring turns green.
    let isAligned: Bool
    /// Asks the model to capture now (`CaptureModel.captureNow()`).
    let action: () -> Void

    /// Ring and filled disc, like the system Camera shutter.
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(isAligned ? Theme.color(for: .positive) : .white, lineWidth: 4)
                Circle()
                    .fill(.white.opacity(isChecking ? 0.25 : 1))
                    .padding(8)
                if isChecking {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: 76, height: 76)
            .animation(.easeInOut(duration: 0.2), value: isAligned)
            .animation(.easeInOut(duration: 0.2), value: isChecking)
        }
        .buttonStyle(ShutterPressStyle())
        .disabled(isChecking)
        .accessibilityLabel(isChecking ? "Checking photo" : "Take photo")
    }
}

/// A quick, springy press so the shutter feels physical.
private struct ShutterPressStyle: ButtonStyle {
    /// Shrinks the label while pressed and springs back on release.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(duration: 0.18, bounce: 0.4), value: configuration.isPressed)
    }
}

/// A full-screen message for states where the camera cannot run, with one action.
private struct StatusMessage<Action: View>: View {
    /// SF Symbol name for the icon above the title.
    let systemImage: String
    let title: String
    /// What happened and what the user can do instead.
    let detail: String
    /// The single way forward, pinned to the bottom of the screen.
    @ViewBuilder let action: Action

    /// Icon, title and detail centred, with the action at the bottom within thumb reach.
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: Theme.regular))
                .foregroundStyle(Theme.accent)
                .frame(width: 72, height: 72)
                .surfaceBackground(cornerRadius: 36)
            Text(title)
                .font(Theme.display(.title))
                .foregroundStyle(Theme.primaryText)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Spacer()
            action
        }
        .padding(.horizontal, Theme.screenPadding + 8)
        .padding(.bottom, 8)
    }
}
