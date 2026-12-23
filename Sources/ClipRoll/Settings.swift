import SwiftUI
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable {
    case history = "History", ignored = "Ignored Apps", about = "About"

    var symbol: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .ignored: "eye.slash"
        case .about: "info.circle"
        }
    }
}

struct ApplicationInfo: Identifiable, Sendable {
    let id: String
    let name: String
    let url: URL?

    static func application(at url: URL) -> Self? {
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier, !id.isEmpty, id != Bundle.main.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?.visibleAppName
            ?? url.deletingPathExtension().lastPathComponent.visibleAppName
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?.visibleAppName
            ?? id
        return Self(id: id, name: name, url: url)
    }

    static func installed(in directories: [URL], running: [URL]) -> [Self] {
        var urls = running
        for directory in directories {
            let entries = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            )
            urls.append(contentsOf: entries ?? [])
        }
        return urls.compactMap(application(at:))
    }
}

@Observable @MainActor
final class SettingsModel {
    let clipboard: Clipboard
    let hasShortcut: Bool
    var page: SettingsPage { didSet { direction = 0 } }
    private(set) var direction: CGFloat = 0

    func choosePage(_ next: SettingsPage, fromPointer: Bool) {
        let order = SettingsPage.allCases
        guard next != page, let from = order.firstIndex(of: page), let to = order.firstIndex(of: next) else { return }
        page = next
        if fromPointer { direction = to > from ? 1 : -1 }
    }
    var draft: HistoryLimits
    var query = ""
    var applications: [ApplicationInfo] = []
    var loaded = false
    var appError: String?
    var confirmDiscard = false
    var focusRequest = 0
    var hasChanges: Bool { draft != clipboard.history.limits }
    var removals: Int { hasChanges ? clipboard.history.removalCount(for: draft) : 0 }

    func save() {
        guard hasChanges else { return }
        clipboard.apply(draft)
    }

    init(clipboard: Clipboard, page: SettingsPage, hasShortcut: Bool) {
        self.clipboard = clipboard
        self.page = page
        self.hasShortcut = hasShortcut
        draft = clipboard.history.limits
    }

    var matches: [ApplicationInfo] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return applications }
        return applications.filter { $0.name.localizedStandardContains(text) || $0.id.localizedStandardContains(text) }
    }

    func loadApplications() async {
        guard !loaded else { return }
        let files = FileManager.default
        var directories = files.urls(for: .applicationDirectory, in: [.systemDomainMask, .localDomainMask, .userDomainMask])
        directories.append(URL(fileURLWithPath: "/System/Applications"))
        directories += directories.map { $0.appendingPathComponent("Utilities") }
        directories += ["/System/Library/CoreServices", "/System/Library/CoreServices/Applications"].map { URL(fileURLWithPath: $0) }
        directories = Array(Set(directories))
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleURL)
        let saved = clipboard.ignoredApps.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        let entries = await Task.detached(priority: .userInitiated) { [directories] in
            ApplicationInfo.installed(in: directories, running: saved + running)
        }.value
        guard !Task.isCancelled else { return }
        merge(entries)
        loaded = true
    }

    func merge(_ entries: [ApplicationInfo]) {
        var indexed = Dictionary((entries + applications).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Keep exclusions removable even if the app is no longer installed.
        for id in clipboard.ignoredApps where indexed[id] == nil {
            indexed[id] = ApplicationInfo(id: id, name: id, url: nil)
        }
        applications = indexed.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK else { return }
        let chosen = panel.urls.compactMap(ApplicationInfo.application(at:))
        appError = chosen.count == panel.urls.count ? nil : "Choose an app with a bundle identifier other than ClipRoll."
        for app in chosen { clipboard.setIgnored(app.id, ignored: true) }
        merge(chosen)
        query = chosen.count == 1 ? chosen[0].name : ""
    }
}
