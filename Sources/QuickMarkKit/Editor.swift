import AppKit

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let canvas: CanvasView
    private static let toolsItem = NSToolbarItem.Identifier("tools")

    init(document: ImageDocument) {
        canvas = CanvasView(document: document)

        // Open at the image's point size, shrunk to fit the screen. Below about 445pt wide the
        // toolbar pushes the tool picker into its overflow menu, so small images get letterboxed.
        let markup = document.markup!
        let size = CGSize(width: markup.size.width / markup.scale, height: markup.size.height / markup.scale)
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let fit = min(1, screen.width * 0.9 / size.width, (screen.height * 0.9 - 60) / size.height)
        let minSize = CGSize(width: 460, height: 200)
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
        // Marks are sized for the size the image opens at, and keep that size as the window resizes.
        document.markup.markScale = 1 / canvas.imageToView.a
        window.center()
        window.delegate = self
        window.makeFirstResponder(canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Commits text still being typed, so the copy made on close includes it. By the time the
    /// document closes, this window has already left it.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.endTyping()
        return true
    }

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
        canvas.endTyping()
        canvas.tool = tool
        picker?.selectedSegment = tool.rawValue
    }

    /// Sender is a Tools menu item (tag) or the toolbar picker (selected segment).
    @objc func selectTool(_ sender: Any?) {
        let index = (sender as? NSSegmentedControl)?.selectedSegment ?? (sender as? NSMenuItem)?.tag ?? 0
        select(Tool(rawValue: index) ?? .box)
    }

    /// While typing, the tool items are disabled, so their unmodified keys type instead.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(selectTool(_:)) else { return true }
        item.state = item.tag == canvas.tool.rawValue ? .on : .off
        return canvas.typing == nil
    }
}

final class CanvasView: NSView, NSTextViewDelegate {
    private unowned let document: ImageDocument
    var tool = Tool.pen {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    /// Nil when idle. Set on mouse down; the tool stays fixed until mouse up.
    /// The pointer is where the mouse last was, unsnapped.
    private var gesture: (tool: Tool, start: CGPoint, pointer: CGPoint)?
    /// The shape being drawn, shown but not yet committed.
    private(set) var drawing: Shape?
    /// Nil unless typing. The text is typed into a text view over the canvas, with its own undo,
    /// and committed as one shape with its top-left at `origin` (image pixels).
    private(set) var typing: (origin: CGPoint, view: NSTextView, undo: UndoManager)?

    init(document: ImageDocument) {
        self.document = document
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }  // Drags draw; they never move the window.
    override func resetCursorRects() { addCursorRect(bounds, cursor: tool == .text ? .iBeam : .crosshair) }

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
        if typing != nil { return endTyping() }  // Clicking away from the text commits it.
        let start = imagePoint(event)
        if tool == .text { return beginTyping(at: start) }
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
        case .text: break  // Typing starts on mouse down; it never has a gesture.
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
    /// Text is committed by `endTyping` instead.
    override func mouseUp(with event: NSEvent) {
        let shape = drawing
        gesture = nil
        drawing = nil
        needsDisplay = true
        if let shape { document.setShapes(document.markup.shapes + [shape]) }
    }

    // MARK: Typing

    /// Starts typing with the first line's middle at `point`, so the caret is centred on the click.
    private func beginTyping(at point: CGPoint) {
        let font = Markup.textAttributes(scale: document.markup.markScale)[.font] as! NSFont
        // TextKit 1 lays out as soon as it's asked, and with the line height Markup draws with.
        let view = NSTextView(usingTextLayoutManager: false)
        view.delegate = self
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer!.lineFragmentPadding = 0
        view.textContainer!.widthTracksTextView = false
        view.textContainer!.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isHorizontallyResizable = true
        view.minSize = CGSize(width: 2, height: 0)  // Room for the caret before anything is typed.
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        addSubview(view)
        typing = (CGPoint(x: point.x, y: point.y + (font.ascender - font.descender) / 2), view, UndoManager())
        layoutTyping()
        window?.makeFirstResponder(view)
    }

    /// Sizes the text view to its text, in the view-scaled font, and pins its top-left to the text's origin.
    private func layoutTyping() {
        guard let (origin, view, _) = typing else { return }
        let attributes = Markup.textAttributes(scale: document.markup.markScale * imageToView.a)
        view.font = attributes[.font] as? NSFont
        view.textColor = attributes[.foregroundColor] as? NSColor
        view.insertionPointColor = view.textColor!
        view.typingAttributes = attributes
        view.sizeToFit()
        let topLeft = origin.applying(imageToView)
        view.setFrameOrigin(CGPoint(x: topLeft.x, y: topLeft.y - view.frame.height))
    }

    /// Commits the text being typed, if any. Empty or blank text draws nothing.
    func endTyping() {
        guard let (origin, view, _) = typing else { return }
        typing = nil
        window?.makeFirstResponder(self)
        view.removeFromSuperview()
        needsDisplay = true
        guard !view.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        document.setShapes(document.markup.shapes + [.text(origin, view.string)])
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutTyping()
    }

    func textDidChange(_ notification: Notification) { layoutTyping() }

    func undoManager(for view: NSTextView) -> UndoManager? { typing?.undo }

    /// Return and Escape commit. Option+Return starts a new line.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(insertNewline(_:)) || selector == #selector(cancelOperation(_:)) else { return false }
        endTyping()
        return true
    }
}
