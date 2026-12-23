import SwiftUI

struct PreviewPanel: View {
    let clip: Clip
    @Bindable var state: PanelState
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 12) {
            header
            if clip.isImage {
                Picker("Image actions", selection: $state.imageTool) {
                    Text("Image").tag(ImageTool.original)
                    Text("Extract text").tag(ImageTool.text)
                    Text("Convert").tag(ImageTool.convert)
                }.labelsHidden().pickerStyle(.segmented)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(clip.id)
                .transition(.opacity)
                .animation(TabMotion.exit, value: clip.id)
                .animation(TabMotion.exit, value: state.imageTool)
                .background(Theme.ink.opacity(0.045))
                .clipShape(.rect(cornerRadius: Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.edge, lineWidth: 0.5).allowsHitTesting(false))
            if let notice = state.clipboard.storageError ?? state.clipboard.notice {
                Text(notice).font(Theme.font(12)).foregroundStyle(Theme.subtle)
            }
            footer
        }.padding(15)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { state.previewing = false } label: {
                Image(systemName: "chevron.left").frame(width: 18, height: 22)
            }.accessibilityLabel("Back to history").help("Back to history")
            Text(clip.isImage ? clip.title : clip.kind.rawValue)
                .font(Theme.font(15, .semibold)).lineLimit(1).truncationMode(.middle)
                .help(clip.isImage ? clip.title : clip.kind.rawValue)
            Spacer(minLength: 0)
            if clip.isImage && state.imageTool == .original {
                ZoomControls(zoom: state.imageZoom)
            }
            Button { state.clipboard.togglePin(clip) } label: {
                Image(systemName: clip.pinned ? "pin.fill" : "pin").frame(width: 18, height: 22)
            }.help(clip.pinned ? "Unpin (⌘P)" : "Pin and save locally (⌘P)")
                .accessibilityLabel(clip.pinned ? "Unpin" : "Pin and save locally")
            Menu {
                TextActions(clip: clip, state: state)
                if clip.isImage && state.imageTool == .original {
                    let actual = state.imageZoom.actualPixels(displayScale: displayScale)
                    if actual > 1 {
                        Button("Actual Pixels", systemImage: "1.magnifyingglass") {
                            state.imageZoom.set(actual, animated: true)
                        }.keyboardShortcut("1")
                    }
                }
                Button(state.clipboard.queue.contains(clip.id) ? "Remove from Queue" : "Add to Paste Queue", systemImage: "list.number") {
                    state.clipboard.toggleQueue(clip)
                }
                Divider()
                Button(clip.pinned ? "Delete Pinned Clip" : "Remove from History", systemImage: "trash", role: .destructive) {
                    state.remove(clip)
                }
            } label: { Image(systemName: "ellipsis").frame(width: 18, height: 22) }
                .menuIndicator(.hidden).accessibilityLabel("Clip actions").help("Clip actions")
        }.buttonStyle(.glass).buttonBorderShape(.circle)
    }

    @ViewBuilder private var content: some View {
        switch clip.content {
        case .image(let picture):
            switch state.imageTool {
            case .original:
                ImagePreview(picture: picture, seed: state.seed, zoom: state.imageZoom)
                    .id(ObjectIdentifier(state.imageZoom))
            case .text: extraction
            case .convert: ConversionOptions(picture: picture, state: state)
            }
        case .text(let text):
            let code = clip.kind == .json || clip.kind == .code
            ScrollView {
                Text(verbatim: text).textSelection(.enabled)
                    .font(code ? .system(size: 13, design: .monospaced) : Theme.font(15)).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }
    }

    @ViewBuilder private var extraction: some View {
        if let text = clip.recognizedText {
            if text.isEmpty {
                Label(clip.recognitionFailed ? "Couldn’t read this image" : "No text found", systemImage: "text.viewfinder")
                    .foregroundStyle(Theme.subtle)
            } else {
                TextEditor(text: Binding(get: { state.draftText ?? text }, set: { state.draftText = $0 }))
                    .scrollContentBackground(.hidden).font(Theme.font(15)).padding(10)
                    .accessibilityLabel("Editable text from image")
            }
        } else {
            Label("Reading text on this Mac…", systemImage: "text.viewfinder").foregroundStyle(Theme.subtle)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let source = clip.source { SourceLabel(source: source) }
                if case .image(let picture) = clip.content {
                    Text("\(picture.dimensions)  ·  \(ByteCountFormatter.string(fromByteCount: Int64(picture.png.count), countStyle: .file))")
                } else { Text(clip.date, format: .dateTime.month(.abbreviated).day().hour().minute()) }
            }.font(Theme.font(12)).foregroundStyle(Theme.subtle).lineLimit(1)
            Spacer(minLength: 0)
            Group {
                switch state.imageTool {
                case .text:
                    Button("Copy text", systemImage: "doc.on.doc") { state.copyExtraction() }
                        .disabled((state.draftText ?? clip.recognizedText ?? "").isEmpty)
                case .convert:
                    if case .image(let picture) = clip.content {
                        Button(state.converting ? "Converting…" : "Copy \(state.format.rawValue)", systemImage: "doc.on.doc") { state.convert() }
                            .disabled(state.converting || state.edge(for: picture) == nil)
                    }
                case .original:
                    Button(clip.isImage ? "Copy image" : "Copy text", systemImage: "doc.on.doc") { state.select(clip) }
                }
            }.font(Theme.font(14, .medium)).buttonStyle(.glassProminent).controlSize(.large).fixedSize()
        }.padding(.horizontal, 3)
    }
}

private struct ConversionOptions: View {
    let picture: Picture
    @Bindable var state: PanelState

    var body: some View {
        let side = Int(max(picture.pixelSize.width, picture.pixelSize.height))
        let limit = state.format == .webP ? min(side, 16_383) : side
        VStack(spacing: 12) {
            Picker("Format", selection: $state.format) {
                ForEach(OutputFormat.allCases, id: \.self) { format in Text(format.rawValue).tag(format) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Text("Longest edge")
                Spacer()
                TextField("\(limit)", text: $state.longestEdge).frame(width: 84)
                    .multilineTextAlignment(.trailing).accessibilityLabel("Longest edge in pixels")
                Text("px").foregroundStyle(Theme.subtle)
            }
            HStack {
                Text("Quality")
                Slider(value: $state.quality, in: 0...1, step: 0.01).accessibilityLabel("Quality")
                Text(state.format == .png ? "Lossless" : state.quality.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 60, alignment: .trailing)
            }.disabled(state.format == .png).opacity(state.format == .png ? 0.55 : 1)
            if let edge = state.edge(for: picture) {
                let scale = CGFloat(edge) / CGFloat(side)
                let width = max(1, Int((picture.pixelSize.width * scale).rounded()))
                let height = max(1, Int((picture.pixelSize.height * scale).rounded()))
                Text("\(width) × \(height) px  ·  " + (state.format == .jpeg ? "White background" : "Transparency preserved"))
                    .foregroundStyle(Theme.subtle)
            } else { Text("Enter a value from 1 to \(limit) px.").foregroundStyle(.orange) }
        }.frame(maxWidth: 400).padding(16).disabled(state.converting)
    }
}
