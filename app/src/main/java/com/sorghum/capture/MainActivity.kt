package com.sorghum.capture

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import com.sorghum.capture.ui.HomeScreen

/**
 * Single activity: everything happens in [HomeScreen].
 *
 * Map of the Android app for a newcomer. The app is a thin native shell around the shared
 * Kotlin Multiplatform core in `shared/`. Every threshold, formula and decision (guidance,
 * quality check, species gate, reasoning) lives there, so Android and iOS give the same answer
 * for the same photo. Code in `app/` only talks to the hardware, converts data at the boundary
 * and draws state. If you find yourself comparing a measurement to a number here, the line
 * belongs in `shared/` instead (see CLAUDE.md, "Module map and dependency direction").
 *
 * Packages under `com.sorghum.capture`:
 * - `camera`: CameraX session (preview, live analysis frames, still photo), the gravity
 *   sensor that feeds the level guidance, cropping to the target frame, and the one
 *   Bitmap-to-`PixelImage` conversion. Live analysis runs on the camera's own executor and
 *   posts results to the main thread.
 * - `platform`: implementations of the shared ports. `LiteRTImageModel` runs the bundled
 *   `.tflite` behind the shared `ImageModel` interface, and `BundledSpeciesModel` finds and
 *   loads `traits-vN` from `app/src/main/assets`.
 * - `ui`: Compose screens (Home with History, Capture and Settings tabs) and
 *   `CaptureViewModel`. The ViewModel forwards camera and sensor events to the shared
 *   `com.sorghum.session.CaptureFlow` and republishes its `CaptureState` for Compose. Screens
 *   render that state and forward taps; they make no decisions of their own.
 *
 * Shared packages used directly here: `com.sorghum.session` (CaptureFlow), `capture.frame`
 * (TargetFrame, FrameMapping), `capture.guidance` (DeviceTilt, GuidanceState),
 * `capture.quality` (RejectionReason), `segmentation` (live green coverage), `species`
 * (ImageModel port, SpeciesCheck) and `imaging` (PixelImage).
 *
 * The target layout (ARCHITECTURE.md) renames this module to `androidApp` with `ui` and
 * `platform` packages; until then `camera` holds the hardware adapters.
 *
 * Running it, from the repo root:
 * - `./run.sh [AvdName]` builds the debug APK, installs it on a connected device (or boots
 *   the given emulator) and launches this activity.
 * - `./gradlew test :shared:allTests` runs the app's JVM tests and the shared tests.
 */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            // Dark throughout: the camera fills the Capture tab, and the dark platform theme
            // draws light status bar icons that would vanish on a light background.
            MaterialTheme(colorScheme = darkColorScheme()) {
                Surface { HomeScreen() }
            }
        }
    }
}
