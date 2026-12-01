import SwiftUI

/// How to take a good photo, what the app does with photos, and which model is installed.
/// The app has no accounts and no network, so there is nothing to sign in to or sync.
struct SettingsScreen: View {
    var body: some View {
        List {
            Section("Capture") {
                NavigationLink {
                    PhotoGuideScreen()
                } label: {
                    SettingsRow(systemImage: "camera.viewfinder", title: "Photo guide")
                }
                // The row background must sit on the link itself; the chevron cell ignores the label's.
                .listRowBackground(Theme.surface)
            }

            Section {
                SettingsRow(systemImage: "wifi.slash", title: "Works offline", value: "Always")
                SettingsRow(systemImage: "lock", title: "Photos", value: "Stay on this phone")
                SettingsRow(systemImage: "clock.arrow.circlepath", title: "History", value: "Cleared on close")
            } header: {
                Text("Privacy")
            } footer: {
                Text("Photos are checked on this phone and are never uploaded or saved. The app has no account, analytics or internet access.")
            }

            Section("About") {
                SettingsRow(systemImage: "leaf", title: "Species model", value: speciesModelVersion)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
    }

    /// The bundled species model's version, or a note that the app runs without the species check.
    private var speciesModelVersion: String {
        BundledSpeciesModel.bundledVersion.map { "v\($0)" } ?? "Not installed"
    }
}

/// One settings line: icon, title, and an optional value on the right.
private struct SettingsRow: View {
    let systemImage: String
    let title: String
    var value: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: Theme.regular))
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(Theme.primaryText)
            Spacer()
            if let value {
                Text(value)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Theme.surface)
        .accessibilityElement(children: .combine)
    }
}

/// The capture routine in four steps. Matches what the live guidance and the quality check ask
/// for, so the user learns the rules before the camera has to correct them.
private struct PhotoGuideScreen: View {
    private let steps: [(systemImage: String, title: String, detail: String)] = [
        ("square.dashed", "Lay the sample flat", "Place the leaf, panicle or grain on the board, inside the frame, with space around it."),
        ("sun.max", "Use even light", "Daylight or shade works best. Avoid flash and bright reflections, which cause glare."),
        ("iphone.gen3", "Hold the phone level", "Keep the phone flat above the board. The guide tells you which edge to lower."),
        ("hand.raised", "Hold still", "When the frame turns green, hold steady. The photo is taken for you."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Photo guide")
                    .font(Theme.display(.largeTitle))
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 16) {
                        Image(systemName: step.systemImage)
                            .font(.system(size: 20, weight: Theme.regular))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44)
                            .background(Theme.accent.opacity(0.12), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(index + 1). \(step.title)")
                                .font(.headline)
                                .foregroundStyle(Theme.primaryText)
                            Text(step.detail)
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(Theme.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceBackground()
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
    }
}
