import AppKit
import QuartzCore
import SwiftUI

/// Hover-only tab close control. The rect is painted over the row, so the title stays put.
enum TabCloseMetrics {
    static let side: CGFloat = 16
    static let trailingInset: CGFloat = 4
    /// 16×16 in a 28pt row keeps the same proportion as a 24×24 control with an 8pt radius.
    static let cornerRadius: CGFloat = 5
    /// Matches the sidebar row hover fill: ease-in-out over 0.14s.
    static let fadeDuration: TimeInterval = 0.14

    static func frame(in bounds: CGRect, centerY: CGFloat? = nil) -> CGRect {
        CGRect(
            x: bounds.maxX - trailingInset - side,
            y: (centerY ?? bounds.midY) - side / 2,
            width: side,
            height: side
        )
    }
}

/// Painted inside the tab hit view. `hitTest` returns nil so the row keeps the click.
final class TabCloseChromeView: NSView {
    var isHot = false { didSet { if isHot != oldValue { updatePlate(animated: true) } } }
    var isPressed = false { didSet { if isPressed != oldValue { updatePlate(animated: false) } } }
    var onPress: (() -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = TabCloseMetrics.cornerRadius
        layer?.cornerCurve = .continuous
        alphaValue = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Close Tab")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    /// The hover plate is the layer's background so it can fade with the row hover; a press shows at once.
    private func updatePlate(animated: Bool) {
        guard let layer else { return }
        var color = NSColor.clear.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.withAlphaComponent(self.isPressed ? 0.20 : (self.isHot ? 0.10 : 0)).cgColor
        }
        let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        layer.removeAnimation(forKey: "plate")
        layer.backgroundColor = color
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = from
        fade.toValue = color
        fade.duration = TabCloseMetrics.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "plate")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePlate(animated: false)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let label = NSColor.labelColor.usingColorSpace(.sRGB) ?? .labelColor
        let glyph = label.withAlphaComponent(label.alphaComponent * SidebarIconStyle.opacity)
        let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        guard let symbol = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        let side: CGFloat = 9
        let target = NSRect(
            x: (bounds.width - side) / 2,
            y: (bounds.height - side) / 2,
            width: side,
            height: side
        )
        let tinted = NSImage(size: target.size, flipped: true) { rect in
            symbol.draw(
                in: rect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
            glyph.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        tinted.draw(
            in: target,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }
}

// MARK: - Row hit target / drag source / middle-click

struct TabRowHitRepresentable: NSViewRepresentable {
    let windowID: UUID
    let tabID: UUID?
    var listRowID: UUID?
    let title: String
    let symbol: TerminalProgramIcon
    let onSelect: () -> Void
    var onModifiedSelect: ((Bool, Bool) -> Void)?
    var onPrepareDrag: (() -> Void)?
    let onClose: () -> Void
    let onHover: (Bool) -> Void
    var splitWithActiveEnabled = false
    var onSplitWithActive: (() -> Void)?
    var onUnsplit: (() -> Void)?
    var onArchive: (() -> Void)?
    var onReopen: (() -> Void)?
    var onRename: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onNewFolder: (() -> Void)?
    var onRemoveFromFolder: (() -> Void)?
    var onDeleteFolder: (() -> Void)?
    var folderDestinations: [(title: String, handler: () -> Void)] = []
    var allowsDrag = true
    var fillsHeight = false
    var closeButtonEnabled = true
    var closeButtonCenterYFromTop: CGFloat?
    var isFolder = false

    func makeNSView(context: Context) -> TabRowHitNSView {
        TabRowHitNSView()
    }

    func updateNSView(_ nsView: TabRowHitNSView, context: Context) {
        nsView.windowID = windowID
        nsView.tabID = tabID
        nsView.listRowID = listRowID
        nsView.titleText = title
        nsView.symbol = symbol
        nsView.onSelect = onSelect
        nsView.onModifiedSelect = onModifiedSelect
        nsView.onPrepareDrag = onPrepareDrag
        nsView.onClose = onClose
        nsView.onHover = onHover
        nsView.splitWithActiveEnabled = splitWithActiveEnabled
        nsView.onSplitWithActive = onSplitWithActive
        nsView.onUnsplit = onUnsplit
        nsView.onArchive = onArchive
        nsView.onReopen = onReopen
        nsView.onRename = onRename
        nsView.onDoubleClick = onDoubleClick
        nsView.onNewFolder = onNewFolder
        nsView.onRemoveFromFolder = onRemoveFromFolder
        nsView.onDeleteFolder = onDeleteFolder
        nsView.folderDestinations = folderDestinations
        nsView.allowsDrag = allowsDrag
        nsView.fillsHeight = fillsHeight
        nsView.closeButtonEnabled = closeButtonEnabled
        nsView.closeButtonCenterYFromTop = closeButtonCenterYFromTop
        nsView.isFolder = isFolder
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TabRowHitNSView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width ?? nsView.bounds.width,
            height: fillsHeight ? (proposal.height ?? ShellMetrics.sidebarRowHeight) : min(proposal.height ?? ShellMetrics.sidebarRowHeight, ShellMetrics.sidebarRowHeight)
        )
    }
}

/// `NSDraggingSession` has no public initializer, so formation goes through
/// this seam; tests drive it without opening a real on-screen drag.
protocol TabDragFormationCarrying: AnyObject {
    var draggingFormation: NSDraggingFormation { get set }
}

extension NSDraggingSession: TabDragFormationCarrying {}

final class TabRowHitNSView: NSView, NSDraggingSource {
    var windowID = UUID()
    var tabID: UUID?
    var listRowID: UUID?
    var titleText = ""
    var symbol: TerminalProgramIcon = .terminal
    var onSelect: (() -> Void)?
    var onModifiedSelect: ((Bool, Bool) -> Void)?
    var onPrepareDrag: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var splitWithActiveEnabled = false
    var onSplitWithActive: (() -> Void)?
    var onUnsplit: (() -> Void)?
    var onArchive: (() -> Void)?
    var onReopen: (() -> Void)?
    var onRename: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onNewFolder: (() -> Void)?
    var onRemoveFromFolder: (() -> Void)?
    var onDeleteFolder: (() -> Void)?
    var folderDestinations: [(title: String, handler: () -> Void)] = []
    var allowsDrag = true
    var fillsHeight = false
    var closeButtonEnabled = true {
        didSet {
            if closeButtonEnabled != oldValue {
                updateCloseChrome()
            }
        }
    }
    var closeButtonCenterYFromTop: CGFloat?
    var isFolder = false

    private var mouseDownEvent: NSEvent?
    private var didStartDrag = false
    private var suppressMouseUpSelection = false
    private var closeArmed = false
    private var hovering = false
    private var registered = false
    private var showsCloseButton = false
    private var closeFadeToken = 0
    private let closeChrome = TabCloseChromeView(frame: .zero)
    private var hoverSync: DispatchWorkItem?
    private var activePayload: TabDragPayload?

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
        postsFrameChangedNotifications = true
        installCloseChrome()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
        postsFrameChangedNotifications = true
        installCloseChrome()
    }

    private func installCloseChrome() {
        closeChrome.alphaValue = 0
        closeChrome.isHidden = true
        closeChrome.onPress = { [weak self] in self?.onClose?() }
        addSubview(closeChrome)
    }

    func updateCloseChrome() {
        positionCloseChrome()
        let show = showsTabCloseButton && TabDragCoordinator.shared.hoveredRowKey == rowKey
        closeChrome.isHot = TabDragCoordinator.shared.closeHoverKey == rowKey
        closeChrome.isPressed = TabDragCoordinator.shared.closePressKey == rowKey
        fadeCloseButton(toVisible: show)
    }

    /// Fades with the row hover fill. The title is not in this view, so opacity cannot shift it.
    private func fadeCloseButton(toVisible show: Bool) {
        guard show != showsCloseButton else { return }
        showsCloseButton = show
        closeFadeToken += 1
        let token = closeFadeToken
        let target: CGFloat = show ? 1 : 0
        closeChrome.isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = TabCloseMetrics.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.closeChrome.animator().alphaValue = target
        } completionHandler: { [weak self] in
            guard let self, self.closeFadeToken == token, !self.showsCloseButton else { return }
            self.closeChrome.alphaValue = 0
            self.closeChrome.isHidden = true
        }
    }

    func closeFrame() -> CGRect {
        let centerY = closeButtonCenterYFromTop.map { isFlipped ? $0 : bounds.height - $0 }
        return TabCloseMetrics.frame(in: bounds, centerY: centerY)
    }

    private func positionCloseChrome() {
        closeChrome.frame = closeFrame()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        positionCloseChrome()
    }

    var isShowingCloseButton: Bool { showsCloseButton }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            TabDragCoordinator.shared.registerRow(self)
            if !registered {
                registerForDraggedTypes([.prestelTab])
                registered = true
            }
            installScrollObservers()
        } else {
            hoverSync?.cancel()
            hoverSync = nil
            let key = tabID ?? listRowID
            if TabDragCoordinator.shared.hoveredRowKey == key {
                TabDragCoordinator.shared.setHoveredRow(nil)
            }
            TabDragCoordinator.shared.unregisterRow(self)
            removeScrollObservers()
            setHover(false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard let window = event.window else { return }
        TabDragCoordinator.shared.syncHoveredRow(at: event.locationInWindow, in: window)
    }

    override func mouseMoved(with event: NSEvent) {
        guard let window = event.window else { return }
        TabDragCoordinator.shared.syncHoveredRow(at: event.locationInWindow, in: window)
    }

    override func mouseExited(with event: NSEvent) {
        guard let window = event.window else {
            TabDragCoordinator.shared.setHoveredRow(nil)
            return
        }
        TabDragCoordinator.shared.syncHoveredRow(at: event.locationInWindow, in: window)
    }

    override func mouseDown(with event: NSEvent) {
        if let window = event.window {
            TabDragCoordinator.shared.syncHoveredRow(at: event.locationInWindow, in: window)
        }
        mouseDownEvent = event
        didStartDrag = false
        suppressMouseUpSelection = false
        closeArmed = showsTabCloseButton
            && TabDragCoordinator.shared.hoveredRowKey == rowKey
            && closeButtonContains(event)
        TabDragCoordinator.shared.setClosePress(closeArmed ? rowKey : nil)
    }

    override func mouseDragged(with event: NSEvent) {
        if closeArmed {
            TabDragCoordinator.shared.setClosePress(closeButtonContains(event) ? rowKey : nil)
            return
        }
        guard allowsDrag, !didStartDrag, let mouseDownEvent else { return }
        let start = mouseDownEvent.locationInWindow
        let current = event.locationInWindow
        guard hypot(current.x - start.x, current.y - start.y) >= 5 else { return }
        beginTabDrag(current: event)
    }

    override func mouseUp(with event: NSEvent) {
        let armedClose = closeArmed
        let shouldClose = armedClose && closeButtonContains(event)
        closeArmed = false
        TabDragCoordinator.shared.setClosePress(nil)
        defer {
            mouseDownEvent = nil
            suppressMouseUpSelection = false
            activePayload = nil
        }
        if armedClose {
            if shouldClose { onClose?() }
            return
        }
        if suppressMouseUpSelection { return }
        if event.clickCount >= 2 {
            // A double-click destroys a folder and frees its tabs. Tabs focus instead.
            if isFolder {
                onDeleteFolder?()
            } else if !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.command) {
                onDoubleClick?()
            }
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)
        if let onModifiedSelect {
            onModifiedSelect(shift, command)
        } else {
            onSelect?()
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseDown(with: event)
            return
        }
        onClose?()
    }


    var showsTabCloseButton: Bool { closeButtonEnabled && (isFolder ? listRowID != nil : tabID != nil) }
    private var rowKey: UUID? { isFolder ? listRowID : tabID }

    private func closeButtonContains(_ event: NSEvent) -> Bool {
        closeFrame().contains(convert(event.locationInWindow, from: nil))
    }

    private func beginTabDrag(current: NSEvent) {
        let payload: TabDragPayload
        if isFolder {
            guard let folderID = listRowID else { return }
            didStartDrag = true
            suppressMouseUpSelection = true
            payload = TabDragPayload(dragID: UUID(), tabID: folderID, sourceWindowID: windowID, folderID: folderID)
        } else {
            guard let tabID else { return }
            didStartDrag = true
            suppressMouseUpSelection = true
            onPrepareDrag?()
            let ids = AppDelegate.current?.controllers[windowID]?.model.orderedDraggedTabIDs(grabbed: tabID)
            payload = TabDragPayload(
                dragID: UUID(),
                tabID: tabID,
                sourceWindowID: windowID,
                tabIDs: ids?.isEmpty == false ? ids : [tabID]
            )
        }
        activePayload = payload
        let pasteboardItem = NSPasteboardItem()
        if let data = try? JSONEncoder().encode(payload) {
            pasteboardItem.setData(data, forType: .prestelTab)
        }
        let item = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let previewItems = dragPreviewItems(for: payload)
        let preview = TabDragPreview.image(
            items: previewItems,
            totalCount: payload.tabIDs.count,
            appearance: effectiveAppearance
        )
        let size = preview.size
        let rest = CGRect(
            x: TabDragPreview.iconLeading - TabDragPreview.canvasPadding,
            y: (bounds.height - TabDragPreview.height) / 2 - TabDragPreview.canvasPadding,
            width: size.width,
            height: size.height
        )
        item.setDraggingFrame(rest, contents: preview)
        let session = beginDraggingSession(with: [item], event: current, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        Self.suppressFanOut(session)
    }

    private func dragPreviewItems(for payload: TabDragPayload) -> [TabDragPreview.Item] {
        if payload.folderID != nil {
            return [.init(title: titleText, symbol: "folder.fill")]
        }
        guard let model = AppDelegate.current?.controllers[windowID]?.model else {
            return [.init(title: titleText, symbol: symbol)]
        }
        let ordered = [payload.tabID] + payload.tabIDs.filter { $0 != payload.tabID }
        return ordered.compactMap { id in
            guard let tab = model.allSessions.first(where: { $0.id == id }) else { return nil }
            return TabDragPreview.Item(
                title: tab.displayTitle,
                symbol: tab.sidebarIcon
            )
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    static func suppressFanOut(_ session: any TabDragFormationCarrying) {
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        Self.suppressFanOut(session)
        didStartDrag = true
        suppressMouseUpSelection = true
        guard let payload = activePayload ?? tabID.map({ tabID in
            TabDragPayload(
                dragID: UUID(),
                tabID: tabID,
                sourceWindowID: windowID,
                tabIDs: AppDelegate.current?.controllers[windowID]?.model.orderedDraggedTabIDs(grabbed: tabID)
            )
        }) else { return }
        TabDragCoordinator.shared.begin(payload: payload, at: screenPoint, session: session)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        TabDragCoordinator.shared.updatePointer(screenPoint)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if didStartDrag {
            TabDragCoordinator.shared.finish(at: screenPoint)
        }
        didStartDrag = false
        mouseDownEvent = nil
        activePayload = nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.availableType(from: [.prestelTab]) == nil ? [] : .move
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard sender.draggingPasteboard.availableType(from: [.prestelTab]) != nil else { return false }
        return !TabDragCoordinator.shared.shouldAnimateReturn
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }

    private func setHover(_ value: Bool) {
        guard hovering != value else { return }
        hovering = value
        onHover?(value)
    }

    private func installScrollObservers() {
        removeScrollObservers()
        guard let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleScrollChange(_:)),
                           name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(handleScrollChange(_:)),
                           name: NSView.frameDidChangeNotification, object: self)
    }

    @objc private func handleScrollChange(_ note: Notification) {
        hoverSync?.cancel()
        let work = DispatchWorkItem {
            TabDragCoordinator.shared.syncHoveredRowToCursor()
        }
        hoverSync = work
        DispatchQueue.main.async(execute: work)
    }

    private func removeScrollObservers() {
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        center.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
    }
}
