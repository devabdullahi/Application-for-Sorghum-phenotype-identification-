import Shared

/// The words the user sees for each capture state and result. Wording only: every decision
/// (which guidance comes first, whether a photo passed, which species it shows) is made in the
/// shared core. Kept in one file so the camera screen and the history read the same.

/// The outcome of one photo check, as shown on the result card and in the history.
enum CaptureVerdict {
    case accepted(SpeciesCheck)
    case rejected(RejectionReason)
}

/// How a verdict reads. The headline is the answer itself, as a title with no full stop. The
/// subtitle qualifies it in a few words ("93% confident"). The advice is the one thing to do
/// next, with a symbol that pictures it; nil when there is nothing to fix.
struct VerdictWording {
    let headline: String
    let subtitle: String?
    let advice: String?
    let adviceSymbol: String
    let tone: Tone
}

extension CaptureVerdict {
    var wording: VerdictWording {
        switch self {
        case let .accepted(species): speciesWording(species)
        case let .rejected(reason): rejectionWording(reason)
        }
    }
}

private func speciesWording(_ species: SpeciesCheck) -> VerdictWording {
    switch species {
    case let sorghum as SpeciesCheckSorghum:
        return VerdictWording(
            headline: "Sorghum",
            subtitle: "\(wholePercent(sorghum.sorghumProbability)) confident",
            advice: nil,
            adviceSymbol: "checkmark",
            tone: .positive
        )
    case let notSorghum as SpeciesCheckNotSorghum:
        return VerdictWording(
            headline: "Not sorghum",
            subtitle: notSorghum.lookAlikeClassId.map { "Looks like \(lookAlikeName($0))" },
            advice: "Make sure the sample is from a sorghum plant, then take another photo.",
            adviceSymbol: "leaf",
            tone: .caution
        )
    case is SpeciesCheckNoPlant:
        return VerdictWording(
            headline: "No plant found",
            subtitle: nil,
            advice: "Place the sample on the board inside the frame.",
            adviceSymbol: "viewfinder",
            tone: .caution
        )
    case is SpeciesCheckUnsure:
        return VerdictWording(
            headline: "Not sure it\u{2019}s sorghum",
            subtitle: nil,
            advice: "Move closer, use good light, or photograph another part of the plant.",
            adviceSymbol: "camera.viewfinder",
            tone: .caution
        )
    default:
        // SpeciesCheckUnavailable: no model, or the model's output did not fit its metadata.
        return VerdictWording(
            headline: "Photo accepted",
            subtitle: "Species not checked",
            advice: nil,
            adviceSymbol: "checkmark",
            tone: .neutral
        )
    }
}

private func rejectionWording(_ reason: RejectionReason) -> VerdictWording {
    switch reason {
    case .noSample:
        VerdictWording(
            headline: "No sample found",
            subtitle: nil,
            advice: "Centre the whole sample in the frame, with space around it.",
            adviceSymbol: "viewfinder",
            tone: .caution
        )
    case .tooDark:
        VerdictWording(headline: "Too dark", subtitle: nil, advice: "Add more light.", adviceSymbol: "sun.max", tone: .caution)
    case .glare:
        VerdictWording(
            headline: "Too much glare",
            subtitle: nil,
            advice: "Move the light, or angle it away from the sample.",
            adviceSymbol: "light.max",
            tone: .caution
        )
    case .blurry:
        VerdictWording(headline: "Blurry photo", subtitle: nil, advice: "Hold the phone still.", adviceSymbol: "hand.raised", tone: .caution)
    default:
        VerdictWording(
            headline: "Photo not checked",
            subtitle: nil,
            advice: "Something went wrong reading the photo. Try again.",
            adviceSymbol: "arrow.clockwise",
            tone: .caution
        )
    }
}

/// The live instruction for the guidance pill, and its tone. The phone is held flat above the
/// board, so "lower the top edge" is clearer than "tilt forward", which depends on how the user
/// is standing. Same wording as Android.
func guidanceWording(_ guidance: GuidanceState?) -> (message: String, tone: Tone) {
    switch guidance {
    case .tiltTopDown: ("Lower the top edge of the phone", .caution)
    case .tiltBottomDown: ("Lower the bottom edge of the phone", .caution)
    case .tiltLeftDown: ("Lower the left edge of the phone", .caution)
    case .tiltRightDown: ("Lower the right edge of the phone", .caution)
    case .noSample: ("Place the sample inside the frame", .neutral)
    case .sampleCutOff: ("Sample is cut off. Move the phone farther away", .caution)
    case .holdSteady: ("Hold steady…", .positive)
    case .ready: ("Capturing…", .positive)
    default: ("Starting camera…", .neutral)
    }
}

/// Display names for the model's look-alike class ids (`model/sorghum_model/species_classes.py`).
private func lookAlikeName(_ classId: String) -> String {
    switch classId {
    case "johnson_grass": "Johnson grass"
    case "maize": "maize"
    case "sugarcane": "sugarcane"
    case "pearl_millet": "pearl millet"
    case "finger_millet": "finger millet"
    default: classId.replacingOccurrences(of: "_", with: " ")
    }
}

func wholePercent(_ fraction: Float) -> String {
    fraction.formatted(.percent.precision(.fractionLength(0)))
}
