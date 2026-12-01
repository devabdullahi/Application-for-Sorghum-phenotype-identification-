import SwiftUI

/// The experimental basic-race hint on a sorghum result (ADR-0014): which race the photo most
/// likely shows, every race's share as one colour bar, and a plain "experimental" label.
/// The races and their probabilities come from the shared core; this only draws them.
struct RaceSection: View {
    let wording: RaceWording

    private static let barHeight: CGFloat = 10
    private static let barGap: CGFloat = 2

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
