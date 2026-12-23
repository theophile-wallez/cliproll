import ServiceManagement
import SwiftUI

// Native equivalents of Aura's text-default, text-subtle, border-default and radii.
enum Theme {
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let style = weight == .semibold ? "Semibold" : weight == .medium ? "Medium" : "Regular"
        let name = "ALTMistral-" + style
        if NSFont(name: name, size: size) != nil { return .custom(name, fixedSize: size) }
        return .system(size: size, weight: weight)
    }

    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : NSColor(srgbRed: 32/255, green: 31/255, blue: 28/255, alpha: 1)
    })
    static let subtle = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white.withAlphaComponent(0.7) : NSColor(srgbRed: 97/255, green: 95/255, blue: 87/255, alpha: 1)
    })
    static let edge = ink.opacity(0.10)
    static let card: CGFloat = 14
    static let thumbnail: CGFloat = 8
}

extension View {
    func toolbarGlass() -> some View {
        self.background(Theme.ink.opacity(0.035), in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.38), Theme.edge], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.6
                ).allowsHitTesting(false)
            }
    }
}

private struct SettingsControlStyle: ButtonStyle {
    @Environment(\.fadeTabs) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.ink.opacity(configuration.isPressed ? 0.13 : 0.035), in: .circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .overlay(Circle().strokeBorder(Theme.edge, lineWidth: 0.6).allowsHitTesting(false))
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .animation(TabMotion.exit, value: configuration.isPressed)
    }
}

private struct SelectedTabBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension EnvironmentValues {
    var fadeTabs: Bool {
        if #available(macOS 26.4, *), accessibilityPrefersCrossFadeTransitions { return true }
        return accessibilityReduceMotion
    }
}

enum TabMotion {
    static let slide = Animation.spring(duration: 0.25, bounce: 0)
    static let content = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.125)
    static var fade: AnyTransition {
        .modifier(active: PanelVisibility(amount: 0), identity: PanelVisibility(amount: 1))
    }

    static func page(_ distance: CGFloat, reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .offset(x: distance))
    }
}

struct SlidingTabs<Item: Hashable, TabLabel: View>: View {
    let items: [Item]
    let selected: Item
    let animate: Bool
    let label: (Item) -> TabLabel
    let select: (Item, Bool) -> Void
    @Environment(\.fadeTabs) private var reduced

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let active = item == selected
                Button {
                    let event = NSApp.currentEvent?.type
                    select(item, event == .leftMouseUp || event == .leftMouseDown)
                } label: {
                    label(item)
                        .foregroundStyle(reduced && active ? Theme.ink : Theme.subtle)
                        .background(Capsule().fill(Theme.ink.opacity(reduced && active ? 0.09 : 0)))
                        .animation(reduced && animate ? TabMotion.content : nil, value: active)
                }
                .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                .anchorPreference(key: SelectedTabBounds.self, value: .bounds) { active ? $0 : nil }
            }
        }
        .overlayPreferenceValue(SelectedTabBounds.self) { anchor in
            if !reduced, let anchor {
                // Both toolbars reveal the active ink and pill with one continuous mask.
                GeometryReader { proxy in
                    let rect = proxy[anchor]
                    HStack(spacing: 2) {
                        ForEach(items, id: \.self) { label($0) }
                    }
                    .foregroundStyle(Theme.ink)
                    .background(Theme.ink.opacity(0.09))
                    .mask {
                        Capsule().frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .animation(animate ? TabMotion.slide : nil, value: rect)
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

// A linear crossfade leaves two sets of labels equally legible halfway through.
// Attenuate that overlap without delaying input or introducing a second timeline.
private struct PanelVisibility: ViewModifier, Animatable {
    nonisolated var amount: Double
    nonisolated var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }
    func body(content: Content) -> some View { content.opacity(amount * amount) }
}

struct HistoryPanel: View {
    static let size = PanelLayout.standard.size
    @Bindable var state: PanelState
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.fadeTabs) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    private var clipboard: Clipboard { state.clipboard }

    var body: some View {
        let showing = state.settingsVisible
        let anchor: UnitPoint = .topTrailing
        let motion: Animation? = !state.animateSettings ? nil : reduceMotion ? TabMotion.content : TabMotion.slide
        ZStack {
            // Keep history mounted and unscaled: AppKit rounds NSClipView offsets on each
            // scale change, which can move the list a couple of points per round trip.
            historySurface
                .allowsHitTesting(!showing).disabled(showing).accessibilityHidden(showing)
                .modifier(PanelVisibility(amount: showing ? 0 : 1))
            if showing {
                let fade = TabMotion.fade
                SettingsView(state: state, model: state.settings)
                    .transition(reduceMotion ? fade : fade.combined(with: .scale(scale: 0.94, anchor: anchor)))
            }
        }
        .overlay(alignment: .topTrailing) {
            if clipboard.started && !state.confirmingClear && (showing || !state.previewing) {
                settingsControl.padding(14)
            }
        }
        .animation(motion, value: showing)
        .onChange(of: showing) { if showing { searching = false } }
        .frame(width: state.layout.size.width, height: state.layout.size.height)
        .overlay(alignment: .top) {
            if clipboard.started && !state.floating {
                Capsule().fill(Theme.ink.opacity(0.2)).frame(width: 36, height: 4)
                    .frame(width: 90, height: 14).help("Drag the top edge to float ClipRoll above other windows")
            }
        }
        .clipped()
        .font(Theme.font(14))
        .foregroundStyle(Theme.ink)
        .background {
            if opaque || contrast == .increased {
                Color(nsColor: .windowBackgroundColor)
            } else {
                RadialGradient(colors: [.cyan.opacity(0.085), .indigo.opacity(0.055), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 350)
            }
        }
        .onChange(of: state.focusRequest) { searching = !state.settingsVisible }
    }

    private var settingsControl: some View {
        let open = state.settingsVisible
        return Button {
            if open { state.closeSettings() } else { state.openSettings(.history) }
        } label: {
            ZStack {
                Image(systemName: "gearshape").opacity(open ? 0 : 1)
                Image(systemName: "xmark").opacity(open ? 1 : 0)
            }
            .font(.system(size: 16, weight: .medium))
            .rotationEffect(.degrees(open && !reduceMotion ? 90 : 0))
            .frame(width: 38, height: 38).contentShape(Circle())
        }
        .buttonStyle(SettingsControlStyle())
        .accessibilityLabel(open ? (state.settings.confirmDiscard ? "Keep editing" : "Close settings") : "Settings")
        .help(open ? (state.settings.confirmDiscard ? "Keep editing (Esc)" : "Close settings (Esc)") : "Settings (⌘,)")
    }

    private var historySurface: some View {
        ZStack {
            if clipboard.loading {
                Label("Opening history…", systemImage: "clock.arrow.circlepath").foregroundStyle(Theme.subtle)
            } else if !clipboard.started {
                welcome.transition(.opacity)
            } else if state.confirmingClear {
                confirmClear.transition(.opacity)
            } else if state.previewing, let clip = state.current {
                PreviewPanel(clip: clip, state: state)
                    .transition(TabMotion.page(12, reduced: reduceMotion))
            } else {
                VStack(spacing: 0) {
                    toolbar
                    filters
                    status
                    HistoryList(state: state)
                    footer
                }
                .transition(TabMotion.page(-8, reduced: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(TabMotion.content, value: state.previewing)
        .animation(TabMotion.content, value: state.confirmingClear)
        .animation(TabMotion.content, value: clipboard.started)
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer()
            Artwork().frame(width: 150, height: 150).accessibilityHidden(true)
            Text("ClipRoll").font(Theme.font(29, .semibold)).tracking(-0.8)
            Text("Keep the text and images you copy within reach, right in your menu bar.")
                .font(Theme.font(16)).lineSpacing(2).frame(width: 292).padding(.top, 8)
            Spacer()
            @Bindable var settings = state.settings
            Toggle("Keep history after quit", isOn: $settings.draft.persistent)
                .toggleStyle(.switch).controlSize(.small).font(Theme.font(14, .medium))
            Text(state.settings.draft.persistent
                 ? "Saved locally without encryption for 24 hours by default."
                 : "Only pins are saved locally, without encryption.")
                .font(Theme.font(13)).foregroundStyle(Theme.subtle).padding(.top, 5).padding(.bottom, 16)
            Button {
                clipboard.start(keepAfterQuit: state.settings.draft.persistent)
            } label: {
                Text("Start clipboard history").font(Theme.font(15, .medium)).frame(width: 228, height: 30)
            }
            .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            Button("Quit ClipRoll") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(Theme.subtle).padding(.top, 16)
            Spacer().frame(height: 34)
        }
        .multilineTextAlignment(.center)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.subtle)
                TextField("Search history", text: $state.query)
                    .textFieldStyle(.plain).font(Theme.font(15)).focused($searching)
                    .accessibilityLabel("Search clipboard history")
                if !state.query.isEmpty {
                    Button { state.query = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.subtle).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 13).frame(height: 38)
            .toolbarGlass()
            .contentShape(Capsule()).onTapGesture { searching = true }
            .onAppear { searching = !state.settingsVisible }

            HStack(spacing: 0) {
                Menu {
                    Picker("Layout", selection: $state.layout) {
                        ForEach(PanelLayout.allCases, id: \.self) { layout in
                            Label(layout.rawValue, systemImage: layout.symbol).tag(layout)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Image(systemName: state.layout.symbol).frame(width: 37, height: 38)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 37, height: 38)
                    .accessibilityLabel("Layout").help("Change layout")
                Rectangle().fill(Theme.edge).frame(width: 1, height: 15)
                Button { clipboard.togglePause() } label: {
                    Image(systemName: clipboard.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .medium)).frame(width: 37, height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(clipboard.paused ? "Resume history" : "Pause history")
                .accessibilityLabel(clipboard.paused ? "Resume history" : "Pause history")
                Rectangle().fill(Theme.edge).frame(width: 1, height: 15)
                Menu {
                    Button("Settings…", systemImage: "gearshape") { state.openSettings(.history) }
                        .keyboardShortcut(",")
                    Button("About ClipRoll", systemImage: "info.circle") { state.openSettings(.about) }
                    Divider()
                    if state.loginStatus == .requiresApproval {
                        Button("Approve Launch at Login…") { SMAppService.openSystemSettingsLoginItems() }
                    } else {
                        Toggle("Launch at Login", isOn: Binding(
                            get: { state.loginStatus == .enabled },
                            set: { state.setLaunchAtLogin($0) }
                        ))
                    }
                    Divider()
                    Button("Clear History…", systemImage: "trash", role: .destructive) { state.confirmingClear = true }
                        .disabled(!clipboard.history.clips.contains(where: { !$0.pinned }))
                    Divider()
                    Button("Quit ClipRoll", systemImage: "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                        .frame(width: 37, height: 38).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 37, height: 38)
                .accessibilityLabel("ClipRoll options").help("ClipRoll options")
            }
            .toolbarGlass()
            // Reserve the shared gear/close control's hit area in either destination.
            Color.clear.frame(width: 38, height: 38).accessibilityHidden(true)
        }.padding(.horizontal, 14).padding(.top, 14)
    }

    private func tabLabel(_ filter: Filter) -> some View {
        HStack(spacing: 5) {
            Image(systemName: filter.symbol).font(.system(size: 12, weight: .medium))
            Text(filter.title).font(Theme.font(13, .medium))
        }
        .padding(.horizontal, 12).frame(height: 29).contentShape(Capsule())
    }

    private var filters: some View {
        HStack(spacing: 2) {
            SlidingTabs(items: Filter.allCases, selected: state.filter, animate: state.tabOrigin != nil,
                        label: tabLabel) { filter, pointer in
                state.chooseTab(filter, fromPointer: pointer)
                searching = true
            }
            Spacer(minLength: 2)
            let count = state.results.count
            Text("\(count)").font(Theme.font(12, .medium)).foregroundStyle(Theme.subtle)
                .accessibilityLabel("\(count) clips").padding(.trailing, 3)
            filterButton(state.pinsOnly ? "pin.fill" : "pin", "Show only pinned clips", active: state.pinsOnly) {
                state.pinsOnly.toggle()
            }
            filterButton("checklist", "Select clips for the paste queue (or ⌘-click)", active: state.selecting) {
                state.selecting.toggle()
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
    }

    private func filterButton(_ symbol: String, _ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 29, height: 29).contentShape(Circle())
                .foregroundStyle(active ? Color.accentColor : Theme.subtle)
                .background(Color.accentColor.opacity(active ? 0.12 : 0), in: .circle)
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var status: some View {
        if let error = clipboard.storageError {
            banner(error, action: "Settings") { state.openSettings(.history) }
        }
        if let loginError = state.loginError {
            banner(loginError, action: "Login Items") {
                state.loginError = nil
                SMAppService.openSystemSettingsLoginItems()
            }
        } else if clipboard.paused {
            banner("History paused", action: "Resume") { clipboard.togglePause() }
        } else if clipboard.needsPermission {
            banner("Set Paste from Other Apps to Always Allow for ClipRoll.", action: "Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") {
                    NSWorkspace.shared.open(url)
                }
            }
        } else if let notice = clipboard.notice {
            banner(notice, action: "Dismiss") { clipboard.notice = nil }
        }
    }

    private func banner(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action, action: perform).buttonStyle(.plain).font(Theme.font(13, .semibold))
        }.font(Theme.font(13)).padding(10)
            .background(.orange.opacity(0.12), in: .rect(cornerRadius: 10))
            .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !clipboard.queue.isEmpty {
                Button { clipboard.clearQueue(); state.selecting = false } label: {
                    Label("\(clipboard.queue.count) queued", systemImage: "xmark.circle.fill")
                }.buttonStyle(.plain).help("Clear paste queue").accessibilityLabel("Clear queue, \(clipboard.queue.count) clips")
                Spacer(minLength: 0)
                if clipboard.nextShortcutAvailable {
                    Hint(key: "⌃⌥⇧V", title: "Paste next").help("In another app, paste one clip at a time. Requires Accessibility permission.")
                }
                Button("Copy next") { if clipboard.copyNext() { state.copied() } }.buttonStyle(.glass)
            } else if state.selecting {
                Label("Select clips in paste order", systemImage: "list.number")
                Spacer()
                Button("Done") { state.selecting = false }.buttonStyle(.glass)
            } else {
                HStack(spacing: 6) {
                    Image(nsImage: Mark.menuBarImage(paused: clipboard.paused || clipboard.needsPermission))
                        .resizable().frame(width: 16, height: 14)
                    Text("ClipRoll").font(Theme.font(13, .semibold))
                }.help(state.hasShortcut ? "Open ClipRoll with ⌃⌥V" : "ClipRoll")
                Spacer(minLength: 0)
                if state.current != nil {
                    Hint(key: state.query.isEmpty ? "Space" : "⌘Y", title: "Preview")
                    Hint(key: "↩", title: "Copy")
                } else if state.hasShortcut {
                    Hint(key: "⌃⌥V", title: "Open history")
                }
            }
        }.font(Theme.font(12, .medium)).lineLimit(1)
        .foregroundStyle(Theme.subtle).frame(height: 44).padding(.horizontal, 19)
        .overlay(alignment: .top) { Rectangle().fill(Theme.edge).frame(height: 0.5) }
    }

    private var confirmClear: some View {
        VStack(spacing: 12) {
            Image(systemName: "trash").font(.system(size: 28)).foregroundStyle(Theme.subtle)
            Text("Clear unpinned clips?").font(Theme.font(21, .semibold))
            Text("This also removes their saved copies. Pins and your current clipboard won’t change.")
                .multilineTextAlignment(.center).frame(width: 272).foregroundStyle(Theme.subtle)
            HStack(spacing: 12) {
                Button("Cancel") { state.confirmingClear = false }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Button("Clear history", role: .destructive) {
                    clipboard.clear()
                    state.confirmingClear = false
                    state.filter = .all
                    state.query = ""
                }.buttonStyle(.glassProminent).tint(.red)
            }.controlSize(.large).padding(.top, 12)
        }
    }
}

struct Hint: View {
    let key: String
    let title: String
    var body: some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 5).frame(minWidth: 21, minHeight: 19)
                .background(Theme.ink.opacity(0.055), in: .rect(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.edge, lineWidth: 0.5))
            if !title.isEmpty { Text(title).font(Theme.font(12)) }
        }
    }
}
