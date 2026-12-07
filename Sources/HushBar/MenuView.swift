import SwiftUI

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.isPreviewRendering) private var preview

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
                SummaryCard()
                if !model.axTrusted { accessibilityCallout }
                if let request = model.passwordRequest { PasswordCard(request: request) }
                if let banner = model.banner { BannerView(banner: banner) }
                PromptsSection()
                HealthSection()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)
            Divider().opacity(0.6)
            footer
        }
        .frame(width: 360)
        .onAppear { if !preview { model.refreshStatus() } }
    }

    private var header: some View {
        HStack(spacing: 8) {
            AppMark(size: 22)
            Text("hush").font(.system(size: 15, weight: .bold, design: .rounded))
            Text(Hush.version)
                .font(.system(size: 10, weight: .medium)).monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
            Spacer(minLength: 4)
            statusChips
            Button { HelpWindow.show() } label: { Image(systemName: "questionmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(IconButtonStyle(resting: 0.07))
                .help("What does all this mean?")
        }
    }

    @ViewBuilder private var statusChips: some View {
        if !model.axTrusted {
            Chip(text: "No Accessibility", symbol: "eye.slash", tint: Palette.warn)
                .help("hush sees that a prompt appeared but can't read which app or item it was about.")
        } else if !model.logAvailable {
            Chip(text: "Windows only", symbol: "exclamationmark.triangle.fill", tint: Palette.warn)
                .help("The system log stream is unavailable (it needs an admin account), so hush can't always tell which program asked.")
        } else {
            WatchingChip().help("Watching for prompt windows and reading the system log.")
        }
    }

    private var accessibilityCallout: some View {
        Card(tint: Palette.warn, padding: 9) {
            HStack(spacing: 10) {
                IconTile(symbol: "hand.raised.fill", tint: Palette.warn, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Allow Accessibility").font(.system(size: 12, weight: .semibold))
                    Text("To see which app each prompt is from").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("Grant") { model.requestAccessibility() }
                    .buttonStyle(PillButtonStyle(tint: Palette.warn))
            }
        }
    }

    private var footer: some View {
        HStack {
            Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                Text("Launch at login").font(.system(size: 12))
            }
            .toggleStyle(PillSwitchStyle())
            .fixedSize()
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                HStack(spacing: 6) {
                    Text("Quit")
                    Text("⌘Q").foregroundStyle(.tertiary)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverHighlight(radius: 6)
            .keyboardShortcut("q")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct SummaryCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Card(radius: 14, padding: 12) {
            HStack(spacing: 12) {
                glyph
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .contentTransition(.opacity)
                    HStack(spacing: 5) {
                        Chip(text: "\(model.promptsCaught) caught", symbol: "bell.fill", tint: .secondary)
                            .help("Prompts hush has seen and logged.")
                        if model.oneClickFixes > 0 {
                            Chip(text: "\(model.oneClickFixes) one-click \(model.oneClickFixes == 1 ? "fix" : "fixes")",
                                 symbol: "wand.and.stars", tint: .accentColor)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.thingsToFix)
    }

    private var noReport: Bool { model.lastReport == nil }

    private var headline: String {
        if noReport {
            if case .failed = model.doctor { return "Couldn't check health" }
            return "Checking…"
        }
        let n = model.thingsToFix
        return n == 0 ? "All quiet" : "\(n) \(n == 1 ? "thing" : "things") to fix"
    }

    @ViewBuilder private var glyph: some View {
        let (symbol, tint): (String, Color) = {
            if noReport {
                if case .failed = model.doctor { return ("exclamationmark.triangle.fill", Palette.fail) }
                return ("stethoscope", .gray)
            }
            return model.thingsToFix == 0 ? ("checkmark", Palette.ok) : ("exclamationmark", Palette.warn)
        }()
        ZStack {
            Circle().fill(tint.opacity(0.16)).frame(width: 46, height: 46)
            Circle()
                .fill(LinearGradient(colors: [tint.opacity(0.8), tint], startPoint: .top, endPoint: .bottom))
                .frame(width: 34, height: 34)
                .shadow(color: tint.opacity(0.35), radius: 4, y: 2)
            Image(systemName: symbol).font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
        }
        .frame(width: 46, height: 46)
    }
}

private struct BannerView: View {
    @EnvironmentObject var model: AppModel
    let banner: Banner

    var body: some View {
        Card(tint: tint, padding: 9) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(banner.title).font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = banner.detail {
                        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(detail)
                    }
                }
                Spacer(minLength: 0)
                Button { model.banner = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(IconButtonStyle())
                    .padding(-4)
                    .help("Dismiss")
            }
        }
    }

    private var icon: String {
        switch banner.level {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch banner.level {
        case .success: return Palette.ok
        case .warning: return Palette.warn
        case .failure: return Palette.fail
        }
    }
}

private struct PasswordCard: View {
    @EnvironmentObject var model: AppModel
    let request: PendingFix
    @State private var password = ""

    var body: some View {
        Card(tint: .accentColor, padding: 11) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    IconTile(symbol: "lock.fill", tint: .accentColor, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(request.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("Login keychain password").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Text("Adds only these app builds to one keychain item's access list. Your password is passed to hush once and never stored.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(run)
                HStack(spacing: 6) {
                    Text(request.command.display).font(.system(size: 10).monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(request.command.display)
                    Spacer(minLength: 4)
                    Button("Cancel") { password = ""; model.passwordRequest = nil }
                        .buttonStyle(PillButtonStyle(tint: .secondary, prominent: false))
                        .keyboardShortcut(.cancelAction)
                    Button("Run Fix", action: run)
                        .buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(password.isEmpty)
                }
            }
        }
    }

    private func run() {
        guard !password.isEmpty else { return }
        let secret = password
        password = ""
        model.runFix(request.command, password: secret, successTitle: request.successTitle)
    }
}

private struct PromptsSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionHeader(title: "Recent prompts", count: model.prompts.isEmpty ? nil : model.prompts.count) {
                if !model.prompts.isEmpty {
                    Button("Clear") { model.clearHistory() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .help("Forget all caught prompts")
                }
            }
            if model.prompts.isEmpty {
                emptyState
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    MaybeScroll(maxHeight: 240) {
                        // The inset leaves room for each card's hover dismiss button, which sits over its corner.
                        VStack(spacing: 6) {
                            ForEach(model.prompts) { PromptCard(prompt: $0, now: context.date) }
                        }
                        .padding(6)
                    }
                    .padding(-6)
                }
            }
        }
    }

    private var emptyState: some View {
        Card(padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.06)).frame(width: 36, height: 36)
                    Image(systemName: "bell.slash").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("No prompts caught yet").font(.system(size: 12, weight: .semibold))
                    Text("Keychain, Gatekeeper and privacy prompts land here.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct PromptCard: View {
    @EnvironmentObject var model: AppModel
    let prompt: CaughtPrompt
    let now: Date
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: prompt.kind.symbol, tint: prompt.kind.tint, size: 28)
                .saturation(prompt.resolved ? 0 : 1)
                .opacity(prompt.resolved ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(prompt.app).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(prompt.resolved ? .secondary : .primary)
                HStack(spacing: 5) {
                    Chip(text: prompt.kind.label, tint: prompt.kind.tint)
                    if prompt.count > 1 {
                        Chip(text: "×\(prompt.count)", tint: .secondary).help("Seen \(prompt.count) times")
                    }
                    Text(RelativeTime.short(prompt.lastSeen, now: now))
                        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.075 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            if !prompt.resolved {
                Button { model.dismiss(prompt) } label: {
                    Image(systemName: "xmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.secondary)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(.regularMaterial))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(x: -5, y: -5)
                .opacity(hovering ? 1 : 0)
                .help("Dismiss")
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(tooltip)
        .contextMenu {
            if !prompt.resolved { Button("Dismiss") { model.dismiss(prompt) } }
        }
    }

    private var tooltip: String {
        [prompt.wanted, prompt.path, prompt.fix?.display].compactMap { $0 }.joined(separator: "\n")
    }

    @ViewBuilder private var trailing: some View {
        if prompt.resolved {
            Chip(text: prompt.fix == nil ? "Dismissed" : "Resolved", symbol: "checkmark", tint: .secondary)
        } else {
            Group {
                if let fix = prompt.fix {
                    if model.runningFix == fix {
                        InlineSpinner(label: "Fixing")
                    } else {
                        Button("Fix") {
                            model.requestFix(fix, title: "Fix \(prompt.app)", successTitle: fix.successTitle ?? "\(prompt.app) is fixed")
                        }
                        .buttonStyle(PillButtonStyle())
                        .disabled(model.runningFix != nil)
                        .help(fix.display)
                    }
                } else {
                    Chip(text: "No auto-fix", tint: .secondary).help("hush doesn't know a safe automatic fix for this prompt.")
                }
            }
        }
    }
}

private struct HealthSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionHeader(title: "Health") {
                if model.isCheckingHealth {
                    InlineSpinner(label: "Checking")
                } else {
                    Button { model.runDoctor() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(IconButtonStyle())
                        .padding(-4)
                        .help("Run the checks again")
                }
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        if let report = model.lastReport {
            VStack(spacing: 0) {
                if case .failed(let message) = model.doctor { failure(message).padding(6) }
                ForEach(Array(report.checks.enumerated()), id: \.element.id) { index, check in
                    if index > 0 { Divider().padding(.leading, 44).opacity(0.5) }
                    CheckRow(check: check)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            .opacity(model.isCheckingHealth ? 0.6 : 1)
            .animation(.easeOut(duration: 0.2), value: model.isCheckingHealth)
        } else if case .failed(let message) = model.doctor {
            failure(message)
        } else {
            skeleton
        }
    }

    private func failure(_ message: String) -> some View {
        Card(tint: Palette.fail, padding: 9) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.fail)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't run the health check").font(.system(size: 12, weight: .semibold))
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(message)
                }
                Spacer(minLength: 4)
                Button("Retry") { model.runDoctor() }.buttonStyle(PillButtonStyle(tint: Palette.fail, prominent: false))
            }
        }
    }

    private var skeleton: some View {
        VStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.08)).frame(width: 26, height: 26)
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)).frame(width: [110, 140, 96, 124][i], height: 9)
                    Spacer()
                    Capsule().fill(Color.primary.opacity(0.08)).frame(width: 44, height: 16)
                }
                .padding(.horizontal, 8).padding(.vertical, 7)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
        .accessibilityLabel("Checking health")
    }
}

private struct CheckRow: View {
    @EnvironmentObject var model: AppModel
    let check: HushCLI.DoctorCheck
    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                IconTile(symbol: check.symbol, tint: check.tint, size: 26)
                Text(check.shortTitle).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    .overlay(alignment: .trailing) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .opacity(hovering || expanded ? 1 : 0)
                            .offset(x: 13)
                    }
                Spacer(minLength: 16)
                check.chip
                fixControl
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() } }
            if expanded, let detail = check.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.leading, 44).padding(.trailing, 10).padding(.bottom, 8)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(hovering ? 0.05 : 0))
        )
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(check.detail ?? check.title)
    }

    @ViewBuilder private var fixControl: some View {
        if let fix = check.fixCommand {
            if model.runningFix == fix {
                InlineSpinner(label: "Fixing")
            } else {
                Button("Fix") {
                    model.requestFix(fix, title: check.shortTitle, successTitle: fix.successTitle ?? "\(check.shortTitle) is fixed")
                }
                .buttonStyle(PillButtonStyle())
                .disabled(model.runningFix != nil)
                .help(fix.display)
            }
        }
    }
}
