import AppKit
import ApplicationServices

struct LogHint {
    let kind: PromptKind
    let path: String?
    let date: Date
}

struct DialogWindow {
    let number: Int
    let owner: String
    let pid: pid_t
    let frame: CGRect
}

final class PromptCatcher {
    static let owners: Set<String> = ["SecurityAgent", "CoreServicesUIAgent", "UserNotificationCenter"]

    var onPrompt: ((CaughtPrompt) -> Void)?
    let log = LogWatcher()
    private let queue = DispatchQueue(label: "hush.catcher", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var present: Set<Int> = []

    func start() {
        log.start()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        log.stop()
    }

    private func poll() {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        var now = Set<Int>()
        for w in info {
            guard let owner = w[kCGWindowOwnerName as String] as? String, Self.owners.contains(owner),
                  let number = w[kCGWindowNumber as String] as? Int,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) }),
                  bounds.width >= 150, bounds.height >= 80,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            now.insert(number)
            if !present.contains(number) {
                let window = DialogWindow(number: number, owner: owner, pid: pid, frame: bounds)
                // Dialog contents and the matching log line both arrive a beat after the window does.
                queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.inspect(window, seenAt: Date()) }
            }
        }
        present = now
    }

    private func inspect(_ window: DialogWindow, seenAt: Date) {
        let texts = DialogReader.texts(pid: window.pid, frame: window.frame)
        let hints = log.hints(since: seenAt.addingTimeInterval(-8))
        guard let prompt = PromptClassifier.classify(owner: window.owner, texts: texts, hints: hints, at: seenAt) else { return }
        DispatchQueue.main.async { [weak self] in self?.onPrompt?(prompt) }
    }
}

enum DialogReader {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func texts(pid: pid_t, frame: CGRect) -> [String] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        // SecurityAgent sometimes reports an empty AXWindows list while its dialog is up; the focused window still resolves.
        var candidates = elements(app, kAXWindowsAttribute)
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let w = element(app, attr) { candidates.append(w) }
        }
        let window = candidates.first { el in
            guard let f = frameOf(el) else { return false }
            return abs(f.minX - frame.minX) < 4 && abs(f.minY - frame.minY) < 4
        } ?? candidates.first
        guard let window else { return [] }
        var out: [String] = []
        collect(window, into: &out, depth: 0)
        return out
    }

    private static func collect(_ el: AXUIElement, into out: inout [String], depth: Int) {
        guard depth < 8 else { return }
        if string(el, kAXRoleAttribute) == kAXStaticTextRole as String,
           let v = string(el, kAXValueAttribute), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append(v)
        }
        for child in elements(el, kAXChildrenAttribute) { collect(child, into: &out, depth: depth + 1) }
    }

    private static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? { value(el, attr) as? String }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func elements(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        guard let arr = value(el, attr) as? [AnyObject] else { return [] }
        return arr.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    private static func frameOf(_ el: AXUIElement) -> CGRect? {
        guard let pv = value(el, kAXPositionAttribute), CFGetTypeID(pv) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &point) else { return nil }
        return CGRect(origin: point, size: .zero)
    }
}

final class LogWatcher {
    private static let predicate = """
    (subsystem == "com.apple.securityd" AND eventMessage BEGINSWITH "displaying keychain prompt for ") \
    OR (process == "syspolicyd" AND eventMessage CONTAINS " path=/") \
    OR (process == "tccd" AND eventMessage BEGINSWITH "AUTHREQ_PROMPTING")
    """

    var onAvailabilityChange: ((Bool) -> Void)?
    private let lock = NSLock()
    private var hintBuffer: [LogHint] = []
    private var process: Process?
    private var buffer = Data()
    private var stopped = false
    private var startedAt = Date()

    func start() {
        stopped = false
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "ndjson", "--predicate", Self.predicate]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            self?.consume(data)
        }
        p.terminationHandler = { [weak self] _ in
            guard let self, !self.stopped else { return }
            // `log stream` exits at once for non-admin users; only restart a stream that was actually working.
            let healthy = Date().timeIntervalSince(self.startedAt) > 30
            DispatchQueue.main.async { self.onAvailabilityChange?(false) }
            if healthy { DispatchQueue.global().asyncAfter(deadline: .now() + 5) { self.start() } }
        }
        do {
            startedAt = Date()
            try p.run()
            process = p
            DispatchQueue.main.async { self.onAvailabilityChange?(true) }
        } catch {
            DispatchQueue.main.async { self.onAvailabilityChange?(false) }
        }
    }

    func stop() {
        stopped = true
        process?.terminate()
    }

    func hints(since: Date) -> [LogHint] {
        lock.lock(); defer { lock.unlock() }
        return hintBuffer.filter { $0.date >= since }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let message = obj["eventMessage"] as? String,
                  let hint = Self.parse(message) else { continue }
            lock.lock()
            hintBuffer.append(hint)
            hintBuffer.removeAll { $0.date < Date().addingTimeInterval(-120) }
            lock.unlock()
        }
    }

    static func parse(_ message: String, now: Date = Date()) -> LogHint? {
        if message.hasPrefix("displaying keychain prompt for "),
           let re = try? NSRegularExpression(pattern: "^displaying keychain prompt for (.+)\\((\\d+)\\)$"),
           let m = re.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
           let r = Range(m.range(at: 1), in: message) {
            return LogHint(kind: .keychain, path: String(message[r]), date: now)
        }
        if message.hasPrefix("AUTHREQ_PROMPTING"),
           let re = try? NSRegularExpression(pattern: "(?:subject=|Sub:\\{)([^,}]+)"),
           let m = re.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
           let r = Range(m.range(at: 1), in: message) {
            let subject = message[r].trimmingCharacters(in: .whitespaces)
            let path = subject.hasPrefix("/") ? subject : NSWorkspace.shared.urlForApplication(withBundleIdentifier: subject)?.path
            return LogHint(kind: .privacy, path: path, date: now)
        }
        if let r = message.range(of: " path=/") {
            let path = String(message[message.index(before: r.upperBound)...]).trimmingCharacters(in: .whitespaces)
            return LogHint(kind: .gatekeeper, path: path, date: now)
        }
        return nil
    }
}
