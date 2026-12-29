import SwiftUI

struct Dot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 8, height: 8) }
}

/// Connection state in the title bar.
struct StatusPill: View {
    let link: AppModel.Link
    /// In the title bar iOS 26 already draws a capsule around a toolbar item.
    var framed = false

    var body: some View {
        HStack(spacing: 6) {
            Dot(color: tone)
            Text(label)
        }
        .font(Face.text(12, .medium, relativeTo: .caption))
        .foregroundStyle(tone)
        .padding(.horizontal, framed ? 10 : 2).padding(.vertical, framed ? 5 : 0)
        .background(framed ? wash : .clear, in: Capsule())
        .overlay(Capsule().stroke(framed ? Ink.line : .clear, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var tone: Color {
        switch link {
        case .online: Ink.go
        case .connecting, .offline, .notSignedIn: Ink.amber
        case .removed: Ink.stop
        }
    }

    private var wash: Color {
        switch link {
        case .online: Ink.goWash
        case .connecting, .offline, .notSignedIn: Ink.amberWash
        case .removed: Ink.stopWash
        }
    }

    private var label: LocalizedStringKey {
        switch link {
        case .online: "link.online"
        case .connecting: "link.connecting"
        case .offline: "link.pillOffline"
        case .notSignedIn: "link.pillNotSignedIn"
        case .removed: "link.pillRemoved"
        }
    }
}

/// Shown above everything when the phone is not connected.
struct LinkBanner: View {
    let link: AppModel.Link
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            switch link {
            case .online:
                EmptyView()
            case .connecting:
                ProgressView().tint(Ink.amber)
                Text("link.connecting").foregroundStyle(Ink.amber)
            case .offline:
                Dot(color: Ink.amber).padding(.top, 5)
                Text("link.offline").foregroundStyle(Ink.amber)
            case .notSignedIn:
                Dot(color: Ink.amber).padding(.top, 5)
                VStack(alignment: .leading, spacing: 8) {
                    Text("link.notSignedIn").foregroundStyle(Ink.amber)
                    Button("link.signIn") { model.retrySignIn() }
                        .buttonStyle(AmberButton())
                        .frame(maxWidth: 220)
                }
            case .removed:
                Dot(color: Ink.stop).padding(.top, 5)
                VStack(alignment: .leading, spacing: 4) {
                    Text("link.removed").foregroundStyle(Ink.stop)
                    Text("link.removedNote").font(Face.text(12, relativeTo: .caption)).foregroundStyle(Ink.text2)
                }
            }
            Spacer(minLength: 0)
        }
        .font(Face.text(14, .medium))
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(tint, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
        // The button must stay one of its own for VoiceOver.
        .accessibilityElement(children: link == .notSignedIn ? .contain : .combine)
    }

    private var tint: Color {
        switch link {
        case .online: .clear
        case .connecting, .offline, .notSignedIn: Ink.amberWash
        case .removed: Ink.stopWash
        }
    }
}

/// A number with its label, in a row of three at the top of the overview.
struct Tile: View {
    let value: String
    let label: LocalizedStringKey
    var tone: Color = Ink.text

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(Face.mono(24, .semibold)).foregroundStyle(tone)
                .minimumScaleFactor(0.7).lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
            Text(label).font(Face.text(11, .medium, relativeTo: .caption)).kerning(0.4)
                .textCase(.uppercase).foregroundStyle(Ink.text3).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// What a tab says when there is nothing to show, and what to do about it.
struct EmptyState: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light)).foregroundStyle(Ink.amber)
                .frame(width: 60, height: 60)
                .background(Ink.amberWash, in: RoundedRectangle(cornerRadius: Radius.large))
                .overlay(RoundedRectangle(cornerRadius: Radius.large).stroke(Ink.amberLine, lineWidth: 1))
            Text(title).font(Face.text(17, .medium, relativeTo: .headline))
            Text(message).font(Face.text(14, relativeTo: .subheadline)).foregroundStyle(Ink.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 28)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.medium))
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(Ink.line, lineWidth: 1))
    }
}

/// A rounded square with the first letter of a name.
struct Initial: View {
    let name: String
    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(Face.text(13, .strong, relativeTo: .footnote)).foregroundStyle(Ink.text2)
            .frame(width: 30, height: 30)
            .background(Ink.raised, in: RoundedRectangle(cornerRadius: Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Ink.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}
