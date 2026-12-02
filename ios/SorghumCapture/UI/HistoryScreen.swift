import SwiftUI

/// Every photo checked since the app was opened, newest first, as a plain list; a row opens the
/// full result. Records live in memory only, so the footer says they go when the app closes.
struct HistoryScreen: View {
    /// `CaptureModel.history`, newest first. Passed in rather than read from the model so this
    /// screen stays a plain renderer with no access to the capture flow.
    let records: [CaptureRecord]

    /// The empty state, or the list of records. Rows reuse `ResultScreen` so a past result
    /// looks exactly like it did right after capture, with its time added.
    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No photos yet",
                    systemImage: "camera.viewfinder",
                    description: Text("Each photo you check appears here with its result.")
                )
            } else {
                List {
                    Section {
                        ForEach(records) { record in
                            NavigationLink {
                                // No scan reveal here: the reveal belongs to a fresh capture.
                                ResultScreen(record: record, showsTimestamp: true)
                                    .toolbarBackground(.hidden, for: .navigationBar)
                            } label: {
                                HistoryRow(record: record)
                            }
                            .listRowBackground(Theme.surface)
                        }
                    } footer: {
                        Text("Kept until you close the app. Photos never leave this phone.")
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// Thumbnail, verdict and time: enough to find a photo again without opening it.
private struct HistoryRow: View {
    /// The checked photo this row summarises.
    let record: CaptureRecord

    /// Points. Large enough to recognise the sample, small enough to keep rows compact.
    private static let thumbnailSize: CGFloat = 56

    /// Headline and tone come from `CaptureWording`, the same wording the result screen uses,
    /// so a row never disagrees with the result it opens.
    var body: some View {
        let wording = record.verdict.wording
        HStack(spacing: 14) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(wording.headline)
                    .font(.body.weight(Theme.emphasis))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.color(for: wording.tone))
                        .frame(width: 6, height: 6)
                    Text(record.takenAt, format: .dateTime.hour().minute())
                        .monospacedDigit()
                    // The experimental race, in its colour, when there is one.
                    if let race = raceWording(record.basicRace), let likeliest = race.answeredRaces.first {
                        Text("·")
                        Text(likeliest)
                            .foregroundStyle(Theme.color(forRace: likeliest))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// The photo, or a placeholder when it could not be turned into an image
    /// (`CaptureRecord.photo` is nil), so every row keeps the same layout.
    @ViewBuilder
    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.thumbnailCornerRadius, style: .continuous)
        if let image = record.photo {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .clipShape(shape)
        } else {
            shape
                .fill(Theme.background)
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .overlay { Image(systemName: "photo").foregroundStyle(Theme.tertiaryText) }
        }
    }
}
