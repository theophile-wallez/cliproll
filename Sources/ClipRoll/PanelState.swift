import AppKit
import Carbon.HIToolbox
import Observation

enum Filter: Int, CaseIterable {
    case all, text, images

    var title: String {
        switch self {
        case .all: "All"
        case .images: "Images"
        case .text: "Text"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.stack"
        case .images: "photo"
        case .text: "text.alignleft"
        }
    }
}

enum PanelLayout: String, CaseIterable {
    case standard = "Standard", compact = "Compact", gallery = "Expanded Gallery"

    var symbol: String {
        switch self {
        case .standard: "list.bullet.rectangle"
        case .compact: "list.bullet"
        case .gallery: "square.grid.3x3"
        }
    }

    var size: CGSize {
        switch self {
        case .standard: CGSize(width: 402, height: 512)
        case .compact: CGSize(width: 402, height: 410)
        case .gallery: CGSize(width: 676, height: 568)
        }
    }
}

enum ImageTool { case original, text, convert }

@MainActor @Observable
final class PanelState {
    let clipboard: Clipboard
    let hasShortcut: Bool
    let close: () -> Void
    var query = "" {
        didSet {
            guard oldValue != query else { return }
            selection = nil
            refreshResults()
        }
    }
    private(set) var tabOrigin: Filter?
    var filter = Filter.all {
        didSet {
            selection = nil
            hovered = nil
            tabOrigin = nil
            refreshResults()
        }
    }

    func chooseTab(_ tab: Filter, fromPointer: Bool) {
        guard tab != filter else { return }
        let origin = filter
        if layout == .gallery && tab != .images { layout = .standard }
        filter = tab
        if fromPointer { tabOrigin = origin }
    }

    var layout: PanelLayout = .standard {
        didSet {
            guard layout != oldValue else { return }
            hovered = nil
            if layout == .gallery { filter = .images }
            onLayout?(layout)
        }
    }
    var columns: Int { filter != .images || layout == .compact ? 1 : layout == .gallery ? 3 : 2 }
    var pinsOnly = false { didSet { selection = nil; hovered = nil; refreshResults() } }
    var selecting = false
    var floating = false
    @ObservationIgnored var returnFocus: (() -> Void)?
    @ObservationIgnored var onLayout: ((PanelLayout) -> Void)?
    @ObservationIgnored var onHoverImage: ((Clip?, CGImage?) -> Void)?
    // These are references to visible cell rasters, not a second history cache.
    @ObservationIgnored private var thumbnails: [Clip.ID: CGImage] = [:]
    @ObservationIgnored private(set) var seed: CGImage?

    func setThumbnail(_ image: CGImage, for id: Clip.ID) {
        thumbnails[id] = image
        if hovered == id { updateHover() }
    }

    func releaseThumbnail(_ image: CGImage, for id: Clip.ID) {
        if thumbnails[id] === image { thumbnails[id] = nil }
    }

    private func updateHover() {
        if !settingsVisible, !previewing, !confirmingClear, let hovered, let image = thumbnails[hovered],
           let clip = results.first(where: { $0.id == hovered }) {
            onHoverImage?(clip, image)
        } else { onHoverImage?(nil, nil) }
    }

    var selection: Clip.ID? {
        didSet {
            if selection != oldValue {
                resetPreview()
                seed = previewing ? selection.flatMap { thumbnails[$0] } : nil
            }
        }
    }
    var hovered: Clip.ID? { didSet { if hovered != oldValue { updateHover() } } }
    var previewing = false {
        didSet {
            hovered = nil
            if !previewing { resetPreview(); seed = nil }
        }
    }
    private(set) var imageZoom = ImageZoom()
    var confirmingClear = false { didSet { hovered = nil } }
    var imageTool: ImageTool = .original {
        didSet {
            imageZoom = ImageZoom()
            cancelConversion()
            if imageTool == .text, let selection { clipboard.prioritizeOCR(selection) }
        }
    }
    var draftText: String?
    var format: OutputFormat = .png
    var quality = 0.85
    var longestEdge = ""
    private(set) var converting = false
    @ObservationIgnored private var conversion: Task<Void, Never>?

    private func resetPreview() {
        imageTool = .original
        draftText = nil
        longestEdge = ""
    }

    func endSession() {
        hovered = nil
        resetPreview()
        seed = nil
        thumbnails.removeAll()
    }

    private func cancelConversion() {
        conversion?.cancel()
        conversion = nil
        converting = false
    }
    var focusRequest = 0
    private(set) var loginStatus = LoginItem.status
    var loginError: String?

    func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            loginError = "Couldn’t change Launch at Login."
        }
        loginStatus = LoginItem.status
        if enabled && loginStatus == .requiresApproval {
            loginError = "Allow ClipRoll in Login Items to start it at login."
        }
    }

    let settings: SettingsModel
    private(set) var settingsVisible = false
    private(set) var animateSettings = false
    var unsavedLimits: HistoryLimits? { settingsVisible && settings.hasChanges ? settings.draft : nil }
    @ObservationIgnored var onPickerChange: ((Bool) -> Void)?

    func openSettings(_ page: SettingsPage, animated: Bool = true) {
        guard clipboard.started, !confirmingClear, !converting else { return }
        hovered = nil
        if !settingsVisible {
            settings.draft = clipboard.history.limits
            settings.query = ""
            settings.appError = nil
            settings.confirmDiscard = false
            settings.page = page
            animateSettings = animated
            settingsVisible = true
        } else { settings.page = page }
    }

    func closeSettings(animated: Bool = true, discarding: Bool = false) {
        guard settingsVisible else { return }
        if settings.hasChanges && !discarding {
            settings.confirmDiscard.toggle()
            return
        }
        if discarding { settings.draft = clipboard.history.limits }
        animateSettings = animated
        settingsVisible = false
        if !previewing { focusRequest += 1 }
    }

    func chooseIgnoredApps() {
        onPickerChange?(true)
        defer { onPickerChange?(false) }
        settings.chooseApps()
    }

    private(set) var results: [Clip] = []

    init(clipboard: Clipboard, hasShortcut: Bool, close: @escaping () -> Void) {
        self.clipboard = clipboard
        self.hasShortcut = hasShortcut
        self.close = close
        settings = SettingsModel(clipboard: clipboard, page: .history, hasShortcut: hasShortcut)
        refreshResults()
        // A single popover is alive at a time. Don't retain its clips when it closes.
        clipboard.onHistoryChange = { [weak self] in self?.refreshResults() }
    }

    private func refreshResults() {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let clips = clipboard.history.clips
        results = filter == .all && search.isEmpty && !pinsOnly ? clips : clips.filter { clip in
            (!pinsOnly || clip.pinned) && (filter == .all || (filter == .images) == clip.isImage) && clip.matches(search)
        }
        if let selection, !results.contains(where: { $0.id == selection }) { self.selection = nil }
        if previewing && selection == nil { previewing = false }
        if let hovered, !results.contains(where: { $0.id == hovered }) { self.hovered = nil }
    }

    var current: Clip? {
        let items = results
        guard let selection else { return items.first }
        return items.first { $0.id == selection } ?? items.first
    }

    func select(_ clip: Clip) {
        clipboard.expire()
        guard let live = results.first(where: { $0.id == clip.id }) else { return }
        if clipboard.restore(live) { copied() }
    }

    func copied() {
        hovered = nil
        if floating { returnFocus?() } else { close() }
    }

    func preview(_ clip: Clip, tool: ImageTool = .original) {
        clipboard.expire()
        guard results.contains(where: { $0.id == clip.id }) else { return }
        selection = clip.id
        seed = thumbnails[clip.id]
        previewing = true
        imageTool = tool
    }

    func perform(_ action: TextAction, for clip: Clip) {
        clipboard.expire()
        guard results.contains(where: { $0.id == clip.id }) else { return }
        switch action {
        case .copy(_, let text): if clipboard.copyText(text) { copied() }
        case .open(_, let url):
            if !NSWorkspace.shared.open(url) { clipboard.notice = "Couldn’t open the link." }
        }
    }

    func copyExtraction() {
        let id = selection
        clipboard.expire()
        guard previewing, imageTool == .text, id == selection,
              let text = draftText ?? current?.recognizedText, !text.isEmpty else { return }
        if clipboard.copyText(text) { copied() }
    }

    func edge(for picture: Picture) -> Int? {
        let original = Int(max(picture.pixelSize.width, picture.pixelSize.height))
        let limit = format == .webP ? min(original, 16_383) : original
        if longestEdge.isEmpty { return limit }
        guard let length = Int(longestEdge), (1...limit).contains(length) else { return nil }
        return length
    }

    func convert() {
        clipboard.expire()
        guard !converting, previewing, imageTool == .convert, let clip = current,
              case .image(let picture) = clip.content, let maxSide = edge(for: picture) else { return }
        let revision = clipboard.revision
        converting = true
        conversion = Task { [weak self, format, quality] in
            let result = await Task.detached(priority: .userInitiated) {
                try picture.converted(to: format, maxSide: maxSide, quality: quality)
            }.result
            guard let self, !Task.isCancelled else { return }
            converting = false
            conversion = nil
            clipboard.expire()
            guard previewing, imageTool == .convert, selection == clip.id else { return }
            switch result {
            case .success(let bytes):
                if clipboard.copyImage(bytes, format: format, ifUnchanged: revision) { copied() }
            case .failure: clipboard.notice = "Conversion failed. Try a smaller size."
            }
        }
    }

    func finishConversion() async { await conversion?.value }

    func remove(_ clip: Clip) {
        guard let index = results.firstIndex(where: { $0.id == clip.id }) else { return }
        let selected = selection == clip.id
        let keepPreview = previewing
        clipboard.remove(clip)
        if selected && !results.isEmpty {
            selection = results[min(index, results.count - 1)].id
            previewing = keepPreview
        }
    }

    func move(_ delta: Int) {
        let items = results
        guard !items.isEmpty else { return }
        let index = items.firstIndex { $0.id == selection } ?? 0
        selection = items[max(0, min(index + delta, items.count - 1))].id
    }

    func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .shift, .option])
        let code = Int(event.keyCode)
        if settingsVisible {
            if code == kVK_Escape {
                if settings.confirmDiscard { settings.confirmDiscard = false }
                else if settings.page == .ignored && !settings.query.isEmpty { settings.query = "" }
                else { closeSettings(animated: false) }
                return true
            }
            guard modifiers == .command else { return false }
            switch code {
            case kVK_ANSI_Comma: if !event.isARepeat { closeSettings(animated: false) }
            case kVK_ANSI_F where !settings.confirmDiscard:
                settings.page = .ignored
                settings.focusRequest += 1
            case kVK_ANSI_S where settings.hasChanges && !settings.confirmDiscard:
                if settings.page == .history { settings.save() } else { settings.page = .history }
            default: return false
            }
            return true
        }
        if clipboard.started && !confirmingClear && modifiers == .command && code == kVK_ANSI_Comma {
            if !event.isARepeat { openSettings(.history, animated: false) }
            return true
        }
        if code == kVK_Escape {
            if confirmingClear { confirmingClear = false }
            else if imageZoom.zoomed { imageZoom.set(1) }
            else if imageTool != .original { imageTool = .original }
            else if previewing { previewing = false }
            else if selecting { selecting = false }
            else if !query.isEmpty { query = "" }
            else if pinsOnly { pinsOnly = false }
            else { close() }
            return true
        }
        guard clipboard.started, !confirmingClear else { return false }
        // Text editing and size entry own Return, Space, arrows and editing commands.
        if imageTool != .original {
            guard modifiers == .command, code == kVK_Return else { return false }
            if imageTool == .text { copyExtraction() } else { convert() }
            return true
        }
        if previewing, current?.isImage == true {
            if modifiers == .command || modifiers == [.command, .shift] {
                switch event.charactersIgnoringModifiers {
                case "+", "=": imageZoom.step(inward: true); return true
                case "-": imageZoom.step(inward: false); return true
                case "0": imageZoom.set(1); return true
                case "1":
                    imageZoom.set(imageZoom.actualPixels(displayScale: event.window?.backingScaleFactor ?? 1))
                    return true
                default: break
                }
            } else if modifiers == .option && imageZoom.zoomed {
                // Plain arrows still browse clips, just like text previews.
                switch code {
                case kVK_LeftArrow: imageZoom.pan(dx: 48, dy: 0)
                case kVK_RightArrow: imageZoom.pan(dx: -48, dy: 0)
                case kVK_UpArrow: imageZoom.pan(dx: 0, dy: -48)
                case kVK_DownArrow: imageZoom.pan(dx: 0, dy: 48)
                default: return false
                }
                return true
            }
        }
        if modifiers == .command {
            let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                          kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if !previewing, let index = digits.firstIndex(of: code), results.indices.contains(index) {
                if !event.isARepeat { select(results[index]) }
                return true
            }
            switch code {
            case kVK_ANSI_P: if let current { clipboard.togglePin(current) }
            case kVK_Return: if let current { clipboard.toggleQueue(current) }
            case kVK_ANSI_F:
                previewing = false
                focusRequest += 1
            case kVK_Delete where previewing || query.isEmpty:
                if let current { remove(current) }
            case kVK_ANSI_Y:
                if previewing { previewing = false } else if let current { preview(current) }
            default: return false
            }
            return true
        }
        guard modifiers.isEmpty else { return false }
        let step = previewing ? 1 : columns
        switch code {
        case kVK_UpArrow: move(-step)
        case kVK_DownArrow: move(step)
        case kVK_LeftArrow where previewing || (filter == .images && query.isEmpty): move(-1)
        case kVK_RightArrow where previewing || (filter == .images && query.isEmpty): move(1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let current, !event.isARepeat {
                if selecting && !previewing { clipboard.toggleQueue(current) }
                else { select(current) }
            }
        case kVK_Space where query.isEmpty || previewing:
            if previewing { previewing = false } else if let current { preview(current) }
        default: return false
        }
        return true
    }
}
