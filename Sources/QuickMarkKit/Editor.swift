import AppKit

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let canvas: CanvasView
    private static let toolsItem = NSToolbarItem.Identifier("tools")

    init(document: ImageDocument) {
        canvas = CanvasView(document: document)

        // Open at the image's point size, shrunk to fit the screen. Below about 415pt wide the
        // toolbar pushes the tool picker into its overflow menu, so small images get letterboxed.
        let markup = document.markup!
        let size = CGSize(width: markup.size.width / markup.scale, height: markup.size.height / markup.scale)
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let fit = min(1, screen.width * 0.9 / size.width, (screen.height * 0.9 - 60) / size.height)
        let minSize = CGSize(width: 430, height: 200)
        let contentSize = CGSize(width: max(minSize.width, size.width * fit), height: max(minSize.height, size.height * fit))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: contentSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = canvas
        window.contentMinSize = minSize
        super.init(window: window)

        let toolbar = NSToolbar(identifier: "editor")
        toolbar.delegate = self
        toolbar.centeredItemIdentifiers = [Self.toolsItem]
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        window.setContentSize(contentSize)  // Adding the toolbar grew the content, which letterboxed the image.
        window.center()
        window.delegate = self
        window.makeFirstResponder(canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        document?.undoManager
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.toolsItem] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.toolsItem] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let picker = NSSegmentedControl(
            images: Tool.allCases.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title)! },
            trackingMode: .selectOne, target: self, action: #selector(selectTool(_:)))
        for tool in Tool.allCases {
            picker.setToolTip("\(tool.title) (\(tool.key.uppercased()))", forSegment: tool.rawValue)
        }
        picker.selectedSegment = canvas.tool.rawValue
        picker.refusesFirstResponder = true  // Keep keyboard focus on the canvas.
        self.picker = picker
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = picker
        return item
    }

    weak var picker: NSSegmentedControl?

    private func select(_ tool: Tool) {
        canvas.tool = tool
        picker?.selectedSegment = tool.rawValue
    }

    /// Sender is a Tools menu item (tag) or the toolbar picker (selected segment).
    @objc func selectTool(_ sender: Any?) {
        let index = (sender as? NSSegmentedControl)?.selectedSegment ?? (sender as? NSMenuItem)?.tag ?? 0
        select(Tool(rawValue: index) ?? .box)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(selectTool(_:)) { item.state = item.tag == canvas.tool.rawValue ? .on : .off }
        return true
    }
}

final class CanvasView: NSView {
    private unowned let document: ImageDocument
    var tool = Tool.box
    /// Nil when idle. Set on mouse down; the tool stays fixed until mouse up.
    /// The pointer is where the mouse last was, unsnapped.
    private var gesture: (tool: Tool, start: CGPoint, pointer: CGPoint)?
    /// The shape being drawn, shown but not yet committed.
    private(set) var drawing: Shape?

    init(document: ImageDocument) {
        self.document = document
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }  // Drags draw; they never move the window.
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    /// Maps image pixels into the view: fitted and centred.
    var imageToView: CGAffineTransform {
        let size = document.markup.size
        let s = min(bounds.width / size.width, bounds.height / size.height)
        return CGAffineTransform(translationX: (bounds.width - size.width * s) / 2,
                                 y: (bounds.height - size.height * s) / 2)
            .scaledBy(x: s, y: s)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.concatenate(imageToView)
        ctx.interpolationQuality = .high
        document.markup.draw(in: ctx, extra: drawing)
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(imageToView.inverted())
    }

    override func mouseDown(with event: NSEvent) {
        let start = imagePoint(event)
        gesture = (tool, start, start)
        drawing = tool == .pen ? .pen([start]) : nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (tool, start, _) = gesture else { return }
        let point = imagePoint(event)
        gesture!.pointer = point
        let rect = CGRect(x: start.x, y: start.y, width: point.x - start.x, height: point.y - start.y).standardized
        switch tool {
        case .box: drawing = .box(rect)
        case .fill: drawing = .fill(rect)
        case .line, .arrow: drawing = Self.straight(tool, start, point, snap: event.modifierFlags.contains(.shift))
        case .pen: if case .pen(let points) = drawing { drawing = .pen(points + [point]) }
        }
        needsDisplay = true
    }

    /// Pressing or releasing Shift mid-line re-snaps it without waiting for the mouse to move.
    override func flagsChanged(with event: NSEvent) {
        guard drawing != nil, let (tool, start, pointer) = gesture, tool == .line || tool == .arrow
        else { return super.flagsChanged(with: event) }
        drawing = Self.straight(tool, start, pointer, snap: event.modifierFlags.contains(.shift))
        needsDisplay = true
    }

    /// A line or arrow from start to point. With Shift, it snaps to horizontal or vertical, whichever is nearer.
    private static func straight(_ tool: Tool, _ start: CGPoint, _ point: CGPoint, snap: Bool) -> Shape {
        let end = !snap ? point : abs(point.x - start.x) >= abs(point.y - start.y)
            ? CGPoint(x: point.x, y: start.y) : CGPoint(x: start.x, y: point.y)
        return tool == .arrow ? .arrow(start, end) : .line(start, end)
    }

    /// Commits the shape. A box, filled box, line or arrow clicked without dragging draws nothing.
    override func mouseUp(with event: NSEvent) {
        let shape = drawing
        gesture = nil
        drawing = nil
        needsDisplay = true
        if let shape { document.setShapes(document.markup.shapes + [shape]) }
    }
}
