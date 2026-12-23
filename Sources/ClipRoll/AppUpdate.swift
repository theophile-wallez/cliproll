import AppKit

// The installed binary runs this command after a verified bundle swap. The old process
// decides whether to quit; the installer never signals or force-quits an application.
@MainActor final class AppUpdate: NSObject {
    private static let request = Notification.Name("local.cliproll.ClipboardManager.activateUpdate")
    private static let timeout: TimeInterval = 15
    private let executable = Bundle.main.executableURL
    private let initialFile = AppUpdate.fileNumber(Bundle.main.executableURL)
    private var preparing = false
    private let ready: @MainActor () async -> Bool

    init(ready: @escaping @MainActor () async -> Bool) {
        self.ready = ready
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(activate(_:)),
            name: Self.request, object: String(getpid()), suspensionBehavior: .deliverImmediately)
    }

    private static func fileNumber(_ url: URL?) -> UInt64? {
        guard let url, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    @objc private func activate(_ note: Notification) {
        guard !preparing, let initialFile, let installed = Self.fileNumber(executable), installed != initialFile,
              let expected = note.userInfo?["file"] as? String, expected == String(installed),
              let deadline = note.userInfo?["deadline"] as? Double,
              deadline > Date.timeIntervalSinceReferenceDate,
              deadline <= Date.timeIntervalSinceReferenceDate + Self.timeout else { return }
        preparing = true
        Task {
            defer { preparing = false }
            guard await ready(), Self.fileNumber(executable) == installed,
                  Date.timeIntervalSinceReferenceDate < deadline else { return }
            NSApp.terminate(nil)
        }
    }

    // Keep the calling process independent of the UI and pasteboard. Never start a second
    // writer if the original is still alive, unresponsive, or too old for the handshake.
    static func activateInstalledBuild() -> Int32 {
        guard let id = Bundle.main.bundleIdentifier, let file = fileNumber(Bundle.main.executableURL) else { return 1 }
        let url = Bundle.main.bundleURL.standardizedFileURL
        func instances() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).filter {
                $0.processIdentifier != getpid() && !$0.isTerminated && $0.bundleURL?.standardizedFileURL == url
            }
        }
        let apps = instances()
        guard let old = apps.first else { print("No running copy to restart."); return 0 }
        guard apps.count == 1 else { print("Multiple sessions found; restart deferred."); return 0 }
        let deadline = Date().addingTimeInterval(timeout)
        DistributedNotificationCenter.default().postNotificationName(request, object: String(old.processIdentifier),
            userInfo: ["file": String(file), "deadline": deadline.timeIntervalSinceReferenceDate], deliverImmediately: true)
        while !old.isTerminated && Date() < deadline.addingTimeInterval(3) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard old.isTerminated else {
            print("Installed, but restart deferred to protect the running session. Check for memory-only clips, a paused session, pending edits, a paste queue or a storage error.")
            return 0
        }
        guard instances().isEmpty else { print("ClipRoll already reopened."); return 0 }
        let launch = Process()
        launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launch.arguments = ["-g", url.path]
        do { try launch.run() } catch { print("Could not reopen ClipRoll: \(error)"); return 1 }
        launch.waitUntilExit()
        let end = Date().addingTimeInterval(10)
        while instances().isEmpty && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        guard launch.terminationStatus == 0, let new = instances().first, new.processIdentifier != old.processIdentifier else {
            print("Could not verify that ClipRoll reopened."); return 1
        }
        print("Activated the update (PID \(old.processIdentifier) → \(new.processIdentifier)).")
        return 0
    }
}
