import AppKit
import ServiceManagement
import UserNotifications

struct PendingFix: Identifiable {
    let id = UUID()
    let title: String
    let successTitle: String
    let command: FixCommand
}

struct Banner: Identifiable {
    enum Level { case success, warning, failure }
    let id = UUID()
    let level: Level
    let title: String
    var detail: String? = nil
}

enum DoctorState {
    case idle, running
    case loaded(HushCLI.DoctorReport)
    case failed(String)
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var prompts: [CaughtPrompt] = HistoryStore.load()
    @Published private(set) var doctor: DoctorState = .idle
    @Published private(set) var lastReport: HushCLI.DoctorReport?
    @Published private(set) var axTrusted = DialogReader.isTrusted
    @Published private(set) var logAvailable = true
    @Published private(set) var runningFix: FixCommand?
    @Published var passwordRequest: PendingFix?
    @Published var banner: Banner?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    private let catcher = PromptCatcher()
    private var trustTimer: Timer?
    private let canNotify = Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")

    var unresolvedCount: Int { prompts.filter { !$0.resolved }.count }

    func start() {
        catcher.onPrompt = { [weak self] in self?.record($0) }
        catcher.log.onAvailabilityChange = { [weak self] in self?.logAvailable = $0 }
        catcher.start()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus() }
        }
        if canNotify {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        }
        runDoctor()
    }

    func stop() { catcher.stop() }

    func refreshStatus() {
        axTrusted = DialogReader.isTrusted
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func requestAccessibility() {
        DialogReader.requestTrust()
    }

    private func record(_ prompt: CaughtPrompt) {
        if let i = prompts.firstIndex(where: { $0.isSameSource(as: prompt) && prompt.firstSeen.timeIntervalSince($0.lastSeen) < 600 }) {
            var existing = prompts.remove(at: i)
            existing.lastSeen = prompt.firstSeen
            existing.count += 1
            existing.resolved = false
            existing.fix = prompt.fix ?? existing.fix
            prompts.insert(existing, at: 0)
        } else {
            prompts.insert(prompt, at: 0)
            notify(prompt)
        }
        persist()
    }

    func dismiss(_ prompt: CaughtPrompt) {
        guard let i = prompts.firstIndex(where: { $0.id == prompt.id }) else { return }
        prompts[i].resolved = true
        persist()
    }

    func clearHistory() {
        prompts.removeAll()
        persist()
    }

    private func persist() {
        if prompts.count > HistoryStore.limit { prompts.removeLast(prompts.count - HistoryStore.limit) }
        HistoryStore.save(prompts)
    }

    private func notify(_ prompt: CaughtPrompt) {
        guard canNotify, prompt.fix != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Caught a prompt from \(prompt.app)"
        content.body = "\(prompt.wanted). Open hush to fix it permanently."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: prompt.id.uuidString, content: content, trigger: nil))
    }

    func runDoctor() {
        if case .running = doctor { return }
        Task { await refreshDoctor() }
    }

    private func refreshDoctor() async {
        doctor = .running
        do {
            let report = try await HushCLI.doctor()
            lastReport = report
            doctor = .loaded(report)
        } catch {
            doctor = .failed(error.localizedDescription)
        }
    }

    var isCheckingHealth: Bool {
        if case .running = doctor { return true }
        return false
    }

    var problemChecks: [HushCLI.DoctorCheck] { lastReport?.checks.filter { $0.state == .problem } ?? [] }

    var openPrompts: [CaughtPrompt] { prompts.filter { !$0.resolved && $0.fix != nil } }

    var thingsToFix: Int { problemChecks.count + openPrompts.count }

    var oneClickFixes: Int { problemChecks.filter { $0.fixCommand != nil }.count + openPrompts.count }

    var promptsCaught: Int { prompts.reduce(0) { $0 + $1.count } }

    func loadPreview(prompts: [CaughtPrompt], report: HushCLI.DoctorReport?, doctor: DoctorState,
                     banner: Banner?, axTrusted: Bool, logAvailable: Bool, runningFix: FixCommand? = nil) {
        self.prompts = prompts
        lastReport = report
        self.doctor = doctor
        self.banner = banner
        self.axTrusted = axTrusted
        self.logAvailable = logAvailable
        self.runningFix = runningFix
    }

    func requestFix(_ command: FixCommand, title: String, successTitle: String) {
        if command.needsPassword {
            passwordRequest = PendingFix(title: title, successTitle: successTitle, command: command)
        } else {
            runFix(command, password: nil, successTitle: successTitle)
        }
    }

    func runFix(_ command: FixCommand, password: String?, successTitle: String) {
        passwordRequest = nil
        runningFix = command
        Task {
            let result: HushCLI.FixResult
            do { result = try await HushCLI.fix(command, password: password) } catch {
                result = HushCLI.FixResult(id: nil, ok: false, message: error.localizedDescription)
            }
            await refreshDoctor()
            runningFix = nil
            let message = result.message.flatMap { $0.isEmpty ? nil : $0 }
            guard result.ok else {
                banner = Banner(level: .failure, title: "The fix did not succeed", detail: message)
                return
            }
            if let check = targetedCheck(command), check.status == "problem" {
                banner = Banner(level: .warning, title: "hush reported success, but the check still fails",
                                detail: check.detail ?? check.title)
                return
            }
            banner = Banner(level: .success, title: successTitle, detail: message)
            for i in prompts.indices where prompts[i].fix?.coreArgs == command.coreArgs { prompts[i].resolved = true }
            persist()
        }
    }

    private func targetedCheck(_ command: FixCommand) -> HushCLI.DoctorCheck? {
        guard case .loaded(let report) = doctor else { return nil }
        return report.checks.first { check in
            check.fix.flatMap(FixCommand.init(commandLine:))?.coreArgs == command.coreArgs
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            banner = Banner(level: .failure, title: "Could not change the login item", detail: error.localizedDescription)
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refreshStatus()
    }
}
