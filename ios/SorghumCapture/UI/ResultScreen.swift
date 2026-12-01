import SwiftUI

/// One checked photo and its verdict: shown right after capture and when a photo is opened from
/// the history, so a result looks the same wherever the user meets it.
///
/// Layout follows shipped identification apps (Visual Look Up, Merlin, Seek): the photo is the
/// hero, edge to edge; the answer is a plain large title; confidence is a quiet subtitle; and
/// there is at most one thing to fix, pictured by its symbol.
///
/// Right after a capture the verdict is revealed by a short scan of the photo:
///
///     0 ms   photo shown, dimmed
///     0 ms   green scan line sweeps top to bottom over the photo
///   900 ms   line and dim fade; verdict settles in; success or warning haptic
///
/// Opened from the history, the verdict shows at once. With Reduce Motion, it fades in with
/// no sweep. The scan is presentation only: the check has already finished when this appears.
struct ResultScreen: View {
    let record: CaptureRecord
    /// Shown under the verdict when the result is opened later from the history.
    var showsTimestamp = false
    /// Plays the scan before revealing the verdict; set for a fresh capture only.
    var playsScanReveal = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 before the scan starts, 1 when the line has reached the bottom of the photo.
    @State private var scanProgress: CGFloat = 0
    @State private var isRevealed = false

    private enum Timing {
        /// Seconds. Long enough to read as "checking", short enough not to feel like waiting.
        static let scan = 0.9
        static let reveal = 0.3
    }

    /// Share of the screen height the photo takes: the hero, with the verdict close below it.
    private static let photoHeightFraction: CGFloat = 0.6

    var body: some View {
        let wording = record.verdict.wording
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photo
                verdict(wording)
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 4)
                    .opacity(isRevealed ? 1 : 0)
                    .offset(y: isRevealed || reduceMotion ? 0 : 8)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background(Theme.background)
        .task { await playReveal() }
        .sensoryFeedback(trigger: isRevealed) { _, isNowRevealed in
            guard isNowRevealed, playsScanReveal else { return nil }
            return record.verdict.wording.tone == .positive ? .success : .warning
        }
    }

    private func playReveal() async {
        if playsScanReveal && !reduceMotion {
            withAnimation(.easeInOut(duration: Timing.scan)) { scanProgress = 1 }
            try? await Task.sleep(for: .seconds(Timing.scan))
        }
        // Strong ease-out: fast start, gentle settle.
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: Timing.reveal)) { isRevealed = true }
    }

    /// The dim and sweeping line shown over the photo until the verdict is revealed.
    private var scanOverlay: some View {
        GeometryReader { geometry in
            let lineY = geometry.size.height * scanProgress
            ZStack(alignment: .top) {
                Color.black.opacity(0.35)
                // A soft trail behind the line, so the sweep reads as motion, not a moving bar.
                LinearGradient(colors: [.clear, Theme.accent.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
                    .offset(y: lineY - 120)
                Rectangle()
                    .fill(Theme.accent)
                    .frame(height: 2)
                    .shadow(color: Theme.accent, radius: 8)
                    .offset(y: lineY)
            }
        }
        .opacity(playsScanReveal && !isRevealed && !reduceMotion ? 1 : 0)
        .allowsHitTesting(false)
    }

    /// Edge to edge under the status bar, fading into the background so the title sits on it.
    /// The frame is fixed first and the image laid over it: a wide photo with `scaledToFill`
    /// would otherwise widen the whole column past the screen.
    private var photo: some View {
        Theme.surface
            .containerRelativeFrame(.vertical) { height, _ in height * Self.photoHeightFraction }
            .overlay {
                if let image = record.photo {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 40, weight: Theme.regular))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .overlay { scanOverlay }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, Theme.background], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
            }
            .accessibilityHidden(true)
    }

    private func verdict(_ wording: VerdictWording) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                if showsTimestamp {
                    Text(record.takenAt, format: .dateTime.hour().minute())
                        .font(.subheadline)
                        .foregroundStyle(Theme.tertiaryText)
                }
                Text(wording.headline)
                    .font(Theme.display(.largeTitle))
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = wording.subtitle {
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(Theme.color(for: wording.tone))
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            if let advice = wording.advice {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: wording.adviceSymbol)
                        .font(.body.weight(Theme.emphasis))
                        .foregroundStyle(Theme.color(for: wording.tone))
                        .frame(width: 24)
                    Text(advice)
                        .font(.body)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }

            if let race = raceWording(record.basicRace) {
                RaceSection(wording: race)
            }

            Label(provenance, systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(Theme.tertiaryText)
                .padding(.top, 8)
        }
    }

    /// Where the verdict came from. Results show the model version (CLAUDE.md, ML hygiene).
    private var provenance: String {
        guard let version = BundledSpeciesModel.bundledVersion else { return "Checked on this phone · quality only" }
        return "Checked on this phone · species model v\(version)"
    }

}
