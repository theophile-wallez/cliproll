import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let state: PanelState
    @Bindable var model: SettingsModel
    @FocusState private var searchingApps: Bool
    @Environment(\.fadeTabs) private var reduced
    @Environment(\.layoutDirection) private var layoutDirection
    private var clipboard: Clipboard { model.clipboard }
    private var compact: Bool { state.layout == .compact }
    private var wide: Bool { state.layout == .gallery }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Settings").font(Theme.font(22, .semibold)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if model.hasChanges && !model.confirmDiscard {
                    Button("Unsaved changes") { model.choosePage(.history, fromPointer: true) }
                        .buttonStyle(.plain).font(Theme.font(12, .medium)).foregroundStyle(Color.accentColor)
                }
            }
            .frame(height: 38).padding(.leading, 19).padding(.trailing, 66).padding(.top, 14)
            if model.confirmDiscard {
                discardPrompt.transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    SlidingTabs(items: SettingsPage.allCases, selected: model.page, animate: model.direction != 0,
                                label: tabLabel, select: model.choosePage)
                        .padding(3).toolbarGlass().padding(.horizontal, 14)
                        .padding(.top, compact ? 5 : 10).padding(.bottom, compact ? 8 : 14)
                    pages
                }.frame(maxWidth: wide ? 540 : .infinity).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: model.focusRequest) { searchingApps = true }
        .onChange(of: model.page) { if model.page != .ignored { searchingApps = false } }
        .animation(TabMotion.content, value: model.confirmDiscard)
    }

    private func tabLabel(_ page: SettingsPage) -> some View {
        HStack(spacing: 5) {
            Image(systemName: page.symbol).font(.system(size: 12, weight: .medium))
            Text(page.rawValue).font(Theme.font(13, .medium)).lineLimit(1)
        }.frame(maxWidth: .infinity).frame(height: 29).contentShape(Capsule())
    }

    private var pages: some View {
        let dx = model.direction * (layoutDirection == .leftToRight ? 12 : -12)
        return ZStack {
            Group {
                switch model.page {
                case .history: history
                case .ignored: ignored
                case .about: about
                }
            }
            .id(model.page)
            .transition(.asymmetric(insertion: TabMotion.page(dx, reduced: reduced), removal: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(model.direction == 0 ? nil : TabMotion.content, value: model.page)
    }

    private var history: some View {
        let history = clipboard.history
        let saved = history.limits
        let count = history.clips.count
        let size = ByteCountFormatter.string(fromByteCount: Int64(history.bytes), countStyle: .binary)
        let removals = model.removals
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                    HStack {
                        Text(count == 1 ? "1 clip" : "\(count) clips").font(Theme.font(14, .semibold))
                        Text("·  \(history.pins.count) pinned")
                        Spacer()
                        if history.bytes > 0 { Text(size + " in memory").monospacedDigit() }
                    }.font(Theme.font(12)).foregroundStyle(Theme.subtle).padding(.horizontal, 5)
                    VStack(spacing: 0) {
                        picker("Maximum history", "square.stack", HistoryLimits.counts, $model.draft.count) { "\($0) clips" }
                        Divider().padding(.leading, 31)
                        picker("Expire after", "timer", HistoryLimits.lifetimes, $model.draft.minutes, duration)
                        Divider().padding(.leading, 31)
                        picker("Memory limit", "memorychip", HistoryLimits.sizes, $model.draft.mebibytes) { "\($0) MiB" }
                    }.settingsGroup()
                    VStack(spacing: 0) {
                        setting("Keep history after quit", icon: "internaldrive") {
                            Toggle("Keep history after quit", isOn: $model.draft.persistent)
                                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        }
                        Divider().padding(.leading, 31)
                        setting("Launch at Login", icon: "power") {
                            if state.loginStatus == .requiresApproval {
                                Button("Approve…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.glass)
                            } else {
                                Toggle("Launch at Login", isOn: Binding(get: { state.loginStatus == .enabled }, set: state.setLaunchAtLogin))
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                                    .help("Changes immediately")
                            }
                        }
                    }.settingsGroup()
                    if clipboard.canImportHistory {
                        VStack(alignment: .leading, spacing: 6) {
                            Button(clipboard.importingHistory ? "Importing…" : "Import Previous History…") {
                                Task { await clipboard.importPreviousHistory() }
                            }
                            .buttonStyle(.link).font(Theme.font(13, .medium))
                            .disabled(clipboard.importingHistory || model.hasChanges)
                            Text(model.hasChanges ? "Save or cancel changes before importing."
                                 : saved.persistent
                                 ? "Import may ask for Keychain access once. Clips are saved locally without encryption. The original archive stays intact."
                                 : "Only pins will be imported and saved without encryption. Import may ask for Keychain access once.")
                                .foregroundStyle(Theme.subtle).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let message = clipboard.importMessage {
                        Text(message).foregroundStyle(Theme.subtle).fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = clipboard.storageError ?? state.loginError {
                        Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if saved.persistent && !model.draft.persistent {
                        Text("Saving deletes unpinned disk copies. They stay in memory until quit or expiry.")
                            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    } else if !clipboard.canImportHistory || model.hasChanges {
                        Text(model.draft.persistent
                             ? "Clips are saved on this Mac without encryption. Pins stay until you remove them."
                             : "Unpinned clips clear on quit. Pins are saved on this Mac without encryption.")
                            .foregroundStyle(Theme.subtle).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(Theme.font(12)).lineSpacing(2).padding(.horizontal, 15).padding(.bottom, 8)
            }.scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 7) {
                if removals > 0 {
                    Label("Saving removes \(removals) \(removals == 1 ? "clip" : "clips") now.", systemImage: "exclamationmark.triangle")
                        .font(Theme.font(12, .medium)).foregroundStyle(.orange)
                }
                HStack(spacing: 8) {
                    Button("Restore Defaults") { model.draft = HistoryLimits() }
                        .font(Theme.font(13)).buttonStyle(.plain).foregroundStyle(Theme.subtle)
                        .disabled(model.draft == HistoryLimits())
                    Spacer(minLength: 0)
                    if model.hasChanges {
                        HStack(spacing: 8) {
                            Button("Cancel") { model.draft = saved }.buttonStyle(.glass)
                            Button(removals > 0 ? "Save & Remove" : "Save Changes") { model.save() }
                                .buttonStyle(.glassProminent).help("Save changes (⌘S)")
                        }.transition(TabMotion.page(8, reduced: reduced))
                    } else {
                        Label(saved.persistent ? "Saved on this Mac" : "Only pins saved", systemImage: saved.persistent ? "internaldrive.fill" : "pin.fill")
                            .font(Theme.font(12, .medium)).foregroundStyle(Theme.subtle)
                            .transition(.opacity)
                    }
                }.controlSize(.regular).frame(height: 28)
                    .animation(TabMotion.content, value: model.hasChanges)
            }.padding(.horizontal, 16).padding(.vertical, compact ? 9 : 13)
                .overlay(alignment: .top) { Rectangle().fill(Theme.edge).frame(height: 0.5) }
        }
    }

    private func setting(_ title: String, icon: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(Theme.subtle).accessibilityHidden(true)
            Text(title).lineLimit(1)
            Spacer(minLength: 3)
            control()
        }.font(Theme.font(14)).frame(height: compact ? 34 : wide ? 48 : 42)
    }

    private func picker(_ title: String, _ icon: String, _ values: [Int], _ selection: Binding<Int>,
                        _ label: @escaping (Int) -> String) -> some View {
        setting(title, icon: icon) {
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { Text(label($0)).tag($0) }
            }.labelsHidden().pickerStyle(.menu).frame(width: 119)
        }
    }

    private func duration(_ minutes: Int) -> String {
        switch minutes {
        case 0: model.draft.persistent ? "Never" : "Until quit"
        case 15: "15 minutes"
        case 60: "1 hour"
        case 360: "6 hours"
        case 1440: "24 hours"
        default: "\(minutes / 1440) days"
        }
    }

    private var ignored: some View {
        let matches = model.matches
        return VStack(spacing: 10) {
            HStack(spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.subtle)
                    TextField("Search apps", text: $model.query).textFieldStyle(.plain).focused($searchingApps)
                        .onAppear { searchingApps = true }
                    if !model.query.isEmpty {
                        Button { model.query = ""; searchingApps = true } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(Theme.subtle).accessibilityLabel("Clear search")
                    }
                }.padding(.horizontal, 12).frame(height: 34).toolbarGlass()
                Button("Add App…", systemImage: "plus") { state.chooseIgnoredApps() }.buttonStyle(.glass).controlSize(.large)
            }
            if let error = model.appError { Text(error).font(Theme.font(12)).foregroundStyle(.orange) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { app in
                        Toggle(isOn: Binding(get: { clipboard.ignoredApps.contains(app.id) }, set: { clipboard.setIgnored(app.id, ignored: $0) })) {
                            HStack(spacing: 9) {
                                if let url = app.url {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22)
                                } else { Image(systemName: "app.dashed").frame(width: 22) }
                                Text(app.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }.padding(.leading, 5).contentShape(Rectangle())
                        }.toggleStyle(.checkbox).frame(height: compact ? 35 : 40).help(app.id)
                        if app.id != matches.last?.id { Divider().padding(.leading, 56) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .settingsGroup().clipShape(.rect(cornerRadius: Theme.card))
            .overlay {
                if matches.isEmpty {
                    if model.loaded { Text("No matching apps").foregroundStyle(Theme.subtle) }
                    else { ProgressView().controlSize(.small) }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text("New copies from checked apps are ignored. Existing clips stay in history.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                Text("\(clipboard.ignoredApps.count) ignored").fixedSize().monospacedDigit()
            }.font(Theme.font(12)).foregroundStyle(Theme.subtle).padding(.horizontal, 4)
        }.padding(.horizontal, 14).padding(.bottom, 14).task { await model.loadApplications() }
    }

    private var about: some View {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return ScrollView {
            VStack(spacing: compact ? 9 : 16) {
                HStack(spacing: 11) {
                    Artwork(icon: true).frame(width: compact ? 55 : 78, height: compact ? 55 : 78).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ClipRoll").font(Theme.font(23, .semibold)).tracking(-0.5)
                        Text("Version \(version)" + (build.map { " (\($0))" } ?? ""))
                            .font(Theme.font(13)).foregroundStyle(Theme.subtle).textSelection(.enabled)
                    }
                    Spacer()
                }
                VStack(spacing: compact ? 5 : 9) {
                    if model.hasShortcut { shortcut("Open history", "⌃⌥V") }
                    shortcut("Preview a clip", "Space")
                    shortcut("Copy a result", "⌘1–9")
                    shortcut("Pin or unpin", "⌘P")
                    shortcut("Add to paste queue", "⌘↩")
                    shortcut("Paste next in another app", "⌃⌥⇧V")
                    shortcut("Toggle settings", "⌘,")
                }.font(Theme.font(13)).padding(.vertical, compact ? 9 : 14).settingsGroup()
                Label("On-device OCR · Local clipboard history", systemImage: "internaldrive")
                    .font(Theme.font(12)).foregroundStyle(Theme.subtle)
            }.padding(.horizontal, 15).padding(.bottom, 12)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private func shortcut(_ action: String, _ key: String) -> some View {
        HStack { Text(action); Spacer(); Hint(key: key, title: "") }
    }

    private var discardPrompt: some View {
        VStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3").font(.system(size: 25)).foregroundStyle(Theme.subtle)
            Text("Discard history changes?").font(Theme.font(19, .semibold))
            Text("Your saved history settings will stay the same.").foregroundStyle(Theme.subtle)
            HStack(spacing: 10) {
                Button("Keep Editing") { model.page = .history; model.confirmDiscard = false }.buttonStyle(.glass)
                Button("Discard", role: .destructive) { state.closeSettings(discarding: true) }.buttonStyle(.glassProminent).tint(.red)
            }.padding(.top, 6)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension View {
    func settingsGroup() -> some View {
        padding(.horizontal, 13)
            .background(Theme.ink.opacity(0.04), in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.edge, lineWidth: 0.5).allowsHitTesting(false))
    }
}
