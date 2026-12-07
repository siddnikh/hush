import SwiftUI

enum Palette {
    static let ok = Color.green
    static let warn = Color.orange
    static let fail = Color.red
    static let info = Color.blue
}

struct Chip: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var dot = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(tint).frame(width: 6, height: 6) }
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 10.5, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(tint)
        .brightness(scheme == .dark ? 0.18 : -0.04)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .fixedSize()
    }
}

struct PulsingDot: View {
    var color: Color = Palette.ok
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.35))
                .frame(width: 6, height: 6)
                .scaleEffect(pulse ? 2.2 : 1)
                .opacity(pulse ? 0 : 1)
            Circle().fill(color).frame(width: 6, height: 6)
        }
        .frame(width: 8, height: 8)
        .onAppear {
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

struct WatchingChip: View {
    var body: some View {
        HStack(spacing: 5) {
            PulsingDot()
            Text("Watching").font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(Palette.ok)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Palette.ok.opacity(0.14)))
        .fixedSize()
    }
}

struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.85), tint], startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .frame(width: size, height: size)
    }
}

struct Card<Content: View>: View {
    var tint: Color? = nil
    var radius: CGFloat = 12
    var padding: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tint.map { $0.opacity(0.12) } ?? Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder((tint ?? .primary).opacity(tint == nil ? 0.07 : 0.22), lineWidth: 0.5)
            )
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            if let count, count > 0 {
                Text("\(count)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 2)
    }
}

struct PillButtonStyle: ButtonStyle {
    var tint: Color = .accentColor
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, tint: tint, prominent: prominent)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let tint: Color
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(prominent ? tint : tint.opacity(hovering ? 0.2 : 0.13))
                        .brightness(prominent && hovering ? 0.06 : 0)
                )
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var resting: Double = 0

    func makeBody(configuration: Configuration) -> some View {
        IconBody(configuration: configuration, resting: resting)
    }

    private struct IconBody: View {
        let configuration: Configuration
        let resting: Double
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(hovering ? resting + 0.08 : resting)))
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct Spinner: View {
    var size: CGFloat = 11
    var tint: Color = .secondary
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.8)
            .stroke(tint, style: StrokeStyle(lineWidth: size * 0.16, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spinning = true }
            }
            .accessibilityLabel("In progress")
    }
}

struct InlineSpinner: View {
    var label: String

    var body: some View {
        HStack(spacing: 5) {
            Spinner()
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 0)
                Capsule()
                    .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.16))
                    .frame(width: 28, height: 16)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                            .padding(2)
                    }
                    .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct HoverHighlight: ViewModifier {
    var radius: CGFloat = 8
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.05 : 0))
            )
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension View {
    func hoverHighlight(radius: CGFloat = 8) -> some View { modifier(HoverHighlight(radius: radius)) }
}

private struct PreviewRenderingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var isPreviewRendering: Bool {
        get { self[PreviewRenderingKey.self] }
        set { self[PreviewRenderingKey.self] = newValue }
    }
}

struct MaybeScroll<Content: View>: View {
    var maxHeight: CGFloat? = nil
    @ViewBuilder var content: Content
    @Environment(\.isPreviewRendering) private var preview

    var body: some View {
        // ImageRenderer draws ScrollView contents blank, so preview renders lay the content out flat.
        if preview {
            content
        } else {
            ScrollView { content }.frame(maxHeight: maxHeight)
        }
    }
}

enum RelativeTime {
    static func short(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86_400 { return "\(s / 3600)h ago" }
        if s < 7 * 86_400 { return "\(s / 86_400)d ago" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension PromptKind {
    var label: String {
        switch self {
        case .keychain: return "Keychain"
        case .gatekeeper: return "Gatekeeper"
        case .privacy: return "Privacy"
        case .authorization: return "Admin"
        }
    }

    var tint: Color {
        switch self {
        case .keychain: return .indigo
        case .gatekeeper: return .pink
        case .privacy: return .blue
        case .authorization: return .gray
        }
    }
}

enum CheckStatus {
    case ok, problem, info

    init(_ raw: String) {
        switch raw {
        case "ok": self = .ok
        case "problem": self = .problem
        default: self = .info
        }
    }
}

extension HushCLI.DoctorCheck {
    var state: CheckStatus { CheckStatus(status) }

    var fixCommand: FixCommand? {
        guard state == .problem, let fix else { return nil }
        return FixCommand(commandLine: fix)
    }

    var shortTitle: String { CheckStyle.of(id)?.title ?? title }
    var symbol: String { CheckStyle.of(id)?.symbol ?? "stethoscope" }
    var tint: Color { CheckStyle.of(id)?.tint ?? .gray }

    var chip: Chip {
        switch state {
        case .ok: return Chip(text: "OK", symbol: "checkmark", tint: Palette.ok)
        case .problem:
            return fixCommand == nil
                ? Chip(text: "Attention", symbol: "exclamationmark", tint: Palette.warn)
                : Chip(text: "Needs fix", symbol: "exclamationmark", tint: Palette.warn)
        case .info:
            if id == "chrome-for-testing-builds", let detail {
                let count = detail.hasPrefix("None") ? 0 : detail.split(separator: ",").count
                return Chip(text: count == 0 ? "None" : "\(count) installed", tint: Palette.info)
            }
            return Chip(text: "Info", tint: Palette.info)
        }
    }
}

struct CheckStyle {
    let title: String
    let symbol: String
    let tint: Color
    let explainer: String

    static let all: [(id: String, style: CheckStyle)] = [
        ("chrome-safe-storage", CheckStyle(title: "Test browser key", symbol: "key.fill", tint: .indigo,
                                           explainer: "Can your Chrome for Testing builds read their cookie key without a prompt?")),
        ("chrome-stable-safe-storage", CheckStyle(title: "Chrome keychain", symbol: "key", tint: .purple,
                                                  explainer: "Regular Google Chrome's key. Shown for reference; hush leaves it alone.")),
        ("chrome-mock-keychain", CheckStyle(title: "Mock keychain flag", symbol: "theatermasks.fill", tint: .teal,
                                            explainer: "Are test browsers launched with \u{2011}\u{2011}use\u{2011}mock\u{2011}keychain, so they never touch the real keychain?")),
        ("chrome-for-testing-builds", CheckStyle(title: "Test browsers", symbol: "globe", tint: .blue,
                                                 explainer: "Which Chrome for Testing builds hush found on this Mac.")),
        ("signing-identity", CheckStyle(title: "Signing identity", symbol: "signature", tint: .pink,
                                        explainer: "A local certificate so privacy permissions survive rebuilds of your own tools.")),
        ("cargo-runner", CheckStyle(title: "Cargo runner", symbol: "shippingbox.fill", tint: .brown,
                                    explainer: "Makes cargo run and cargo test sign binaries, so they keep their permissions."))
    ]

    static func of(_ id: String) -> CheckStyle? { all.first { $0.id == id }?.style }
}

struct AppMark: View {
    var size: CGFloat

    private static let icon: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))

    var body: some View {
        if let icon = Self.icon {
            // The icns artwork sits inside the standard ~10% macOS icon margin, so draw it larger to match a tile.
            Image(nsImage: icon).resizable().interpolation(.high)
                .frame(width: size * 1.22, height: size * 1.22)
                .frame(width: size, height: size)
        } else {
            IconTile(symbol: "bell.slash.fill", tint: Color(red: 0.36, green: 0.33, blue: 0.95), size: size)
        }
    }
}
