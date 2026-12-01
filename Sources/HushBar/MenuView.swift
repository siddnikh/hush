import SwiftUI

struct MenuView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !model.axTrusted { accessibilityCallout }
            if let request = model.passwordRequest { PasswordCard(request: request) }
            if let banner = model.banner { bannerView(banner) }
            Divider()
            PromptsSection()
            Divider()
            HealthSection()
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { model.refreshStatus() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("hush").font(.headline)
            Text(Hush.version).font(.caption).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(model.logAvailable ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(model.logAvailable ? "Watching" : "Watching windows only")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .help(model.logAvailable
                  ? "Watching system prompt windows and the system log."
                  : "The system log stream is unavailable (it needs an admin account), so requesting binaries cannot be identified.")
        }
    }

    private var accessibilityCallout: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Allow Accessibility access", systemImage: "eye.trianglebadge.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text("Without it, hush can tell that a prompt appeared but not which keychain item or app it was about.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Grant Access…") { model.requestAccessibility() }.controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private func bannerView(_ banner: Banner) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: bannerIcon(banner.level)).foregroundStyle(bannerColor(banner.level))
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                if let detail = banner.detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button { model.banner = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).font(.caption)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func bannerIcon(_ level: Banner.Level) -> String {
        switch level {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }

    private func bannerColor(_ level: Banner.Level) -> Color {
        switch level {
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
            HStack {
                Spacer()
                Button("Quit hush") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
    }
}

private struct PasswordCard: View {
    @EnvironmentObject var model: AppModel
    let request: PendingFix
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(request.title).font(.subheadline.weight(.semibold))
            Text("This fix adds only the specific app builds to one keychain item's access list. macOS requires your login keychain password (usually your Mac login password) to change it. It is passed to hush once and never stored.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Login keychain password", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit(run)
            HStack {
                Text(request.command.display).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel") { password = ""; model.passwordRequest = nil }
                Button("Run Fix", action: run).keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent prompts").font(.subheadline.weight(.semibold))
                Spacer()
                if !model.prompts.isEmpty {
                    Button("Clear") { model.clearHistory() }.buttonStyle(.borderless).font(.caption)
                }
            }
            if model.prompts.isEmpty {
                Text("No prompts caught yet. When a keychain, Gatekeeper or privacy prompt appears, it will show up here.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.prompts) { PromptRow(prompt: $0) }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
    }
}

private struct PromptRow: View {
    @EnvironmentObject var model: AppModel
    let prompt: CaughtPrompt

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: prompt.kind.symbol)
                .foregroundStyle(prompt.resolved ? Color.secondary : Color.orange)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(prompt.app).font(.callout.weight(.medium)).lineLimit(1)
                    if prompt.count > 1 {
                        Text("×\(prompt.count)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(prompt.lastSeen.formatted(.relative(presentation: .named)))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(prompt.wanted).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .help(prompt.path ?? prompt.wanted)
                actions.padding(.top, 2)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(prompt.resolved ? 0.02 : 0.05)))
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if prompt.resolved {
                Label(prompt.fix == nil ? "Dismissed" : "Resolved", systemImage: "checkmark")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let fix = prompt.fix {
                if model.runningFix == fix {
                    ProgressView().controlSize(.small)
                    Text("Fixing…").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Fix permanently") { model.requestFix(fix, title: "Fix \(prompt.app)", successTitle: fix.successTitle ?? "\(prompt.app) is fixed") }
                        .controlSize(.small)
                        .disabled(model.runningFix != nil)
                        .help(fix.display)
                }
            } else {
                Text("No automatic fix known").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
            if !prompt.resolved {
                Button("Dismiss") { model.dismiss(prompt) }.buttonStyle(.borderless).font(.caption)
            }
        }
    }
}

private struct HealthSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Health").font(.subheadline.weight(.semibold))
                Spacer()
                if case .running = model.doctor { ProgressView().controlSize(.small) }
                Button("Run doctor again") { model.runDoctor() }
                    .buttonStyle(.borderless).font(.caption)
                    .disabled({ if case .running = model.doctor { return true }; return false }())
            }
            switch model.doctor {
            case .idle, .running:
                Text("Checking…").font(.caption).foregroundStyle(.secondary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .loaded(let report):
                ForEach(report.checks) { CheckRow(check: $0) }
            }
        }
    }
}

private struct CheckRow: View {
    @EnvironmentObject var model: AppModel
    let check: HushCLI.DoctorCheck

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).font(.caption.weight(.medium))
                if let detail = check.detail, !detail.isEmpty {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if check.status == "problem", let line = check.fix, let fix = FixCommand(commandLine: line) {
                if model.runningFix == fix {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Fix") { model.requestFix(fix, title: check.title, successTitle: fix.successTitle ?? "\(check.title): fixed") }
                        .controlSize(.small)
                        .disabled(model.runningFix != nil)
                        .help(fix.display)
                }
            }
        }
    }

    private var icon: String {
        switch check.status {
        case "ok": return "checkmark.circle.fill"
        case "problem": return "exclamationmark.circle.fill"
        default: return "info.circle"
        }
    }

    private var color: Color {
        switch check.status {
        case "ok": return .green
        case "problem": return .orange
        default: return .secondary
        }
    }
}
