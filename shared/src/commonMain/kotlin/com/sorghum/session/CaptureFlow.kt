// Package session: the application layer, and the only shared package native UI may call.
// Owns the use cases and their state. Today that is CaptureFlow, the capture state machine
// (live guidance, capture, quality check, species check, retake); it will grow into the full
// session (calibrate, read traits, reason, correct) behind SessionState (ADR-0009).
// Pipeline: orchestrates every stage. Thresholds and maths stay in the domain packages.
// Depends on: any domain package (capture, segmentation, species, calibration, traits,
// reasoning) and imaging. No domain package may depend on session.
// Callers: Android ui/CaptureViewModel.kt and iOS UI/CaptureModel.swift, thin adapters that
// forward camera and sensor events and render CaptureState.
// Read first: this file.

package com.sorghum.session

import com.sorghum.capture.frame.TargetFrame
import com.sorghum.capture.guidance.DeviceTilt
import com.sorghum.capture.guidance.GuidanceSettings
import com.sorghum.capture.guidance.GuidanceState
import com.sorghum.capture.guidance.SteadyHoldTimer
import com.sorghum.capture.guidance.evaluateGuidance
import com.sorghum.capture.quality.PhotoSource
import com.sorghum.capture.quality.QualitySettings
import com.sorghum.capture.quality.RejectionReason
import com.sorghum.capture.quality.checkPhotoQuality
import com.sorghum.imaging.PixelImage
import com.sorghum.segmentation.GreenDetectionSettings
import com.sorghum.segmentation.SampleCoverage
import com.sorghum.segmentation.measureSampleCoverage
import com.sorghum.species.PhotoIdentification
import com.sorghum.species.SpeciesCheck
import com.sorghum.species.SpeciesGate
import com.sorghum.species.SpeciesUnavailableReason

/** Everything the capture screen can show. Exactly one is active at a time. */
sealed interface CaptureState {
    /** Live guidance. [guidance] is null until the first tilt and frame readings arrive. */
    data class Guiding(val guidance: GuidanceState?) : CaptureState

    /** A photo is being taken or checked; guidance is paused and no second capture may start. */
    data object CheckingPhoto : CaptureState

    /**
     * The photo passed the quality check. [species] says whether it shows sorghum (or that no
     * species model is installed). The photo itself stays with the platform, which displays it.
     */
    data class PhotoAccepted(val species: SpeciesCheck) : CaptureState

    /** The photo failed the quality check; [reason] picks the retake message. */
    data class PhotoRejected(val reason: RejectionReason) : CaptureState

    /** The platform could not take or read the photo, so it was never checked; the user can retake. */
    data object CaptureFailed : CaptureState

    /** No usable camera (for example the iOS simulator); only library photos can be checked. */
    data object CameraUnavailable : CaptureState

    /** No tilt sensor, so level guidance cannot run; only library photos can be checked. */
    data object LevelSensorUnavailable : CaptureState
}

/**
 * All settings of the capture flow, so both apps use the same values.
 *
 * Quality checking reuses [greenDetection], so "the sample is present" means the same thing
 * live and after capture.
 */
data class CaptureSettings(
    val targetFrame: TargetFrame = TargetFrame(),
    val greenDetection: GreenDetectionSettings = GreenDetectionSettings(),
    val guidance: GuidanceSettings = GuidanceSettings(),
    val holdDurationMillis: Long = SteadyHoldTimer.DEFAULT_HOLD_DURATION_MILLIS,
) {
    /**
     * Derived rather than a constructor parameter, so a caller cannot give the quality check a
     * different green detector from live guidance.
     */
    val quality: QualitySettings = QualitySettings(greenDetection = greenDetection)
}

/**
 * The capture flow's state machine: combines tilt and sample readings into guidance, and
 * turns the post-capture check into an accepted or rejected photo.
 *
 * Threads: the event functions ([onTiltChanged], [onSampleCoverageMeasured], [startCapture],
 * [onPhotoChecked], [retake], ...) and [state] belong to the main thread, so guidance state
 * has a single owner and needs no locking. [measureLiveFrame] and [checkPhoto] are pure and
 * may run on any thread; the apps call them on their camera or worker threads.
 *
 * The platform owns the camera and the photo pixels; this class only sees [PixelImage]s and
 * the measurements made from them.
 */
class CaptureFlow(val settings: CaptureSettings, private val speciesGate: SpeciesGate?) {

    /** Default settings, no species model. Swift cannot use Kotlin default arguments, hence the overloads. */
    constructor() : this(CaptureSettings(), speciesGate = null)

    /** Default settings with the species check from a loaded model. */
    constructor(speciesGate: SpeciesGate) : this(CaptureSettings(), speciesGate)

    /** True if photos are checked for sorghum; false means the UI must say the check is missing. */
    val isSpeciesCheckAvailable: Boolean get() = speciesGate != null

    private val holdTimer = SteadyHoldTimer(settings.holdDurationMillis)
    private var latestTilt: DeviceTilt? = null
    private var latestCoverage: SampleCoverage? = null

    /** What the capture screen shows now. Read on the main thread; only the event functions change it. */
    var state: CaptureState = CaptureState.Guiding(guidance = null)
        private set

    /**
     * Why live capture cannot run ([CaptureState.CameraUnavailable] or
     * [CaptureState.LevelSensorUnavailable]), or null while it works. Library photos need
     * neither the camera nor the level sensor, so they stay available, and [retake] returns
     * here instead of to a live guidance that would never start.
     */
    private var liveCaptureUnavailable: CaptureState? = null

    /** @param timestampMillis from a monotonic clock. */
    fun onTiltChanged(tilt: DeviceTilt, timestampMillis: Long) {
        latestTilt = tilt
        refreshGuidance(timestampMillis)
    }

    /** @param timestampMillis from the same monotonic clock as [onTiltChanged]. */
    fun onSampleCoverageMeasured(coverage: SampleCoverage, timestampMillis: Long) {
        latestCoverage = coverage
        refreshGuidance(timestampMillis)
    }

    /** Measures the sample in a live frame already cropped to the target frame. Any thread. */
    fun measureLiveFrame(image: PixelImage): SampleCoverage =
        measureSampleCoverage(image, settings.greenDetection)

    /**
     * Moves to [CaptureState.CheckingPhoto] and returns true if a photo should be taken now.
     * Returns false unless live guidance is showing, which prevents a second capture while the
     * first is still being checked.
     */
    fun startCapture(): Boolean {
        if (state !is CaptureState.Guiding) return false
        state = CaptureState.CheckingPhoto
        return true
    }

    /**
     * Moves to [CaptureState.CheckingPhoto] for a photo picked from the library and returns true
     * if it should be checked now. Unlike [startCapture] this also works when the camera or the
     * level sensor is unavailable (for example on the iOS simulator), since a library photo
     * needs neither. Returns false while another photo is being checked or a result is showing.
     */
    fun startLibraryCheck(): Boolean {
        val isWaitingForPhoto = state is CaptureState.Guiding ||
            (liveCaptureUnavailable != null && state == liveCaptureUnavailable)
        if (!isWaitingForPhoto) return false
        state = CaptureState.CheckingPhoto
        return true
    }

    /**
     * Checks a captured photo, cropped to the target frame and scaled so its longer side is
     * [com.sorghum.capture.quality.QUALITY_CHECK_LONG_SIDE_PIXELS]. Returns the rejection
     * reason, or null if the photo is acceptable. [source] decides which checks apply (see
     * [PhotoSource]); library photos are not cropped. Pure; call it off the main thread.
     */
    fun checkPhoto(image: PixelImage, source: PhotoSource = PhotoSource.CAMERA_TARGET_FRAME): RejectionReason? =
        checkPhotoQuality(image, settings.quality, source)

    /**
     * Checks whether a photo that passed [checkPhoto] shows sorghum (ADR-0006). Pass the photo
     * cropped to the target frame at the quality-check size; the gate makes the model input.
     * Call off the main thread, after [checkPhoto] accepted the photo.
     *
     * Without a model the result is [SpeciesCheck.Unavailable] with
     * [SpeciesUnavailableReason.NO_MODEL]; a model that fails at run time gives
     * [SpeciesCheck.Unavailable] with its reason. Either way the photo is reported as not
     * checked, never guessed.
     */
    fun checkSpecies(image: PixelImage): SpeciesCheck = identifyPhoto(image).species

    /**
     * [checkSpecies] plus the experimental basic race, from one model run. The race is present
     * only for a photo called sorghum by a model that has a basic-race head; it never changes
     * the species verdict or the capture state.
     */
    fun identifyPhoto(image: PixelImage): PhotoIdentification =
        speciesGate?.identify(image)
            ?: PhotoIdentification(SpeciesCheck.Unavailable(SpeciesUnavailableReason.NO_MODEL), basicRace = null)

    /**
     * Records the result of [checkPhoto] and, for an accepted photo, of [checkSpecies].
     * [species] is ignored for a rejected photo.
     */
    fun onPhotoChecked(
        rejection: RejectionReason?,
        species: SpeciesCheck = SpeciesCheck.Unavailable(SpeciesUnavailableReason.NO_MODEL),
    ) {
        state = if (rejection == null) CaptureState.PhotoAccepted(species) else CaptureState.PhotoRejected(rejection)
    }

    /** The platform could not take or read the photo after [startCapture] or [startLibraryCheck] returned true. */
    fun onCaptureFailed() {
        state = CaptureState.CaptureFailed
    }

    /** The camera cannot start. Remembered, so [retake] comes back here instead of to guidance. */
    fun onCameraUnavailable() {
        liveCaptureUnavailable = CaptureState.CameraUnavailable
        state = CaptureState.CameraUnavailable
    }

    /** The device has no tilt sensor. Remembered, so [retake] comes back here instead of to guidance. */
    fun onLevelSensorUnavailable() {
        liveCaptureUnavailable = CaptureState.LevelSensorUnavailable
        state = CaptureState.LevelSensorUnavailable
    }

    /**
     * Returns to live guidance, starting the steady hold from scratch. When live capture cannot
     * run, returns to the state that explains why, where a library photo can still be picked.
     */
    fun retake() {
        holdTimer.reset()
        latestCoverage = null
        state = liveCaptureUnavailable ?: CaptureState.Guiding(guidance = null)
    }

    private fun refreshGuidance(timestampMillis: Long) {
        if (state !is CaptureState.Guiding) return
        val tilt = latestTilt ?: return
        val coverage = latestCoverage ?: return

        val evaluated = evaluateGuidance(tilt, coverage, settings.guidance)
        state = CaptureState.Guiding(holdTimer.update(evaluated, timestampMillis))
    }
}
