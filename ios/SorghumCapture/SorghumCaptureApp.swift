// Sorghum Capture for iPhone: a map for new engineers.
//
// The rule that shapes everything here: Swift is a thin adapter over the Kotlin core in
// `shared/`, which Xcode links as `Shared.framework`. Every threshold, formula and decision
// (guidance order, steady hold, quality checks, species and race reading) lives in Kotlin, so
// Android and iOS give the same answer for the same photo. Swift converts platform types into
// the shared boundary types once, renders the state the core reports, and forwards events.
// If a Swift line compares a measurement to a number, it belongs in `shared/` instead.
//
// Folders under SorghumCapture/:
//   Camera/  Platform adapters for capture.
//            CameraSession           AVFoundation session: live frames on its analysis queue,
//                                    still photos on its session queue.
//            CameraPreview           Preview layer; maps the on-screen target frame to buffer
//                                    fractions so live analysis sees what the user sees.
//            TiltSensor              Core Motion gravity, converted here (and only here) to the
//                                    shared `DeviceTilt` convention: (0, 0) flat screen up,
//                                    positive pitch = top edge raised, positive roll = right
//                                    edge raised.
//            PixelImageConversion    The one CVPixelBuffer (BGRA, sensor landscape) to
//                                    `PixelImage` (RGB, upright) conversion, for live frames
//                                    and photos alike.
//            LibraryPhotoConversion  Feeds a picked UIImage into that same conversion.
//   Model/   LiteRTImageModel        Implements the shared `ImageModel` port with LiteRT; it
//                                    only loads the file and runs the interpreter.
//            BundledSpeciesModel     Finds `traits-vN.tflite` + `traits-vN.json` in the bundle
//                                    (Resources/Models/) and hands them to shared
//                                    `loadSpeciesGate`, which validates them.
//   UI/      SwiftUI screens. `CaptureModel` is the thin adapter to the shared `CaptureFlow`:
//            it forwards camera and tilt events and maps the flow's state to
//            `CaptureScreenState`, which the screens only render. `CaptureWording` turns shared
//            results into user-facing text; `Theme` holds colours, fonts and spacing.
//   Frame/   Layout extensions on shared types (`TargetFrame.rect(in:)`), so the drawn frame and
//            the analysed region come from the same shared geometry.
//
// How Shared.framework is linked (ios/project.yml): a pre-build script runs
// `./gradlew :shared:embedAndSignAppleFrameworkForXcode`, which writes the framework to
// shared/build/xcode-frameworks/<configuration>/<sdk>; the app target adds that folder to
// FRAMEWORK_SEARCH_PATHS and links `-framework Shared`. Gradle needs a JDK. LiteRT
// (TensorFlowLiteSwift) comes from CocoaPods (ios/Podfile, ADR-0007), so always open
// SorghumCapture.xcworkspace, not the .xcodeproj.
//
// Build and test (get <device> from `xcrun simctl list devices available`):
//   cd ios && xcodegen generate && pod install
//   xcodebuild test -workspace SorghumCapture.xcworkspace -scheme SorghumCapture \
//       -destination 'platform=iOS Simulator,name=<device>'
// Re-run `xcodegen generate && pod install` after adding or removing Swift files; never
// hand-edit project.pbxproj (it is generated and git-ignored). The simulator has no camera or
// motion sensor, so live capture needs a physical iPhone; library photos work anywhere.

import SwiftUI

/// App entry point. Applies the app-wide look (dark only, rounded type) and shows the capture
/// screen, which is the root of all navigation.
@main
struct SorghumCaptureApp: App {
    /// UIKit navigation-bar appearance applies only to bars created afterwards, so it is set
    /// once here, before any screen exists.
    init() {
        Theme.configureNavigationBar()
    }

    /// One window whose root is the capture screen. The app is portrait only (project.yml),
    /// because the tilt math and frame mapping assume it.
    var body: some Scene {
        WindowGroup {
            CaptureScreen()
                // Dark-only, SF Pro Rounded everywhere: see `Theme`.
                .preferredColorScheme(.dark)
                .fontDesign(.rounded)
        }
    }
}
