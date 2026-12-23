import SwiftUI
import UniformTypeIdentifiers

struct SourceLabel: View {
    let source: ClipSource
    private static let icons = NSCache<NSString, NSImage>()

    private var icon: NSImage? {
        let key = source.bundleID as NSString
        if let image = Self.icons.object(forKey: key) { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons.countLimit = 64
        Self.icons.setObject(image, forKey: key)
        return image
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true) }
            else { Image(systemName: "app.dashed").accessibilityHidden(true) }
            Text(verbatim: source.displayName).lineLimit(1).truncationMode(.tail)
        }.font(Theme.font(12)).help(source.displayName)
    }
}

extension Picture {
    func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = ((filename ?? "Image") as NSString).deletingPathExtension + ".png"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { [png] finish in
            finish(png, nil)
            return nil
        }
        return provider
    }
}

extension View {
    @ViewBuilder func imageDrag(_ clip: Clip, state: PanelState) -> some View {
        if case .image(let picture) = clip.content {
            onDrag {
                state.hovered = nil
                return picture.dragProvider()
            }
        } else { self }
    }
}

struct TextActions: View {
    let clip: Clip
    let state: PanelState

    var body: some View {
        if case .text(let text) = clip.content {
            let actions = clip.kind.actions(for: text)
            ForEach(actions.indices, id: \.self) { i in
                let action = actions[i]
                switch action {
                case .copy(let name, _):
                    Button(name, systemImage: "doc.on.doc") { state.perform(action, for: clip) }
                case .open(let name, _):
                    Button(name, systemImage: "arrow.up.right.square") { state.perform(action, for: clip) }
                }
            }
        }
    }
}

struct ClipCell: View {
    let clip: Clip
    let position: Int
    let gallery: Bool
    let selected: Bool
    let state: PanelState
    @Environment(\.colorSchemeContrast) private var contrast
    private var hovered: Bool { state.hovered == clip.id }
    private var compact: Bool { state.layout == .compact }
    private var queued: Int? { state.clipboard.queue.firstIndex(of: clip.id).map { $0 + 1 } }

    var body: some View {
        ZStack(alignment: gallery ? .topTrailing : .trailing) {
            Button {
                if state.selecting || NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                    state.clipboard.toggleQueue(clip)
                } else { state.select(clip) }
            } label: {
                Group {
                    if gallery, case .image(let picture) = clip.content {
                        thumbnail(picture, height: state.layout == .gallery ? 124 : 106)
                            .overlay(alignment: .bottomLeading) {
                                if let source = clip.source {
                                    SourceLabel(source: source).foregroundStyle(.primary)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(.regularMaterial, in: .capsule).padding(6)
                                }
                            }.padding(4)
                    } else { row }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((state.selecting ? "Toggle queue: " : "Copy ") + clip.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .imageDrag(clip, state: state)
            controls.padding(gallery ? 9 : 7)
        }
        .background(Theme.ink.opacity(selected ? 0.085 : hovered ? 0.045 : 0), in: .rect(cornerRadius: Theme.card))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.card, style: .continuous)
                .strokeBorder(queued != nil || (selected && gallery) ? Color.accentColor :
                    selected ? Theme.ink.opacity(contrast == .increased ? 0.75 : 0.12) : .clear,
                    lineWidth: gallery ? 2 : 1).allowsHitTesting(false)
        }
        .onHover { inside in
            if inside && !state.settingsVisible && !state.previewing && !state.confirmingClear { state.hovered = clip.id }
            else if hovered { state.hovered = nil }
        }
        .onDisappear { if hovered { state.hovered = nil } }
        .contextMenu { contextActions }
    }

    private var controls: some View {
        HStack(spacing: 1) {
            if let queued {
                Button { state.clipboard.toggleQueue(clip) } label: {
                    Text("\(queued)").font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 21, minHeight: 21)
                        .background(Color.accentColor, in: .capsule)
                }.accessibilityLabel("Remove number \(queued) from queue").help("Remove from queue")
            } else if state.selecting {
                control("circle", "Add to paste queue") { state.clipboard.toggleQueue(clip) }
            } else {
                if hovered || clip.pinned {
                    control(clip.pinned ? "pin.fill" : "pin", clip.pinned ? "Unpin (⌘P)" : "Pin and save locally (⌘P)") {
                        state.clipboard.togglePin(clip)
                    }
                }
                if hovered || selected {
                    control("eye", "Preview (Space)") { state.preview(clip) }
                } else if !gallery && position <= 9 && !clip.pinned {
                    Text("⌘\(position)").font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.subtle).frame(width: 28).allowsHitTesting(false)
                }
            }
        }.buttonStyle(.plain).foregroundStyle(Theme.ink)
            .background { if gallery && (hovered || selected || clip.pinned || state.selecting) { Capsule().fill(.regularMaterial) } }
    }

    private func control(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 27, height: 27).contentShape(Circle())
        }.help(title).accessibilityLabel(title)
    }

    @ViewBuilder private var contextActions: some View {
        Button("Copy", systemImage: "doc.on.doc") { state.select(clip) }
        Button("Preview", systemImage: "eye") { state.preview(clip) }
        if clip.isImage {
            Button("Extract Text…", systemImage: "text.viewfinder") { state.preview(clip, tool: .text) }
            Button("Resize & Convert…", systemImage: "slider.horizontal.3") { state.preview(clip, tool: .convert) }
        } else { TextActions(clip: clip, state: state) }
        Divider()
        Button(clip.pinned ? "Unpin" : "Pin and Save Locally", systemImage: clip.pinned ? "pin.slash" : "pin") {
            state.clipboard.togglePin(clip)
        }
        Button(queued == nil ? "Add to Paste Queue" : "Remove from Queue", systemImage: "list.number") {
            state.clipboard.toggleQueue(clip)
        }
        Divider()
        Button(clip.pinned ? "Delete Pinned Clip" : "Remove from History", systemImage: "trash", role: .destructive) {
            state.remove(clip)
        }
    }

    private var row: some View {
        HStack(spacing: compact ? 8 : 11) {
            switch clip.content {
            case .image(let picture):
                thumbnail(picture, height: compact ? 29 : 51).frame(width: compact ? 36 : 66)
            case .text(let text):
                Group {
                    if clip.kind == .color, let rgb = TextKind.swatch(text) {
                        Circle().fill(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                            .overlay(Circle().strokeBorder(Theme.edge)).frame(width: 18, height: 18)
                    } else { Image(systemName: clip.kind.symbol).font(.system(size: 15, weight: .medium)) }
                }.foregroundStyle(Theme.subtle).frame(width: 34, height: compact ? 29 : 34)
                    .background(Theme.ink.opacity(0.055), in: .rect(cornerRadius: Theme.thumbnail))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: clip.title.isEmpty ? "Whitespace" : clip.title)
                    .font(Theme.font(14, .medium)).lineLimit(1).truncationMode(clip.isImage ? .middle : .tail)
                if !compact {
                    HStack(spacing: 6) {
                        if let source = clip.source { SourceLabel(source: source); Text("·") }
                        if case .image(let picture) = clip.content { Text(picture.dimensions) }
                        else { Text(clip.kind.rawValue) }
                        Text("·")
                        Text(clip.date, format: .dateTime.hour().minute()).fixedSize()
                    }.font(Theme.font(12)).foregroundStyle(Theme.subtle).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if compact, let source = clip.source {
                SourceLabel(source: source).foregroundStyle(Theme.subtle).frame(maxWidth: 96, alignment: .trailing)
            }
        }.padding(.leading, 10).padding(.trailing, 65).padding(.vertical, compact ? 5 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func thumbnail(_ picture: Picture, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Theme.thumbnail).fill(Theme.ink.opacity(0.055))
            .frame(height: height)
            .overlay {
                ClipImage(picture: picture, maxSide: gallery ? 448 : 180, thumbnail: (state, clip.id))
                    .allowsHitTesting(false)
            }
            .clipShape(.rect(cornerRadius: Theme.thumbnail))
            .overlay(RoundedRectangle(cornerRadius: Theme.thumbnail).strokeBorder(Theme.edge, lineWidth: 0.5))
    }
}
