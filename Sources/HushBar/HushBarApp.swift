import SwiftUI

@main
struct HushBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            if model.unresolvedCount > 0 {
                Image(systemName: "bell.badge")
                Text("\(model.unresolvedCount)")
            } else {
                Image(systemName: "bell.slash")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = PreviewRenderer.outputDirectory {
            MainActor.assumeIsolated { PreviewRenderer.run(into: dir) }
            exit(0)
        }
        // Writing a password to a CLI that already exited would otherwise kill the app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        // Route SIGTERM through a normal quit so the `log stream` child is stopped instead of orphaned.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termSource = source
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated { AppModel.shared.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.stop() }
    }
}
