import SwiftUI

struct ShelfView: View {
    @Environment(AppServices.self) private var services
    @State private var airDropTargeted = false
    @State private var shelfTargeted = false

    private var shelf: ShelfStore { services.shelf }

    var body: some View {
        HStack(spacing: 12) {
            airDropZone.frame(width: 150)
            shelfZone
        }
        .onChange(of: airDropTargeted || shelfTargeted) { _, targeted in if targeted { Haptics.tap(services.settings) } }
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
        .onDrop(of: [.fileURL], isTargeted: $airDropTargeted) { providers in
            Task { AirDropService.send(await FileDrop.urls(from: providers)) }
            return true
        }
    }

    private var shelfZone: some View {
        Group {
            if shelf.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text("Drop files here").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) { ForEach(shelf.items) { ShelfItemView(item: $0) } }.padding(.horizontal, 10)
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: .infinity)
                    HStack {
                        Text("^[\(shelf.items.count) file](inflect: true)").foregroundStyle(.secondary)
                        Spacer()
                        Button("AirDrop All") { AirDropService.send(shelf.items.map(\.url)) }
                        Button("Clear") { shelf.removeAll() }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
                }
            }
        }
        .modifier(DropZone(targeted: shelfTargeted))
        .onDrop(of: [.fileURL], isTargeted: $shelfTargeted) { providers in
            Task { shelf.add(await FileDrop.urls(from: providers)) }
            return true
        }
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
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: item.thumbnail ?? NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().scaledToFit().frame(width: 52, height: 52)
            Text(item.name).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
        }
        .padding(6)
        .frame(width: 84)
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
