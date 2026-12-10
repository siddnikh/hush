import SwiftUI

@MainActor
enum HelpWindow {
    private static var window: NSWindow?

    static func show() {
        let w = window ?? make()
        window = w
        if !w.isVisible { w.center() }
        // HushBar runs as an accessory app, so the window only comes forward once the app itself is activated.
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }

    private static func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
                         styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "hush help"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: HelpView(onClose: { w.close() }))
        return w
    }
}

struct HelpView: View {
    var onClose: () -> Void = {}
    @Environment(\.isPreviewRendering) private var preview

    var body: some View {
        VStack(spacing: 0) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    statusSection
                    promptSection
                    checkSection
                    fixSection
                    goodToKnow
                }
                .padding(.horizontal, 26)
                .padding(.top, 34)
                .padding(.bottom, 20)
            }
            Divider().opacity(0.6)
            HStack {
                Text("Checking is read-only. Nothing changes until you press Fix.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Got it", action: onClose)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 12)
        }
        .frame(width: 480)
        .frame(minHeight: preview ? nil : 400, idealHeight: preview ? nil : 640)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var hero: some View {
        HStack(spacing: 14) {
            AppMark(size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("How hush works").font(.system(size: 20, weight: .bold, design: .rounded))
                Text("It stops keychain, Gatekeeper and privacy prompts at the source, so they don't come back.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusSection: some View {
        HelpSection(title: "Status chips", symbol: "circle.lefthalf.filled") {
            HelpRow(lead: AnyView(WatchingChip()), text: "hush is watching for prompt windows and reading the system log.")
            HelpRow(lead: AnyView(Chip(text: "Windows only", symbol: "exclamationmark.triangle.fill", tint: Palette.warn)),
                    text: "The system log needs an admin account. hush still sees prompts but can't always tell which program asked.")
            HelpRow(lead: AnyView(Chip(text: "No Accessibility", symbol: "eye.slash", tint: Palette.warn)),
                    text: "hush can tell a prompt appeared, but not which app or item it was about. Grant access to fix.")
            HelpRow(lead: AnyView(Chip(text: "OK", symbol: "checkmark", tint: Palette.ok)), text: "This check is healthy.")
            HelpRow(lead: AnyView(Chip(text: "Needs fix", symbol: "exclamationmark", tint: Palette.warn)),
                    text: "Something will cause prompts. A Fix button is right next to it.")
            HelpRow(lead: AnyView(Chip(text: "Attention", symbol: "exclamationmark", tint: Palette.warn)),
                    text: "Something will cause prompts, but you fix it yourself. Click the row for how.")
            HelpRow(lead: AnyView(Chip(text: "Info", tint: Palette.info)), text: "Just for your information. Nothing to do.")
        }
    }

    private var promptSection: some View {
        HelpSection(title: "Prompt kinds", symbol: "bell.badge") {
            HelpRow(lead: AnyView(Chip(text: "Keychain", tint: PromptKind.keychain.tint)),
                    text: "An app asked to read a saved password or key.")
            HelpRow(lead: AnyView(Chip(text: "Gatekeeper", tint: PromptKind.gatekeeper.tint)),
                    text: "macOS asked before opening something downloaded.")
            HelpRow(lead: AnyView(Chip(text: "Privacy", tint: PromptKind.privacy.tint)),
                    text: "An app asked for files, camera, screen or similar.")
            HelpRow(lead: AnyView(Chip(text: "Admin", tint: PromptKind.authorization.tint)),
                    text: "Something asked for an admin password. No automatic fix.")
            HelpRow(lead: AnyView(Chip(text: "×3", tint: .secondary)), text: "How many times the same prompt came back.")
        }
    }

    private var checkSection: some View {
        HelpSection(title: "Health checks", symbol: "stethoscope") {
            ForEach(CheckStyle.all, id: \.id) { entry in
                HStack(alignment: .top, spacing: 11) {
                    IconTile(symbol: entry.style.symbol, tint: entry.style.tint, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.style.title).font(.system(size: 12, weight: .semibold))
                        Text(entry.style.explainer).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var fixSection: some View {
        HelpSection(title: "What each fix changes", symbol: "wand.and.stars") {
            FixRow(name: "Test browser key", sensitive: "Keychain access",
                   text: "Adds just your installed Chrome for Testing builds to the cookie key's allowed apps. Asks for your login password once; never stored.")
            FixRow(name: "Keychain prompt", sensitive: "Keychain access",
                   text: "Same idea for one keychain item and the one app build that asked for it.")
            FixRow(name: "Signing identity", sensitive: "Adds a certificate",
                   text: "Creates a \"Hush Local Signing\" certificate in your login keychain, trusted only for code signing.")
            FixRow(name: "Gatekeeper prompt", sensitive: "Skips Gatekeeper",
                   text: "Removes the download quarantine flag from that one app, so macOS stops asking before it opens.")
            FixRow(name: "Privacy prompt", sensitive: "Re-signs the app",
                   text: "Re-signs that one app with your local identity so macOS remembers what you allowed.")
            FixRow(name: "Cargo runner", sensitive: nil,
                   text: "Adds a runner line to ~/.cargo/config.toml so cargo run and cargo test sign their builds.")
        }
    }

    private var goodToKnow: some View {
        HelpSection(title: "Good to know", symbol: "lightbulb") {
            NoteRow(symbol: "macwindow", tint: .secondary,
                    text: "A macOS dialog that's already on screen can't be hidden. hush prevents the next ones.")
            NoteRow(symbol: "exclamationmark.triangle.fill", tint: Palette.warn,
                    text: "On macOS 26.4 and later, apps can no longer add programs to a keychain item's access list, so the keychain fixes only work on earlier versions (tested on macOS 14 and 15). The best fix there is launching test browsers with \u{2011}\u{2011}use\u{2011}mock\u{2011}keychain.",
                    badge: Self.isNewKeychainRules ? "Applies to this Mac" : nil)
        }
    }

    private static var isNewKeychainRules: Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.majorVersion > 26 || (v.majorVersion == 26 && v.minorVersion >= 4)
    }
}

private struct HelpSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(title).font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }
}

private struct HelpRow: View {
    let lead: AnyView
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            lead.frame(width: 118, alignment: .leading)
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FixRow: View {
    let name: String
    let sensitive: String?
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 12, weight: .semibold))
                if let sensitive {
                    Chip(text: sensitive, symbol: "lock.fill", tint: Palette.warn)
                } else {
                    Chip(text: "Low risk", tint: Palette.ok)
                }
            }
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NoteRow: View {
    let symbol: String
    let tint: Color
    let text: String
    var badge: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).frame(width: 16)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let badge { Chip(text: badge, tint: Palette.warn) }
            }
        }
    }
}
