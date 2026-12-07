import SwiftUI

@MainActor
enum PreviewRenderer {
    static var outputDirectory: String? {
        let dir = ProcessInfo.processInfo.environment["HUSH_RENDER_PREVIEW"]
        return dir?.isEmpty == false ? dir : nil
    }

    static func run(into dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            for (name, model) in scenarios() {
                render(frame(MenuView().environmentObject(model), scheme: scheme, radius: 14),
                       scheme: scheme, to: "\(dir)/menu-\(name)-\(suffix).png")
            }
            render(frame(HelpView(), scheme: scheme, radius: 12), scheme: scheme, to: "\(dir)/help-\(suffix).png")
        }
    }

    private static func frame<V: View>(_ view: V, scheme: ColorScheme, radius: CGFloat) -> some View {
        view
            .environment(\.isPreviewRendering, true)
            .environment(\.colorScheme, scheme)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.1), lineWidth: 0.5))
            .padding(24)
            .background(scheme == .dark ? Color(white: 0.07) : Color(white: 0.84))
    }

    private static func render<V: View>(_ view: V, scheme: ColorScheme, to path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage else {
            FileHandle.standardError.write(Data("could not render \(path)\n".utf8))
            return
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        print(path)
    }

    private static func scenarios() -> [(String, AppModel)] {
        let now = Date()
        let chromeBuild = "/Users/dev/.cache/puppeteer/chrome/mac_arm-131.0.6778.85/chrome-mac-arm64/Google Chrome for Testing.app"
        let prompts = [
            CaughtPrompt(firstSeen: now.addingTimeInterval(-900), lastSeen: now.addingTimeInterval(-120), count: 4,
                         kind: .keychain, app: "Google Chrome for Testing",
                         wanted: "Read “Chromium Safe Storage” from your keychain", item: "Chromium Safe Storage",
                         path: chromeBuild, fix: FixCommand(args: ["fix", "chrome"])),
            CaughtPrompt(firstSeen: now.addingTimeInterval(-3000), lastSeen: now.addingTimeInterval(-2400),
                         kind: .gatekeeper, app: "ripgrep-helper", wanted: "Open an app downloaded from the internet",
                         path: "/Users/dev/Downloads/ripgrep-helper.app",
                         fix: FixCommand(args: ["unquarantine", "/Users/dev/Downloads/ripgrep-helper.app"])),
            CaughtPrompt(firstSeen: now.addingTimeInterval(-11_000), lastSeen: now.addingTimeInterval(-10_800), count: 2,
                         kind: .privacy, app: "my-cli", wanted: "Wants to access files in your Documents folder",
                         path: "/Users/dev/code/my-cli/target/debug/my-cli", fix: nil, resolved: true)
        ]
        let checks = [
            HushCLI.DoctorCheck(id: "chrome-safe-storage", title: "Chromium Safe Storage keychain item", status: "problem",
                                detail: "1 of 2 installed Chrome for Testing builds will trigger a keychain prompt: 131.0.6778.85 (puppeteer). Best fix: launch them with --use-mock-keychain (see Chrome for Testing launchers). Otherwise hush fix chrome adds just these builds to the item's access list.",
                                fix: "hush fix chrome"),
            HushCLI.DoctorCheck(id: "chrome-stable-safe-storage", title: "Chrome Safe Storage keychain item", status: "info",
                                detail: "Belongs to regular Google Chrome. It is Developer ID signed, so updates keep access; hush leaves it alone.", fix: nil),
            HushCLI.DoctorCheck(id: "chrome-mock-keychain", title: "Chrome for Testing launchers", status: "info",
                                detail: "No Chrome for Testing process is using the real keychain right now.", fix: nil),
            HushCLI.DoctorCheck(id: "chrome-for-testing-builds", title: "Chrome for Testing installs", status: "info",
                                detail: "131.0.6778.85 (puppeteer), 130.0.6723.58 (playwright)", fix: nil),
            HushCLI.DoctorCheck(id: "signing-identity", title: "Local code-signing identity", status: "ok",
                                detail: "\"Hush Local Signing\" exists and is trusted for code signing.", fix: nil),
            HushCLI.DoctorCheck(id: "cargo-runner", title: "Cargo runner", status: "problem",
                                detail: "The cargo runner is not configured for aarch64-apple-darwin, so cargo run and cargo test produce ad-hoc signed binaries.",
                                fix: "hush cargo install-runner")
        ]
        let report = HushCLI.DoctorReport(version: Hush.version, checks: checks)

        let main = AppModel()
        main.loadPreview(prompts: prompts, report: report, doctor: .loaded(report),
                         banner: Banner(level: .success, title: "“ripgrep-helper” is no longer quarantined", detail: "Removed com.apple.quarantine from 1 item."),
                         axTrusted: true, logAvailable: true)

        let quietChecks = checks.map {
            HushCLI.DoctorCheck(id: $0.id, title: $0.title, status: $0.status == "problem" ? "ok" : $0.status, detail: $0.detail, fix: nil)
        }
        let quietReport = HushCLI.DoctorReport(version: Hush.version, checks: quietChecks)
        let quiet = AppModel()
        quiet.loadPreview(prompts: [], report: quietReport, doctor: .loaded(quietReport), banner: nil, axTrusted: true, logAvailable: true)

        let degraded = AppModel()
        degraded.loadPreview(prompts: Array(prompts.prefix(1)), report: nil, doctor: .running,
                             banner: Banner(level: .warning, title: "hush reported success, but the check still fails",
                                            detail: "1 of 2 installed Chrome for Testing builds will trigger a keychain prompt."),
                             axTrusted: false, logAvailable: false, runningFix: FixCommand(args: ["fix", "chrome"]))

        return [("main", main), ("quiet", quiet), ("degraded", degraded)]
    }
}
