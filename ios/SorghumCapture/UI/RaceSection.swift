import SwiftUI

/// The experimental basic-race hint on a sorghum result (ADR-0014): which race the photo most
/// likely shows, every race's share as one colour bar, and a plain "experimental" label.
/// The races and their probabilities come from the shared core; this only draws them.
///
/// The caller shows this only when `raceWording(_:)` returns a value, which it does for a
/// sorghum photo with a readable race output; an unavailable race is never guessed.
struct RaceSection: View {
    /// The shared `BasicRaceReading` turned into text and a sorted breakdown by
    /// `raceWording(_:)` in CaptureWording.swift.
    let wording: RaceWording

    /// Points. Thin enough to read as a summary under the title, not as a chart.
    private static let barHeight: CGFloat = 10
    /// Points between segments, so neighbouring races with similar colours stay distinct.
    private static let barGap: CGFloat = 2

    /// Header, title, bar and legend in one card, read by VoiceOver as one element. The bar is
    /// hidden from VoiceOver because the legend already reads every percentage.
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Text(wording.title)
                .font(.title2.weight(Theme.emphasis))
                .foregroundStyle(Theme.primaryText)
            breakdownBar
            legend
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceBackground()
        .accessibilityElement(children: .combine)
    }

    /// The section label, plus an "Experimental" badge whenever the shared model metadata marks
    /// the race head as not meeting its accuracy goal (ADR-0014).
    private var header: some View {
        HStack(spacing: 8) {
            Text("Race")
                .font(Theme.eyebrow)
                .textCase(.uppercase)
                .foregroundStyle(Theme.secondaryText)
            if wording.isExperimental {
                Text("Experimental")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .overlay { Capsule().strokeBorder(Theme.tertiaryText, lineWidth: 1) }
            }
        }
    }

    /// All races side by side, each as wide as its probability, in its own colour.
    private var breakdownBar: some View {
        GeometryReader { geometry in
            // Gaps are taken out first so the segments' widths still sum to the probabilities.
            let gaps = Self.barGap * CGFloat(max(wording.breakdown.count - 1, 0))
            let widthForRaces = max(geometry.size.width - gaps, 0)
            HStack(spacing: Self.barGap) {
                ForEach(wording.breakdown, id: \.race) { entry in
                    Theme.color(forRace: entry.race)
                        .frame(width: widthForRaces * CGFloat(entry.probability))
                }
            }
        }
        .frame(height: Self.barHeight)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    /// One line per race, most likely first. Returned races read in full; the rest step back.
    /// Which races count as returned is the shared answer rule's choice (`answeredRaces`), not
    /// a cut-off applied here.
    private var legend: some View {
        VStack(spacing: 10) {
            ForEach(wording.breakdown, id: \.race) { entry in
                let isAnswered = wording.answeredRaces.contains(entry.race)
                HStack(spacing: 10) {
                    Circle()
                        .fill(Theme.color(forRace: entry.race))
                        .frame(width: 10, height: 10)
                    Text(entry.race)
                        .foregroundStyle(isAnswered ? Theme.primaryText : Theme.secondaryText)
                    Spacer()
                    Text(wholePercent(entry.probability))
                        .monospacedDigit()
                        .foregroundStyle(isAnswered ? Theme.primaryText : Theme.tertiaryText)
                }
                .font(.subheadline.weight(isAnswered ? Theme.emphasis : Theme.regular))
            }
        }
    }
}
