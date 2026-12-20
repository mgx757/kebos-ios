import CoreText
import SwiftUI
import UIKit

/// The desktop app's look (src/styles.css in OLUZA Shell): a dark "ink" scale,
/// warm paper text, one amber accent, green for up and red for stopped.
/// The light scheme mirrors `[data-theme='light']`.
enum Ink {
    static let well = Color.dynamic(dark: 0x07080B, light: 0xE4DFD2)   // --ink-0, the terminal well
    static let chrome = Color.dynamic(dark: 0x0C0F15, light: 0xEBE6DA) // --ink-1
    static let page = Color.dynamic(dark: 0x11141B, light: 0xF2EEE6)   // --ink-2
    static let card = Color.dynamic(dark: 0x171B24, light: 0xFAF8F3)   // --ink-3
    static let raised = Color.dynamic(dark: 0x1F2430, light: 0xEFEBE1) // --ink-4
    static let hover = Color.dynamic(dark: 0x2A303D, light: 0xE4DFD2)  // --ink-5

    static let line = Color.dynamic(dark: 0xF2EEE6, light: 0x14161C, alpha: 0.075)
    static let line2 = Color.dynamic(dark: 0xF2EEE6, light: 0x14161C, alpha: 0.13)

    static let text = Color.dynamic(dark: 0xF2EEE6, light: 0x14161C)
    static let text2 = Color.dynamic(dark: 0xB9B3A8, light: 0x4A4740)
    static let text3 = Color.dynamic(dark: 0x7F7A71, light: 0x6F6A60)
    static let text4 = Color.dynamic(dark: 0x57534D, light: 0x9A958A)

    static let amber = Color.dynamic(dark: 0xFFB020, light: 0x8F5600)
    static let amberHi = Color.dynamic(dark: 0xFFC350, light: 0xA86500)
    static let onAmber = Color(hex: 0x241800)
    static let amberWash = Color.dynamic(dark: 0xFFB020, light: 0x8F5600, alpha: 0.10)
    static let amberLine = Color.dynamic(dark: 0xFFB020, light: 0x8F5600, alpha: 0.38)

    static let go = Color.dynamic(dark: 0x8FD694, light: 0x17692A)
    static let goWash = Color.dynamic(dark: 0x8FD694, light: 0x17692A, alpha: 0.11)
    static let stop = Color.dynamic(dark: 0xFF7A68, light: 0xB3261E)
    static let stopWash = Color.dynamic(dark: 0xFF7A68, light: 0xB3261E, alpha: 0.12)
}

enum Radius {
    static let small: CGFloat = 6
    static let medium: CGFloat = 10
    static let large: CGFloat = 14
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    static func dynamic(dark: UInt32, light: UInt32, alpha: Double = 1) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        })
    }
}

/// Space Grotesk for Latin text, IBM Plex Sans Arabic for Arabic (the desktop
/// pairs them the same way), and the system monospaced face for code and numbers.
enum Face {
    static func registerFonts() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    enum Weight { case regular, medium, strong }

    static func text(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let (latin, arabic): (String, String) = switch weight {
        case .regular: ("SpaceGrotesk-Regular", "IBMPlexSansArabic-Regular")
        case .medium: ("SpaceGrotesk-Medium", "IBMPlexSansArabic-Medium")
        case .strong: ("SpaceGrotesk-Bold", "IBMPlexSansArabic-SemiBold")
        }
        let scaled = UIFontMetrics(forTextStyle: style.ui).scaledValue(for: size)
        let base = UIFont(name: latin, size: scaled) ?? UIFont.systemFont(ofSize: scaled)
        let fallback = UIFontDescriptor(name: arabic, size: scaled)
        let descriptor = base.fontDescriptor.addingAttributes([.cascadeList: [fallback]])
        return Font(UIFont(descriptor: descriptor, size: scaled))
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

private extension Font.TextStyle {
    var ui: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

/// A desktop-style card: ink-3 surface, hairline border, 10 pt corners.
struct Card<Content: View>: View {
    var title: LocalizedStringKey?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).font(Face.text(11, .medium, relativeTo: .caption)).kerning(0.6)
                        .textCase(.uppercase).foregroundStyle(Ink.text3)
                    Spacer()
                    if let trailing {
                        Text(trailing).font(Face.mono(11)).foregroundStyle(Ink.text3)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
    }
}

/// One line inside a card, with a hairline above every row but the first.
struct Row<Leading: View, Trailing: View>: View {
    var first = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Ink.line).frame(height: 1) }
            HStack(spacing: 10) {
                leading
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
    }
}

/// The amber primary button of the desktop, and its quiet counterpart.
struct AmberButton: ButtonStyle {
    var quiet = false
    func makeBody(configuration: Configuration) -> some View {
        AmberLabel(configuration: configuration, quiet: quiet)
    }
}

/// The button's look. A style cannot read `isEnabled` itself, so a view does,
/// and a button that cannot be pressed now looks like it.
private struct AmberLabel: View {
    let configuration: ButtonStyleConfiguration
    let quiet: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(Face.text(15, .medium))
            .foregroundStyle(quiet ? Ink.text : Ink.onAmber)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: Radius.medium)
                    .fill(quiet ? Ink.raised : (configuration.isPressed ? Ink.amberHi : Ink.amber))
            )
            .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(quiet ? Ink.line2 : .clear, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.9 : 1) : 0.35)
    }
}

extension View {
    /// The page behind everything.
    func inkPage() -> some View {
        background(Ink.page.ignoresSafeArea())
            .font(Face.text(15))
            .foregroundStyle(Ink.text)
    }
}
