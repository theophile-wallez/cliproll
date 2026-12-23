import SwiftUI

struct HistoryList: View {
    let state: PanelState
    @Environment(\.fadeTabs) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private func travel(from: Filter, to: Filter) -> CGFloat {
        guard !reduceMotion, from != to else { return 0 }
        let forward = to.rawValue > from.rawValue
        return forward == (layoutDirection == .leftToRight) ? 12 : -12
    }

    var body: some View {
        let clips = state.results
        let tab = state.filter
        let dx = travel(from: state.tabOrigin ?? tab, to: tab)
        ZStack {
            if clips.isEmpty {
                empty.transition(.opacity)
            } else {
                // Filters share one list so a clip can't crossfade over itself.
                // Only replace the surface when switching between rows and tiles.
                let columns = state.columns
                results(clips, columns: columns, tab: tab)
                    .id(columns)
                    .transition(.asymmetric(insertion: .offset(x: dx).combined(with: TabMotion.fade), removal: TabMotion.fade))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(state.tabOrigin == nil ? nil : TabMotion.content, value: tab)
    }

    // A filter change can leave the same first result selected. Handle both
    // changes together so selection scrolling never overrides a return to top.
    private struct ScrollTarget: Equatable {
        let tab: Filter
        let selected: Clip.ID?
    }

    private func results(_ clips: [Clip], columns: Int, tab: Filter) -> some View {
        let selected = state.current?.id
        let gallery = columns > 1
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: gallery ? 8 : 3) {
                    ForEach(clips.enumerated(), id: \.element.id) { index, clip in
                        ClipCell(clip: clip, position: index + 1, gallery: gallery, selected: clip.id == selected, state: state)
                            .id(clip.id)
                            .transition(TabMotion.fade)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 3)
                .id(VerticalEdge.top)
            }
            .scrollIndicators(.automatic)
            .transaction(value: tab) { transaction in
                // Don't anchor to a clip in the previous filter or animate rows
                // rearranging when the user prefers reduced motion.
                transaction.scrollContentOffsetAdjustmentBehavior = .disabled
                if reduceMotion { transaction.animation = nil }
            }
            .onChange(of: ScrollTarget(tab: tab, selected: selected), initial: true) {
                if selected == clips.first?.id {
                    withTransaction(Transaction(animation: nil)) { proxy.scrollTo(VerticalEdge.top, anchor: .top) }
                } else if let selected { proxy.scrollTo(selected) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            if !state.query.isEmpty {
                Image(systemName: "magnifyingglass").font(.system(size: 30)).padding(.bottom, 10)
                    .foregroundStyle(Theme.subtle)
                Text("No matches").font(Theme.font(19, .semibold))
                Button("Reset search") { state.query = ""; state.pinsOnly = false; state.chooseTab(.all, fromPointer: true) }.buttonStyle(.glass)
            } else if state.pinsOnly {
                Image(systemName: "pin").font(.system(size: 28)).foregroundStyle(Theme.subtle)
                Text("No pins here").font(Theme.font(19, .semibold))
                Text("Use ⌘P to keep a clip after you quit.").foregroundStyle(Theme.subtle)
                Button("Show all clips") { state.pinsOnly = false }.buttonStyle(.glass).padding(.top, 6)
            } else {
                Artwork().frame(width: 106, height: 106).accessibilityHidden(true)
                // The tallest caption sizes the stack. The shared artwork never moves.
                ZStack(alignment: .top) {
                    ForEach(Filter.allCases, id: \.self) { tab in
                        let active = tab == state.filter
                        let entry = reduceMotion ? TabMotion.content : TabMotion.slide
                        caption(for: tab)
                            .offset(x: travel(from: state.filter, to: tab))
                            .opacity(active ? 1 : 0)
                            .animation(state.tabOrigin == nil ? nil : (active ? entry : TabMotion.exit), value: active)
                            .accessibilityHidden(!active)
                    }
                }.allowsHitTesting(false)
            }
        }
    }

    private func caption(for tab: Filter) -> some View {
        let copy = switch tab {
        case .all: ("Ready when you copy", "Copy text or an image to see it here.\nPin favorites with ⌘P.")
        case .images: ("No images yet", "Copy a picture or use ⌃⇧⌘4 to copy a screenshot.")
        case .text: ("No text yet", "Copy some text to see it here.")
        }
        return VStack(spacing: 8) {
            Text(copy.0).font(Theme.font(19, .semibold))
            Text(copy.1).foregroundStyle(Theme.subtle).multilineTextAlignment(.center).lineSpacing(2).frame(width: 260)
        }
    }
}

// Serial ImageIO work bounds peak decode memory even during a fast scroll.
private actor RasterDecoder {
    static let shared = RasterDecoder()

    func render(_ picture: Picture, maxSide: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool { try? picture.render(maxSide: maxSide) }
    }
}

@MainActor final class CellRaster: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var failed = false

    func load(_ picture: Picture, maxSide: Int) async {
        let result = await RasterDecoder.shared.render(picture, maxSide: maxSide)
        guard !Task.isCancelled else { return }
        image = result
        failed = result == nil
    }

    func releaseImage() {
        image = nil
        failed = false
    }
}

struct ClipImage: View {
    let picture: Picture
    let maxSide: Int
    var seed: CGImage?
    var thumbnail: (PanelState, Clip.ID)?
    @StateObject private var raster = CellRaster()

    var body: some View {
        Color.clear.overlay {
            if let image = raster.image ?? seed {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    .aspectRatio(contentMode: thumbnail != nil ? .fill : .fit)
            } else if raster.failed {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.subtle)
            }
        }
        .task(id: maxSide) {
            await raster.load(picture, maxSide: maxSide)
            if !Task.isCancelled, let (state, id) = thumbnail, let image = raster.image {
                state.setThumbnail(image, for: id)
            }
        }
        .onDisappear {
            if let (state, id) = thumbnail, let image = raster.image { state.releaseThumbnail(image, for: id) }
            raster.releaseImage()
        }
    }
}
