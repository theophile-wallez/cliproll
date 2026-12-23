import AppKit
import Observation
import Synchronization
import UniformTypeIdentifiers

struct HistoryLimits: Equatable {
    static let counts = [25, 50, 100, 250, 500, 1_000]
    static let sizes = [64, 128, 256, 512]
    static let lifetimes = [15, 60, 360, 1_440, 10_080, 43_200, 0]
    var count = 250
    var minutes = 1_440
    var mebibytes = 128
    var persistent = true
    var budget: Int { mebibytes * 1_048_576 }
    var lifetime: TimeInterval? { minutes == 0 ? nil : Double(minutes) * 60 }

    static func load(from defaults: UserDefaults?) -> Self {
        var limits = Self()
        let saved = defaults?.dictionary(forKey: "historyLimits") ?? [:]
        if let n = saved["count"] as? Int, counts.contains(n) { limits.count = n }
        if let n = saved["minutes"] as? Int, lifetimes.contains(n) { limits.minutes = n }
        if let n = saved["mebibytes"] as? Int, sizes.contains(n) { limits.mebibytes = n }
        if let value = saved["persistent"] {
            limits.persistent = value as? Int == 1
        } else if defaults?.bool(forKey: "historyEnabled") == true {
            // Older welcome screens promised pins-only storage unless enabled.
            limits.persistent = false
        }
        return limits
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(["count": count, "minutes": minutes, "mebibytes": mebibytes, "persistent": persistent ? 1 : 0], forKey: "historyLimits")
    }
}

struct History {
    private(set) var clips: [Clip] = []
    private(set) var limits: HistoryLimits
    private(set) var bytes = 0
    private(set) var nextExpiry: Date?

    init(limits: HistoryLimits = HistoryLimits()) { self.limits = limits }

    var pins: [Clip] { clips.filter(\.pinned) }
    var saved: [Clip] { limits.persistent ? clips : pins }

    mutating func restoreSaved(_ items: [Clip], now: Date) {
        clips = limits.persistent ? items : items.filter(\.pinned)
        prune(now: now)
    }

    // Preserve the current session (including memory-only copies), reuse its
    // metadata for duplicates, and never drop an existing pin to make room.
    mutating func mergePrevious(_ previous: [Clip], now: Date) -> Bool {
        var merged = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for old in previous where old.pinned || limits.persistent {
            var item = merged[old.id] ?? old
            if old.pinned { item.pinned = true }
            if let text = old.recognizedText, item.recognizedText == nil || item.recognitionFailed {
                item.recognizedText = text
                item.recognitionFailed = false
            }
            merged[item.id] = item
        }
        let pins = merged.values.filter(\.pinned)
        guard pins.count <= 100, pins.reduce(0, { $0 + $1.cost }) <= 128 * 1_048_576 else { return false }
        clips = merged.values.sorted { $0.date > $1.date }
        prune(now: now)
        return true
    }

    mutating func insert(_ clip: Clip, now: Date = Date()) {
        guard clip.cost <= limits.budget else { return }
        var item = clip
        if let index = clips.firstIndex(where: { $0.id == clip.id }) {
            let previous = clips.remove(at: index)
            item.pinned = previous.pinned
            item.recognizedText = previous.recognizedText
            item.recognitionFailed = previous.recognitionFailed
        }
        clips.insert(item, at: 0)
        prune(now: now)
    }

    mutating func pin(_ id: Clip.ID, enabled: Bool, now: Date = Date()) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        var item = clips.remove(at: index)
        item.pinned = enabled
        item.date = now
        clips.insert(item, at: 0)
        prune(now: now)
    }

    mutating func indexText(_ text: String?, for id: Clip.ID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[i].recognizedText = text ?? ""
        clips[i].recognitionFailed = text == nil
    }

    mutating func apply(_ limits: HistoryLimits, now: Date) {
        self.limits = limits
        prune(now: now)
    }

    func removalCount(for proposed: HistoryLimits, now: Date = Date()) -> Int {
        var copy = self
        copy.apply(proposed, now: now)
        return clips.count - copy.clips.count
    }

    // Use copy order for eviction, but actual timestamps for expiry even if the clock changed.
    mutating func prune(now: Date) {
        var count = 0, used = 0
        var next: Date?
        let policy = limits
        clips.removeAll { clip in
            if clip.pinned { return false }
            let expiry = policy.lifetime.map { clip.date.addingTimeInterval($0) }
            if let expiry, expiry <= now { return true }
            count += 1
            used += clip.cost
            guard count <= policy.count && used <= policy.budget else { return true }
            if let expiry { next = min(next ?? .distantFuture, expiry) }
            return false
        }
        bytes = clips.reduce(0) { $0 + $1.cost }
        nextExpiry = next
    }

    mutating func remove(_ id: Clip.ID) {
        clips.removeAll { $0.id == id }
        prune(now: Date())
    }

    mutating func clear() {
        clips.removeAll { !$0.pinned }
        prune(now: Date())
    }
}

// Copy the pasteboard representation while it is current. ImageIO work happens off the main thread.
enum Snapshot: Sendable {
    case text(String), bitmap(Data), file(URL)

    private static let privateTypes: Set<NSPasteboard.PasteboardType> = Set([
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping",
    ].map { NSPasteboard.PasteboardType($0) })

    @MainActor static func read(_ board: NSPasteboard, fromFinder: Bool) throws -> Self? {
        guard let types = board.types, privateTypes.isDisjoint(with: types) else { return nil }
        if fromFinder && types.contains(.fileURL) {
            // Never load web links, text paths, or arbitrary URLs from other apps.
            guard board.pasteboardItems?.count == 1,
                  let value = board.string(forType: .fileURL), let url = URL(string: value),
                  url.isFileURL, (url.host ?? "").isEmpty,
                  UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
            else { return nil }
            return .file(url)
        }
        let formats: [NSPasteboard.PasteboardType] = [.png, .tiff] + [UTType.jpeg, .heic, .gif, .webP, .bmp]
            .map { NSPasteboard.PasteboardType($0.identifier) }
        if let format = board.availableType(from: formats), let data = board.data(forType: format) {
            guard data.count <= Picture.byteLimit else { throw CaptureError.tooLarge }
            return .bitmap(data)
        }
        guard !types.contains(.fileURL), let text = board.string(forType: .string), !text.isEmpty else { return nil }
        guard text.utf8.count <= 1024 * 1024 else { throw CaptureError.tooLarge }
        return .text(text)
    }

    func decode() throws -> Clip? {
        switch self {
        case .text(let text): return Clip(text: text)
        case .bitmap(let data): return try Clip(image: Picture(data: data))
        case .file(let url):
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .volumeIsLocalKey, .isUbiquitousItemKey,
            ])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  values.volumeIsLocal == true, values.isUbiquitousItem != true else { return nil }
            guard let size = values.fileSize, size <= Picture.byteLimit else { throw CaptureError.tooLarge }
            let data = try Data(contentsOf: url)
            return try Clip(image: Picture(data: data, filename: url.lastPathComponent))
        }
    }
}

// Normally decoded on a worker. During termination the main actor can take
// the same result synchronously without waiting on its own completion task.
private final class Capture: Sendable {
    let input: Snapshot
    let date: Date
    let source: ClipSource?
    private let result = Mutex<Result<Clip?, Error>?>(nil)
    @MainActor var task: Task<Void, Never>?

    init(_ input: Snapshot, date: Date, source: ClipSource?) {
        self.input = input
        self.date = date
        self.source = source
    }

    func decode() -> Result<Clip?, Error> {
        result.withLock { cached in
            if let cached { return cached }
            let decoded = Result { () throws -> Clip? in
                var item = try input.decode()
                item?.date = date
                item?.source = source
                return item
            }
            cached = decoded
            return decoded
        }
    }
}

@Observable @MainActor
final class Clipboard {
    private(set) var history: History
    private(set) var ignoredApps: Set<String>
    private(set) var started = false
    private(set) var paused = false
    private(set) var needsPermission = false
    var notice: String?
    private(set) var storageError: String?
    private(set) var canImportHistory = false
    private(set) var importingHistory = false
    private(set) var importMessage: String?
    private(set) var queue: [Clip.ID] = []
    var nextShortcutAvailable = false
    var onCopy: (() -> Void)?
    var onQueueChange: (() -> Void)?
    var onStatusChange: (() -> Void)?
    private let vault: ClipVault?
    private let recognizesImages: Bool
    @ObservationIgnored private var indexing: Task<Void, Never>?
    @ObservationIgnored private var requestedImage: Clip.ID?
    @ObservationIgnored var onHistoryChange: (() -> Void)?
    private let board: NSPasteboard
    private let defaults: UserDefaults?
    private let frontmost: () -> String?
    @ObservationIgnored private var foregroundID: String?
    @ObservationIgnored private var seen: Int
    @ObservationIgnored private var pending: Capture?
    @ObservationIgnored private var timer: Timer?

    init(board: NSPasteboard, defaults: UserDefaults? = nil, vault: ClipVault? = nil, recognizesImages: Bool = false,
         frontmost: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }) {
        self.board = board
        self.vault = vault
        self.recognizesImages = recognizesImages
        self.defaults = defaults
        self.frontmost = frontmost
        history = History(limits: .load(from: defaults))
        ignoredApps = Set(defaults?.stringArray(forKey: "ignoredApps") ?? [])
        foregroundID = frontmost()
        seen = board.changeCount
    }

    private(set) var loading = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var storageBlocked = false

    func start(keepAfterQuit: Bool? = nil) {
        guard !started, !loading else { return }
        // Only the welcome screen supplies a choice. Save it before enabling
        // automatic startup, without writing an empty session over the vault.
        if let keepAfterQuit {
            var limits = history.limits
            limits.persistent = keepAfterQuit
            history.apply(limits, now: Date())
            limits.save(to: defaults)
            defaults?.set(true, forKey: "historyEnabled")
        }
        seen = board.changeCount
        guard let vault else { beginPolling(); return }
        loading = true
        let persist = history.limits.persistent
        opening = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let saved = try vault.load()
                if persist || !saved.isEmpty { try vault.prepare() }
                return (saved, vault.hasPreviousHistory)
            }.result
            guard let self else { return }
            switch result {
            case .success(let (saved, hasPrevious)):
                canImportHistory = hasPrevious
                history.restoreSaved(saved, now: Date())
                historyChanged()
            case .failure:
                storageBlocked = true
                storageError = "Couldn’t open saved clips. Storage is paused. Reopen ClipRoll to retry."
            }
            opening = nil
            loading = false
            beginPolling()
        }
    }

    func importPreviousHistory() async {
        guard let vault, canImportHistory, !importingHistory, !storageBlocked else { return }
        importingHistory = true
        importMessage = nil
        defer { importingHistory = false }
        let previous: [Clip]
        do {
            previous = try await Task.detached(priority: .userInitiated) { try vault.readPreviousHistory() }.value
        } catch {
            importMessage = "Couldn’t open previous history. The original archive is unchanged."
            return
        }
        guard prepareStorage() else { return }
        guard history.mergePrevious(previous, now: Date()) else {
            importMessage = "Not enough room for all pins. Unpin some clips and try again."
            return
        }
        historyChanged()
        // A new copy or OCR result can supersede the coalesced import write.
        // Verify the latest snapshot before marking the old archive as imported.
        while true {
            let revision = saveRevision
            let saved = history.saved
            do {
                try await Task.detached(priority: .userInitiated) { try vault.finishImport(saved) }.value
                canImportHistory = false
                importMessage = "Import complete. Your current history limits apply."
                return
            } catch {
                if revision != saveRevision && storageError == nil { continue }
                importMessage = "Couldn’t verify the import. The original archive is unchanged. Try again."
                return
            }
        }
    }

    func finishLoading() async { await opening?.value }
    func finishIndexing() async { await indexing?.value }

    private func beginPolling() {
        started = true
        poll()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func apply(_ limits: HistoryLimits, now: Date = Date()) {
        guard !loading, !storageBlocked || limits.persistent == history.limits.persistent else { return }
        if limits.persistent && !history.limits.persistent && !prepareStorage() { return }
        history.apply(limits, now: now)
        limits.save(to: defaults)
        historyChanged()
    }

    private func prepareStorage() -> Bool {
        guard !storageBlocked, !loading else { return false }
        do {
            try vault?.prepare()
            storageError = nil
            return true
        } catch {
            storageError = "Can’t access local storage. Check folder permissions and try again."
            return false
        }
    }

    func togglePin(_ clip: Clip) {
        expire()
        guard let live = history.clips.first(where: { $0.id == clip.id }) else { return }
        if !live.pinned {
            let pins = history.pins
            guard pins.count < 100, pins.reduce(live.cost, { $0 + $1.cost }) <= 128 * 1_048_576 else {
                notice = "Pins are full (100 clips or 128 MiB). Unpin a clip first."
                return
            }
            guard prepareStorage() else { return }
        }
        history.pin(live.id, enabled: !live.pinned)
        historyChanged()
    }

    func toggleQueue(_ clip: Clip) {
        expire()
        guard history.clips.contains(where: { $0.id == clip.id }) else { return }
        if let index = queue.firstIndex(of: clip.id) { queue.remove(at: index) }
        else { queue.append(clip.id) }
        onQueueChange?()
    }

    func clearQueue() { queue = []; onQueueChange?() }

    @discardableResult func copyNext(expected: Clip.ID? = nil) -> Bool {
        expire()
        guard let id = queue.first, expected == nil || expected == id,
              let clip = history.clips.first(where: { $0.id == id }), restore(clip) else { return false }
        queue.removeAll { $0 == id }
        onQueueChange?()
        return true
    }

    func flush() { vault?.flush() }

    // An installer may request a restart, but only the live process knows whether it can quit.
    func prepareForUpdate() async -> Bool {
        guard !loading, !importingHistory, !paused, queue.isEmpty, !storageBlocked, storageError == nil else { return false }
        if started {
            await finishCapture()
            poll()
            await finishCapture()
        }
        guard !paused, queue.isEmpty, history.limits.persistent || history.clips.allSatisfy(\.pinned),
              let vault else { return false }
        let revision = saveRevision
        let snapshot = history.clips
        do {
            try await Task.detached(priority: .userInitiated) { try vault.verifySaved(snapshot) }.value
        } catch {
            if revision == saveRevision { storageError = "Couldn’t verify saved history. ClipRoll stayed open to protect your clips." }
            return false
        }
        return revision == saveRevision && !importingHistory && queue.isEmpty && !paused && pending == nil && storageError == nil
            && (!started || needsPermission || board.changeCount == seen)
    }

    func shutdown() {
        timer?.invalidate()
        if started, vault != nil, history.limits.persistent, !paused, !storageBlocked {
            // Finish the snapshot already taken, then sample once for a newer
            // copy. Use normal polling so private and ignored copies stay out.
            finishPendingForQuit()
            if board.changeCount != seen {
                poll()
                finishPendingForQuit()
            }
        }
        pending?.task?.cancel()
        indexing?.cancel()
        flush()
    }

    private func finishPendingForQuit() {
        guard let pending else { return }
        pending.task?.cancel()
        self.pending = nil
        guard case .success(.some(let item)) = pending.decode() else { return }
        history.insert(item, now: pending.date)
        saveHistory() // No UI callbacks or OCR until the next launch.
    }

    private func historyChanged() {
        if !queue.isEmpty {
            let valid = Set(history.clips.map(\.id))
            let count = queue.count
            queue.removeAll { !valid.contains($0) }
            if queue.count != count { onQueueChange?() }
        }
        saveHistory()
        onHistoryChange?()
        guard recognizesImages, indexing == nil, nextImage != nil else { return }
        // A single worker bounds Vision's memory use, including after a large restore.
        indexing = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { indexing = nil; requestedImage = nil }
            while let clip = nextImage, case .image(let picture) = clip.content {
                requestedImage = nil
                let text = try? await OCR.shared.read(picture)
                guard !Task.isCancelled else { return }
                guard let live = history.clips.first(where: { $0.id == clip.id }) else { continue }
                history.indexText(text, for: live.id)
                if text != nil && (live.pinned || history.limits.persistent) { saveHistory() }
                onHistoryChange?()
            }
        }
    }

    @ObservationIgnored private var saveRevision = 0

    private func saveHistory() {
        saveRevision &+= 1
        guard !storageBlocked else { return }
        vault?.save(history.saved) { [weak self] in
            self?.storageError = "Couldn’t save clips. Check disk space and folder permissions."
        }
    }

    func prioritizeOCR(_ id: Clip.ID) { requestedImage = id }

    private var nextImage: Clip? {
        if let requestedImage, let match = history.clips.first(where: {
            $0.id == requestedImage && $0.isImage && $0.recognizedText == nil
        }) { return match }
        return history.clips.first { $0.isImage && $0.recognizedText == nil }
    }

    func setIgnored(_ id: String, ignored: Bool) {
        guard !id.isEmpty, ignored != ignoredApps.contains(id) else { return }
        // Don't import an outstanding copy when an app is unchecked.
        discardPending()
        if ignored { ignoredApps.insert(id) } else { ignoredApps.remove(id) }
        defaults?.set(ignoredApps.sorted(), forKey: "ignoredApps")
    }

    // An app can lose focus between two samples. Consume outstanding changes at
    // either boundary of an ignored session without inspecting their payload.
    func foregroundChanged(to id: String?) {
        if !ignoredApps.isEmpty && (isIgnored(foregroundID) || isIgnored(id)) { seen = board.changeCount }
        foregroundID = id
    }

    private func isIgnored(_ id: String?) -> Bool {
        guard let id else { return !ignoredApps.isEmpty }
        return ignoredApps.contains(id)
    }

    func togglePause() {
        paused.toggle()
        discardPending()
        onStatusChange?()
    }

    func clear() {
        discardPending()
        history.clear()
        historyChanged()
    }

    func remove(_ clip: Clip) {
        history.remove(clip.id)
        historyChanged()
    }

    private func discardPending() {
        seen = board.changeCount
        pending?.task?.cancel()
        pending = nil
        notice = nil
    }

    func expire(now: Date = Date()) {
        guard let deadline = history.nextExpiry, deadline <= now else { return }
        history.prune(now: now)
        historyChanged()
    }

    // Don't trigger a fresh permission dialog for every copy when macOS is set to Ask.
    func poll(now: Date = Date()) {
        expire(now: now)
        guard !paused else { return }
        let behavior = board.accessBehavior
        let blocked = behavior == .alwaysDeny || behavior == .ask
        if blocked != needsPermission {
            needsPermission = blocked
            onStatusChange?()
        }
        let count = board.changeCount
        guard count != seen else { return }
        let source = frontmost()
        if source != foregroundID { foregroundChanged(to: source) }
        guard !isIgnored(source) else { seen = count; return }
        guard count != seen else { return }
        guard !blocked, pending == nil else { return }
        seen = count
        notice = nil
        do {
            let marker = NSPasteboard.PasteboardType("org.nspasteboard.source")
            let marked = board.types?.contains(marker) == true ? board.string(forType: marker) : nil
            if let marked, ignoredApps.contains(marked) { return }
            // A source hint can label a clip, but cannot authorize opening a file.
            guard let input = try Snapshot.read(board, fromFinder: source == "com.apple.finder"), board.changeCount == count else { return }
            let origin = ClipSource.resolve(marked) ?? ClipSource.resolve(source)
            let capture = Capture(input, date: now, source: origin)
            pending = capture
            capture.task = Task { [weak self] in
                guard !Task.isCancelled else { return }
                let result = await Task.detached(priority: .userInitiated) { capture.decode() }.value
                guard let self, !Task.isCancelled else { return }
                pending = nil
                switch result {
                case .success(.some(let item)):
                    history.insert(item, now: now)
                    historyChanged()
                    onCopy?()
                case .success(nil): break
                case .failure(let error): report(error)
                }
            }
        } catch { report(error) }
    }

    func finishCapture() async { await pending?.task?.value }

    private func report(_ error: Error) {
        notice = error as? CaptureError == .tooLarge ? "Skipped a copy that was too large." : "Couldn’t read this image."
    }

    func restore(_ clip: Clip, now: Date = Date()) -> Bool {
        let item = NSPasteboardItem()
        let prepared: Bool
        switch clip.content {
        case .text(let text): prepared = item.setString(text, forType: .string)
        case .image(let picture): prepared = item.setData(picture.png, forType: .png)
        }
        guard write(item, prepared: prepared) else { return false }
        var recent = clip
        recent.date = now
        history.insert(recent, now: now)
        historyChanged()
        return true
    }

    // Derived copies don't replace the source or enter the history a second time.
    func copyText(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        return write(item, prepared: item.setString(text, forType: .string))
    }

    var revision: Int { board.changeCount }

    func copyImage(_ bytes: Data, format: OutputFormat, ifUnchanged revision: Int) -> Bool {
        guard board.changeCount == revision else {
            notice = "The clipboard changed. Copy again to replace it."
            return false
        }
        let item = NSPasteboardItem()
        return write(item, prepared: item.setData(bytes, forType: .init(format.type.identifier)))
    }

    private func write(_ item: NSPasteboardItem, prepared: Bool) -> Bool {
        guard prepared else { notice = "Couldn’t prepare this copy."; return false }
        board.clearContents()
        guard board.writeObjects([item]) else { notice = "Couldn’t copy. Try again."; return false }
        seen = board.changeCount
        notice = nil
        onCopy?()
        return true
    }
}

extension ClipSource {
    @MainActor static func resolve(_ id: String?) -> Self? {
        guard let id, !id.isEmpty, id.utf8.count <= 255,
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }) else { return nil }
        let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName?.visibleAppName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent.visibleAppName
            ?? id
        return Self(bundleID: id, name: name)
    }
}
