import SwiftUI

/// The app's visual language, in one place so every screen looks like the same app.
/// Only appearance lives here: colours, type, spacing and shapes. No capture rules.
///
/// - Dark-only: the camera screen needs a dark frame around the live preview, and the other
///   screens match it so moving between them does not flash.
/// - Green: the colour of a healthy leaf, the thing the user photographs.
/// - SF Pro Rounded in two weights only (`regular`, `semibold`), so hierarchy comes from size,
///   not from a ladder of weights. The rounded design is applied once at the root
///   (`SorghumCaptureApp`); fonts here only pick size and weight.
/// - Floating controls use Liquid Glass on iOS 26 and later, and a blur material before that.
enum Theme {
    // MARK: Colours

    /// Screen background: near-black with a hint of green so cards and glass read as one family.
    static let background = Color(red: 0.03, green: 0.06, blue: 0.04)
    /// Cards and list groups.
    static let surface = Color(red: 0.08, green: 0.13, blue: 0.10)
    /// Hairline borders on surfaces; adds edge definition on OLED black without a heavy stroke.
    static let surfaceStroke = Color.white.opacity(0.08)

    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.4)

    /// Brand green: the one primary action per screen, icons and the "aligned" state.
    static let accent = Color(red: 0.30, green: 0.80, blue: 0.47)

    /// Result and guidance tones. Each has one meaning across the whole app. Positive is the
    /// brand green, so "good" and "go" look the same.
    static func color(for tone: Tone) -> Color {
        switch tone {
        case .positive: accent
        case .caution: Color(red: 1.0, green: 0.68, blue: 0.30)
        case .neutral: Color.white.opacity(0.85)
        }
    }

    /// One colour per basic race, so a race is recognisable at a glance in the breakdown bar,
    /// the legend and the history. None is green or orange, which already mean "good" and
    /// "fix something". An unknown race name (a future model) gets a neutral grey.
    static func color(forRace race: String) -> Color {
        switch race {
        case "Bicolor": Color(red: 0.66, green: 0.56, blue: 0.98)   // violet
        case "Caudatum": Color(red: 0.98, green: 0.86, blue: 0.36)  // grain yellow
        case "Durra": Color(red: 0.96, green: 0.44, blue: 0.42)     // red
        case "Guinea": Color(red: 0.38, green: 0.68, blue: 1.0)     // blue
        case "Kafir": Color(red: 0.95, green: 0.52, blue: 0.82)     // pink
        default: Color.white.opacity(0.5)
        }
    }

    // MARK: Type

    /// The only two weights in the app.
    static let regular = Font.Weight.regular
    static let emphasis = Font.Weight.semibold

    /// Screen titles and result headlines.
    static func display(_ style: Font.TextStyle) -> Font {
        .system(style).weight(emphasis)
    }

    /// Small all-caps labels above a value ("SAMPLE RESULT").
    static let eyebrow = Font.caption.weight(emphasis)

    // MARK: Layout

    // Shape rule: actions are pills, icon buttons are circles, cards are 22, thumbnails are 12,
    // and the result photo is edge to edge with no corners. Nothing else.
    static let screenPadding: CGFloat = 20
    static let cardPadding: CGFloat = 20
    static let cardCornerRadius: CGFloat = 22
    static let thumbnailCornerRadius: CGFloat = 12
    /// Round icon buttons over the camera; 48 pt keeps them above the 44 pt minimum touch target.
    static let iconButtonSize: CGFloat = 48
}

extension Theme {
    /// Gives the system navigation bar the app's rounded titles, so screens can use native
    /// titles (with large-title collapse) instead of hand-made headers. Call once at launch.
    static func configureNavigationBar() {
        let largeTitleFont = roundedFont(.largeTitle)
        let titleFont = roundedFont(.headline)
        let white = UIColor.white

        // Transparent at rest, so a result photo can sit under the bar; blurred once content
        // scrolls beneath it.
        let atRest = UINavigationBarAppearance()
        atRest.configureWithTransparentBackground()
        let scrolled = UINavigationBarAppearance()
        scrolled.configureWithDefaultBackground()
        for appearance in [atRest, scrolled] {
            appearance.largeTitleTextAttributes = [.font: largeTitleFont, .foregroundColor: white]
            appearance.titleTextAttributes = [.font: titleFont, .foregroundColor: white]
        }
        UINavigationBar.appearance().scrollEdgeAppearance = atRest
        UINavigationBar.appearance().standardAppearance = scrolled
        UINavigationBar.appearance().compactAppearance = scrolled
    }

    /// The text style's Dynamic Type size, in SF Pro Rounded semibold (the emphasis weight).
    private static func roundedFont(_ style: UIFont.TextStyle) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        let semibold = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        guard let rounded = semibold.fontDescriptor.withDesign(.rounded) else { return semibold }
        return UIFont(descriptor: rounded, size: base.pointSize)
    }
}

/// What a message means to the user. The capture logic decides the outcome; the tone only picks
/// how it is coloured.
enum Tone {
    /// Good outcome or ready to go.
    case positive
    /// Something the user should fix.
    case caution
    /// Information, or waiting.
    case neutral
}

extension View {
    /// A filled rounded surface with a hairline edge, used for cards and list groups.
    func surfaceBackground(cornerRadius: CGFloat = Theme.cardCornerRadius) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.surfaceStroke, lineWidth: 1)
            }
    }

    /// Liquid Glass for controls that float over the camera or content, optionally tinted.
    /// Before iOS 26 there is no glass, so a blur material (or the tint as a fill) stands in.
    @ViewBuilder
    func glassBackground<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else if let tint {
            background(tint, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(Theme.surfaceStroke, lineWidth: 1) }
        }
    }
}

/// The one full-width primary action at the bottom of a screen ("Back to camera"): green glass.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(Theme.emphasis))
            // Dark text on bright green reads far better than white (about 2:1 contrast).
            .foregroundStyle(Theme.background)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .contentShape(Capsule())
            .glassBackground(in: Capsule(), tint: Theme.accent)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// A round glass icon button that floats over the camera preview.
struct FloatingIconButtonLabel: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: Theme.emphasis))
            .foregroundStyle(.white)
            .frame(width: Theme.iconButtonSize, height: Theme.iconButtonSize)
            .glassBackground(in: Circle())
    }
}
