import SwiftUI

struct ShelfView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var turnsFiles: Bool
    /// Files on their way out after Clear.
    @State private var leaving: Set<ShelfItem.ID> = []

    private var shelf: ShelfStore { services.shelf }
    private var airDropTargeted: Bool { services.dropZone == .airDrop }
    private var shelfTargeted: Bool { services.dropZone == .shelf }

    var body: some View {
        HStack(spacing: ShelfZone.spacing) {
            airDropZone.frame(width: ShelfZone.airDropWidth)
            shelfZone
        }
        .onChange(of: shelf.items.count > FileRow.page, initial: true) { turnsFiles = $1 }
        .onAppear { shelf.loadThumbnails() }
        .onDisappear { shelf.releaseThumbnails() }
    }

    private var airDropZone: some View {
        Button { AirDropService.chooseFiles() } label: {
            VStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 52, height: 52)
                    .background(airDropTargeted ? Color.blue : .white.opacity(0.14), in: .circle)
                Text("AirDrop").font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(DropZone(targeted: airDropTargeted))
        }
        .buttonStyle(.plain)
    }

    private var shelfZone: some View {
        // Not a group: while the files make room for the hint, both are here.
        ZStack {
            if shelf.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text("Drop files here").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
            } else {
                VStack(spacing: 0) {
                    FileRow(files: services.settings.shelfOrder == .oldestFirst ? shelf.items : shelf.items.reversed(),
                            newest: services.settings.shelfOrder == .oldestFirst ? .trailing : .leading, leaving: leaving)
                    HStack {
                        Text("^[\(shelf.items.count) file](inflect: true)").foregroundStyle(.secondary)
                        Spacer()
                        Button("AirDrop All") { AirDropService.send(shelf.items.map(\.url)) }
                        Button("Clear", action: clear)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
                    .frame(height: ShelfZone.buttonsHeight, alignment: .bottom)
                    .opacity(leaving.isEmpty ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: leaving.isEmpty)
                }
                .allowsHitTesting(leaving.isEmpty)
            }
        }
        .modifier(DropZone(targeted: shelfTargeted))
    }

    /// The files shrink away one after the other, then the hint takes their place.
    /// Only what was here at the click goes: a file dropped meanwhile stays.
    private func clear() {
        guard leaving.isEmpty else { return }
        Haptics.tap(services.settings)
        let files = shelf.items
        leaving = Set(files.map(\.id))
        Task {
            try? await Task.sleep(for: .seconds(Leaving.time(files: FileRow.page)))
            withAnimation(.smooth(duration: 0.3)) { shelf.remove(files) }
            leaving = []
        }
    }
}

/// Four files at a time once there are more. Swipes stop at a file, the arrows turn a whole page,
/// and every file that passes gives a tap.
private struct FileRow: View {
    @Environment(AppServices.self) private var services
    let files: [ShelfItem]
    /// The end where new files arrive.
    let newest: Edge
    let leaving: Set<ShelfItem.ID>
    @State private var position = ScrollPosition(edge: .leading)
    /// Index of the leftmost file, read from the scroll offset.
    @State private var first = 0
    /// Distance from one file to the next.
    @State private var step: CGFloat = 0
    /// An arrow or a new file moves the row. The files passing then give no taps of their own.
    @State private var isAnimating = false

    static let page = 4
    private static let spacing: CGFloat = 6
    private var isPaged: Bool { files.count > Self.page }
    private var last: Int { max(0, files.count - Self.page) }

    var body: some View {
        HStack(spacing: 0) {
            if isPaged { arrow("chevron.left", "Previous files", -Self.page) }
            ScrollView(.horizontal) {
                // Not lazy: that one guesses where it starts, and the row stood a few points off.
                HStack(spacing: Self.spacing) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        ShelfItemView(item: file)
                            .modifier(Leaving(leaves: leaving.contains(file.id), place: min(max(index - first, 0), Self.page - 1)))
                            .containerRelativeFrame(.horizontal) { [isPaged] width, _ in
                                isPaged ? (width - Self.spacing * CGFloat(Self.page - 1)) / CGFloat(Self.page) : ShelfItemView.width
                            }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .contentMargins(.horizontal, isPaged ? 0 : 10, for: .scrollContent)
            .scrollIndicators(.never)
            .scrollDisabled(!isPaged)
            .scrollPosition($position)
            .scrollTargetBehavior(FileStops(spacing: Self.spacing, count: Self.page))
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                let step = (geometry.containerSize.width + Self.spacing) / CGFloat(Self.page)
                return CGPoint(x: step, y: step > 0 ? (geometry.contentOffset.x / step).rounded() : 0)
            } action: { _, new in
                step = new.x
                let index = min(max(Int(new.y), 0), last)
                guard index != first else { return }
                first = index
                if !isAnimating { Haptics.detent(services.settings) }
            }
            .onScrollPhaseChange { _, phase in isAnimating = phase == .animating }
            if isPaged { arrow("chevron.right", "Next files", Self.page) }
        }
        .frame(maxHeight: .infinity)
        // A file that was just let go here has to be in sight.
        .onChange(of: files.count) { old, new in
            if new > old { withAnimation(.smooth(duration: 0.35)) { position.scrollTo(edge: newest) } }
        }
        .onChange(of: newest) { position.scrollTo(edge: .leading) }
    }

    private func arrow(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        let isAtEnd = offset < 0 ? first == 0 : first >= last
        return Button {
            Haptics.detent(services.settings)
            withAnimation(.smooth(duration: 0.35)) { position.scrollTo(x: CGFloat(min(max(first + offset, 0), last)) * step) }
        } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                .padding(.horizontal, 16).frame(maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isAtEnd)
        .opacity(!leaving.isEmpty ? 0 : isAtEnd ? 0.3 : 1)
        .animation(.easeOut(duration: 0.2), value: leaving.isEmpty)
        .accessibilityLabel(label)
    }
}

/// A file shrinks and fades, a moment after the one to its left.
private struct Leaving: ViewModifier {
    let leaves: Bool, place: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let duration = 0.2, delay = 0.04

    /// Until the last one is gone.
    static func time(files: Int) -> Double { duration + delay * Double(files - 1) }

    func body(content: Content) -> some View {
        content
            .scaleEffect(leaves && !reduceMotion ? 0.4 : 1)
            .blur(radius: leaves && !reduceMotion ? 6 : 0)
            .opacity(leaves ? 0 : 1)
            .animation(leaves ? .easeIn(duration: Self.duration).delay(Self.delay * Double(place)) : nil, value: leaves)
    }
}

/// Swipes come to rest with a file at the left edge.
private struct FileStops: ScrollTargetBehavior {
    let spacing: CGFloat, count: Int

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let step = (context.containerSize.width + spacing) / CGFloat(count)
        guard step > 0 else { return }
        target.rect.origin.x = (target.rect.minX / step).rounded() * step
    }
}

private struct DropZone: ViewModifier {
    let targeted: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .background(targeted ? Color.blue.opacity(0.18) : .white.opacity(0.04), in: shape)
            .overlay(shape.strokeBorder(targeted ? Color.blue : .white.opacity(0.22),
                                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 5])))
            .contentShape(shape)
            .animation(.easeOut(duration: 0.15), value: targeted)
    }
}

private struct ShelfItemView: View {
    @Environment(AppServices.self) private var services
    let item: ShelfItem
    static let width: CGFloat = 84
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: item.thumbnail ?? NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().scaledToFit().frame(width: 52, height: 52)
            Text(item.name).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
        }
        .padding(6)
        .frame(width: Self.width)
        .background(.white.opacity(hovering ? 0.1 : 0), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            DragSource(url: item.url, image: item.thumbnail,
                       onClick: { QuickLookController.shared.toggle(item.url) },
                       onDrag: { services.shelfDrag(active: $0) })
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button { services.shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).symbolRenderingMode(.palette).foregroundStyle(.white, .gray)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.name)")
            }
        }
        .onHover { hovering = $0 }
        .help(item.name)
    }
}

/// AppKit drag source: unlike `onDrag` it reports when the session ends.
private struct DragSource: NSViewRepresentable {
    let url: URL
    let image: NSImage?
    let onClick: () -> Void
    let onDrag: (Bool) -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.url = url
        view.image = image
        view.onClick = onClick
        view.onDrag = onDrag
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(url.lastPathComponent)
    }

    final class SourceView: NSView, NSDraggingSource {
        var url: URL?
        var image: NSImage?
        var onClick: (() -> Void)?
        var onDrag: ((Bool) -> Void)?
        private var origin: CGPoint?

        override var acceptsFirstResponder: Bool { true }
        override var needsPanelToBecomeKey: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func accessibilityPerformPress() -> Bool { onClick?(); return true }
        override func mouseDown(with event: NSEvent) { origin = event.locationInWindow; window?.makeFirstResponder(self) }
        override func mouseUp(with event: NSEvent) { if origin != nil { onClick?() }; origin = nil }

        override func keyDown(with event: NSEvent) {
            if event.charactersIgnoringModifiers == " " { onClick?() } else { super.keyDown(with: event) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin, let url, hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) > 4 else { return }
            self.origin = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let side: CGFloat = 52
            item.setDraggingFrame(CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side),
                                  contents: image ?? NSWorkspace.shared.icon(forFile: url.path))
            onDrag?(true)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        /// No `.move`: the shelf only holds references, so the original stays in place.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .link, .generic] : .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { onDrag?(false) }
    }
}
