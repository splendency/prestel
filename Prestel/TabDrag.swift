import AppKit
import QuartzCore
import SwiftUI

extension NSPasteboard.PasteboardType {
    /// In-app tab drag only. Not a public UTI; other apps receive no useful session data.
    static let prestelTab = NSPasteboard.PasteboardType("io.github.willisesquivel.Prestel.tab-drag")
}

/// Transient identifiers for a live tab. Resolves through the window registry; never serializes a PTY.
struct TabDragPayload: Codable, Equatable {
    let dragID: UUID
    let tabID: UUID
    let tabIDs: [UUID]
    let sourceWindowID: UUID
    /// Non-nil when the drag carries a whole folder. `tabID` is then the folder's id.
    let folderID: UUID?

    init(dragID: UUID, tabID: UUID, sourceWindowID: UUID, tabIDs: [UUID]? = nil, folderID: UUID? = nil) {
        self.dragID = dragID
        self.tabID = tabID
        self.tabIDs = tabIDs.flatMap { $0.isEmpty ? nil : $0 } ?? [tabID]
        self.sourceWindowID = sourceWindowID
        self.folderID = folderID
    }
}

struct TabDragPin: Equatable {
    let windowID: UUID
    let insertionIndex: Int
    /// Canonical index in the destination window's tab array, measured before removal.
    let canonicalIndex: Int
    /// Non-nil when this drop joins a folder.
    let folderID: UUID?
    /// Folder drags only: the top-level section the folder lands in front of. Nil means last.
    var beforeUnitID: UUID? = nil
}

/// Pure geometry for vertical tab insertion. Screen space uses AppKit's bottom-left origin.
enum TabInsertionGeometry {
    static let pinHeight: CGFloat = 8
    static let acquireDistance: CGFloat = 28
    static let releaseDistance: CGFloat = 48
    static let autoScrollEdge: CGFloat = 28
    static let autoScrollMinSpeed: CGFloat = 80
    static let autoScrollMaxSpeed: CGFloat = 340

    /// `rows` are screen-space frames, first visual tab first (top of the list).
    static func insertionIndex(at screenY: CGFloat, rows: [CGRect]) -> Int {
        guard !rows.isEmpty else { return 0 }
        for (index, row) in rows.enumerated() where screenY >= row.midY {
            return index
        }
        return rows.count
    }

    static func pinOffsetY(insertionIndex: Int) -> CGFloat {
        CGFloat(insertionIndex) * (ShellMetrics.sidebarRowHeight + ShellMetrics.sidebarRowSpacing) - pinHeight / 2
    }

    /// Map a gap in the currently visible (possibly filtered) list onto the canonical tab array.
    /// Hidden tabs keep their relative order: inserting between two visible neighbors places the
    /// moving tab immediately before the next visible tab in the underlying collection.
    /// Same-list insertion that would put the moving tab back where it already is.
    static func isNoOpInsertion(movingID: UUID, visibleInsertion: Int, visibleIDs: [UUID]) -> Bool {
        guard let from = visibleIDs.firstIndex(of: movingID) else { return false }
        return visibleInsertion == from || visibleInsertion == from + 1
    }

    static func canonicalInsertionIndex(visibleInsertion: Int, visibleIDs: [UUID], canonicalIDs: [UUID]) -> Int {
        guard !visibleIDs.isEmpty else { return canonicalIDs.count }
        if visibleInsertion <= 0 {
            return canonicalIDs.firstIndex(of: visibleIDs[0]) ?? 0
        }
        if visibleInsertion >= visibleIDs.count {
            guard let last = canonicalIDs.firstIndex(of: visibleIDs[visibleIDs.count - 1]) else {
                return canonicalIDs.count
            }
            return last + 1
        }
        return canonicalIDs.firstIndex(of: visibleIDs[visibleInsertion]) ?? canonicalIDs.count
    }

    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        if rect.contains(point) { return 0 }
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// Place a newly detached window so the drop point sits over its sidebar tab list, then clamp to `visible`.
    static func clampedOrigin(size: CGSize, drop: CGPoint, visible: CGRect) -> CGPoint {
        var origin = CGPoint(
            x: drop.x - ShellMetrics.sidebarDefaultWidth / 2,
            y: drop.y - (size.height - 110)
        )
        if size.width >= visible.width {
            origin.x = visible.minX
        } else {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        }
        if size.height >= visible.height {
            origin.y = visible.minY
        } else {
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        return origin
    }

    static func originForDetachedWindow(size: CGSize, drop: CGPoint, screens: [NSScreen] = NSScreen.screens) -> CGPoint {
        let screen = screens.first { $0.frame.contains(drop) }
            ?? screens.min {
                hypot($0.frame.midX - drop.x, $0.frame.midY - drop.y)
                    < hypot($1.frame.midX - drop.x, $1.frame.midY - drop.y)
            }
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return clampedOrigin(size: size, drop: drop, visible: visible)
    }
}

// MARK: - Coordinator

/// App-level coordination for one in-flight tab drag. Terminal ownership stays on `TerminalModel`.
@MainActor
final class TabDragCoordinator: ObservableObject {
    static let shared = TabDragCoordinator()

    @Published private(set) var pin: TabDragPin?
    @Published private(set) var splitPreview: TabSplitPreview?
    /// The one row under the pointer. Rows read this instead of keeping their own hover flag.
    @Published private(set) var hoveredRowKey: UUID?
    /// Set while the close button is pressed and the pointer is still inside it.
    @Published private(set) var closePressKey: UUID?

    private var payload: TabDragPayload?
    private var destination: TabDragDestination?
    private var cancelled = false
    private var finishing = false
    /// The tab that grabbing an inactive tab took off screen.
    private var displacedID: UUID?
    private var lastScreenPoint = CGPoint.zero
    private var lastPointerY: CGFloat?
    private var dragDirection: FolderDragDirection?
    private var collapsedJoinID: UUID?
    private var dwellGeneration = 0
    private var autoScrollTimer: Timer?
    private weak var autoScrollView: NSScrollView?
    private var autoScrollDeltaPerSecond: CGFloat = 0
    private var escapeMonitor: Any?
    private var hoverMonitor: Any?
    private var draggingSession: NSDraggingSession?
    private var zones: [UUID: WeakDropZone] = [:]
    private var details: [UUID: WeakDetailZone] = [:]
    private var rows: [ObjectIdentifier: WeakRow] = [:]

    private init() {}

    func registerZone(_ view: TabListDropZoneNSView) {
        zones[view.windowID] = WeakDropZone(view)
    }

    func unregisterZone(_ view: TabListDropZoneNSView) {
        if zones[view.windowID]?.view === view {
            zones.removeValue(forKey: view.windowID)
        }
    }

    func registerDetail(_ view: TabDetailDropZoneNSView) {
        details[view.windowID] = WeakDetailZone(view)
    }

    func unregisterDetail(_ view: TabDetailDropZoneNSView) {
        if details[view.windowID]?.view === view {
            details.removeValue(forKey: view.windowID)
        }
    }

    func registerRow(_ view: TabRowHitNSView) {
        rows[ObjectIdentifier(view)] = WeakRow(view)
        installHoverMonitor()
    }

    func unregisterRow(_ view: TabRowHitNSView) {
        rows.removeValue(forKey: ObjectIdentifier(view))
    }

    func setHoveredRow(_ key: UUID?) {
        if hoveredRowKey != key {
            hoveredRowKey = key
        }
        if key == nil {
            setClosePress(nil)
        }
        refreshCloseChrome()
    }

    func setClosePress(_ key: UUID?) {
        guard closePressKey != key else { return }
        closePressKey = key
        refreshCloseChrome()
    }

    /// One row owns the hover. Overlapping or stale tracking rects cannot light up a second row.
    func syncHoveredRow(at windowPoint: NSPoint, in window: NSWindow) {
        var best: (key: UUID, distance: CGFloat)?
        for row in rows.values {
            guard let view = row.view, view.window === window,
                  view.bounds.width > 1, view.bounds.height > 1 else { continue }
            let local = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(local) else { continue }
            guard let key = view.tabID ?? view.listRowID else { continue }
            let distance = abs(local.y - view.bounds.midY)
            if best == nil || distance < best!.distance {
                best = (key, distance)
            }
        }
        setHoveredRow(best?.key)
    }

    private func refreshCloseChrome() {
        for row in rows.values {
            row.view?.updateCloseChrome()
        }
    }

    func syncHoveredRowToCursor() {
        let screen = NSEvent.mouseLocation
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.contains(screen) }) else {
            setHoveredRow(nil)
            return
        }
        let point = window.convertFromScreen(NSRect(origin: screen, size: .zero)).origin
        syncHoveredRow(at: point, in: window)
    }

    private func installHoverMonitor() {
        guard hoverMonitor == nil else { return }
        hoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            guard let window = event.window else { return event }
            TabDragCoordinator.shared.syncHoveredRow(at: event.locationInWindow, in: window)
            return event
        }
    }

    func begin(payload: TabDragPayload, at screenPoint: CGPoint, session: NSDraggingSession?) {
        self.payload = payload
        draggingSession = session
        destination = nil
        cancelled = false
        finishing = false
        lastScreenPoint = screenPoint
        lastPointerY = nil
        dragDirection = nil
        cancelCollapsedDwell()
        installEscapeMonitor()
        activateGrabbedTab()
        updatePointer(screenPoint)
        refreshReturnAnimation()
    }

    /// Finder-style slide-back when the drag is cancelled, dropped on the original
    /// slot, dropped onto a pane the tab already occupies, or dropped on window
    /// chrome that is not a list or detail target. Empty-space detach does not return.
    var shouldAnimateReturn: Bool {
        if cancelled { return true }
        // A folder only reorders inside its own window. Anywhere else it slides back.
        if payload?.folderID != nil, destination == nil { return true }
        guard let payload, let destination else { return false }
        switch destination {
        case .list(let pin):
            guard pin.windowID == payload.sourceWindowID else { return false }
            return insertionIsStationary(pin, payload: payload)
        case .split(let preview):
            guard payload.tabIDs.count == 1 else { return true }
            guard let model = AppDelegate.current?.controllers[preview.windowID]?.model else { return false }
            return TabSplitGeometry.isNoOp(
                movingID: payload.tabID,
                side: preview.side,
                selectedID: model.selectedID,
                split: model.visibleSplit
            )
        case .windowNoOp(_):
            return true
        }
    }

    func markCancelled() {
        cancelled = true
        destination = nil
        pin = nil
        splitPreview = nil
        cancelCollapsedDwell()
        stopAutoScroll()
        refreshReturnAnimation()
    }

    func updatePointer(_ screenPoint: CGPoint) {
        let moved: Bool
        if let lastPointerY {
            moved = lastPointerY != screenPoint.y
        } else {
            moved = true
        }
        dragDirection = FolderDrop.direction(after: dragDirection, pointerY: screenPoint.y)
        lastPointerY = screenPoint.y
        lastScreenPoint = screenPoint
        guard let payload, !cancelled else { return }
        if moved, payload.folderID == nil {
            scheduleCollapsedDwell(at: screenPoint)
        }
        let next = resolveDestination(at: screenPoint)
        destination = next
        // Over the content or outside the window the grabbed tab would split or leave.
        // A no-op must not swap: the swap changes the panes that decide what is a no-op.
        switch next {
        case .list(let pin): showGrabbedTab(pin.windowID == payload.sourceWindowID)
        case .split, nil: showGrabbedTab(false)
        case .windowNoOp(_): break
        }
        applyVisuals(next)
        let listWindowID: UUID?
        if case .list(let pin) = next {
            listWindowID = pin.windowID
        } else {
            listWindowID = nil
        }
        updateAutoScroll(destinationWindowID: listWindowID, screenPoint: screenPoint)
        refreshReturnAnimation()
    }

    func finish(at screenPoint: CGPoint) {
        guard !finishing else { return }
        finishing = true
        lastScreenPoint = screenPoint
        if !cancelled {
            updatePointer(screenPoint)
        }
        let returning = shouldAnimateReturn
        let destination = cancelled ? nil : self.destination
        let moving = payload
        if returning {
            showGrabbedTab(true)
        }
        cleanupDragState()
        guard let moving else { return }
        if !returning {
            commit(moving, destination: destination, screenPoint: screenPoint)
        }
        if moving.folderID == nil,
           let model = AppDelegate.current?.controllers[moving.sourceWindowID]?.model,
           model.selectedTabIDs == [moving.tabID], model.selectedID != moving.tabID {
            model.select(moving.tabID)
        }
    }

    private func activateGrabbedTab() {
        displacedID = nil
        // Activity rows highlight only the shown tab, and showing one can move its row mid-drag.
        guard !UserDefaults.standard.bool(forKey: SidebarDefaults.activityView),
              let payload, payload.folderID == nil,
              let model = AppDelegate.current?.controllers[payload.sourceWindowID]?.model,
              model.selectedTabIDs == [payload.tabID], model.selectedID != payload.tabID else { return }
        displacedID = model.selectedID
        model.select(payload.tabID)
    }

    /// Swaps the grabbed and displaced tabs through history, so the swaps leave no trail.
    private func showGrabbedTab(_ showsGrabbed: Bool) {
        guard let displacedID, let payload,
              let model = AppDelegate.current?.controllers[payload.sourceWindowID]?.model,
              model.selectedID == (showsGrabbed ? displacedID : payload.tabID) else { return }
        model.navigate(showsGrabbed ? 1 : -1)
    }

    func resetForTests() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
        removeEscapeMonitor()
        cancelCollapsedDwell()
        payload = nil
        destination = nil
        pin = nil
        splitPreview = nil
        cancelled = false
        finishing = false
        displacedID = nil
        draggingSession = nil
        lastPointerY = nil
        dragDirection = nil
        zones.removeAll()
        details.removeAll()
        rows.removeAll()
    }

    // MARK: Destination

    private func resolveDestination(at screenPoint: CGPoint) -> TabDragDestination? {
        let topNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        let topWindow = NSApp.windows.first { $0.windowNumber == topNumber }
        let topController = topWindow.flatMap { $0.windowController as? TerminalWindowController }

        if let topController, topController.model.sidebarVisible, acceptsList(in: topController.model.id) {
            let clip = clipFrame(for: topController.model.id)
            if clip.contains(screenPoint) {
                return .list(pin(in: topController.model.id, at: screenPoint))
            }
        }

        if let current = destination, case .list(let pin) = current {
            let clip = clipFrame(for: pin.windowID)
            let overDetail = detailFrame(for: pin.windowID).contains(screenPoint)
            if !overDetail,
               TabInsertionGeometry.distance(from: screenPoint, to: clip) <= TabInsertionGeometry.releaseDistance,
               !listContainsPointerUnderAnotherWindow(screenPoint, excluding: pin.windowID) {
                return .list(self.pin(in: pin.windowID, at: screenPoint))
            }
        }

        if payload?.tabIDs.count == 1, payload?.folderID == nil,
           let topController,
           let split = splitDestination(in: topController, at: screenPoint) {
            return .split(split)
        }

        if let topController, topController.model.sidebarVisible, acceptsList(in: topController.model.id) {
            let clip = clipFrame(for: topController.model.id)
            let distance = TabInsertionGeometry.distance(from: screenPoint, to: clip)
            if distance <= TabInsertionGeometry.acquireDistance,
               !detailFrame(for: topController.model.id).contains(screenPoint) {
                return .list(pin(in: topController.model.id, at: screenPoint))
            }
        }

        if topController != nil {
            return topController.map { .windowNoOp($0.model.id) }
        }

        for window in NSApp.orderedWindows {
            guard let controller = window.windowController as? TerminalWindowController,
                  controller.model.sidebarVisible, acceptsList(in: controller.model.id) else { continue }
            let clip = clipFrame(for: controller.model.id)
            let distance = TabInsertionGeometry.distance(from: screenPoint, to: clip)
            if distance <= TabInsertionGeometry.acquireDistance,
               !detailFrame(for: controller.model.id).contains(screenPoint) {
                return .list(pin(in: controller.model.id, at: screenPoint))
            }
        }
        return nil
    }

    /// Tabs drop into any window's list. A folder stays in the window it came from.
    private func acceptsList(in windowID: UUID) -> Bool {
        guard let payload, payload.folderID != nil else { return true }
        return windowID == payload.sourceWindowID
    }

    private func splitDestination(in controller: TerminalWindowController, at screenPoint: CGPoint) -> TabSplitPreview? {
        let detail = detailFrame(for: controller.model.id)
        guard let side = TabSplitGeometry.side(at: screenPoint, in: detail, split: controller.model.visibleSplit) else { return nil }
        return TabSplitPreview(windowID: controller.model.id, side: side)
    }

    private func listContainsPointerUnderAnotherWindow(_ screenPoint: CGPoint, excluding windowID: UUID) -> Bool {
        let topNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        guard let topWindow = NSApp.windows.first(where: { $0.windowNumber == topNumber }),
              let controller = topWindow.windowController as? TerminalWindowController,
              controller.model.id != windowID else { return false }
        return clipFrame(for: controller.model.id).contains(screenPoint)
    }

    private func pin(in windowID: UUID, at screenPoint: CGPoint) -> TabDragPin {
        let rows = visibleRowFrames(in: windowID)
        let index = TabInsertionGeometry.insertionIndex(at: screenPoint.y, rows: rows.map(\.frame))
        if payload?.folderID != nil,
           let model = AppDelegate.current?.controllers[windowID]?.model {
            // Folders never nest: a gap inside a folder snaps to just before or after it.
            let target = model.folderMoveTarget(visibleInsertion: index)
            return TabDragPin(
                windowID: windowID,
                insertionIndex: target.visibleInsertion,
                canonicalIndex: target.beforeID.flatMap { id in
                    model.tabs.firstIndex { $0.id == id }
                } ?? model.tabs.count,
                folderID: nil,
                beforeUnitID: target.beforeID
            )
        }
        let visibleIDs = rows.map(\.id)
        let probe = FolderDropProbe(
            pointerY: screenPoint.y,
            rows: rows.map { FolderDropRow(id: $0.id, frame: $0.frame) },
            draggingDown: dragDirection?.draggingDown ?? true,
            collapsedJoinID: collapsedJoinID
        )
        let target = AppDelegate.current?.controllers[windowID]?.model.dropTarget(
            visibleInsertion: index,
            visibleIDs: visibleIDs,
            probe: probe
        ) ?? SidebarDropTarget(index: index, folderID: nil)
        return TabDragPin(
            windowID: windowID,
            insertionIndex: index,
            canonicalIndex: target.index,
            folderID: target.folderID
        )
    }

    /// Firefox restarts the collapsed-group timer on every pointer move and commits
    /// the join only after the pointer has been still for `createGroup.delayMS`.
    private func scheduleCollapsedDwell(at screenPoint: CGPoint) {
        collapsedJoinID = nil
        dwellGeneration += 1
        let generation = dwellGeneration
        guard let windowID = sidebarWindowID(at: screenPoint),
              let model = AppDelegate.current?.controllers[windowID]?.model else { return }
        let rows = visibleRowFrames(in: windowID).map { FolderDropRow(id: $0.id, frame: $0.frame) }
        guard let folderID = SidebarOutline.collapsedDwellFolder(
            pointerY: screenPoint.y,
            rows: rows,
            folders: model.folders
        ) else { return }
        Task { @MainActor in
            do {
                try await Task.sleep(for: FolderDrop.collapsedDwell)
            } catch {
                return
            }
            guard dwellGeneration == generation, payload != nil, !cancelled else { return }
            collapsedJoinID = folderID
            updatePointer(lastScreenPoint)
        }
    }

    private func cancelCollapsedDwell() {
        dwellGeneration += 1
        collapsedJoinID = nil
    }

    private func sidebarWindowID(at screenPoint: CGPoint) -> UUID? {
        let topNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        if let topWindow = NSApp.windows.first(where: { $0.windowNumber == topNumber }),
           let controller = topWindow.windowController as? TerminalWindowController,
           controller.model.sidebarVisible,
           clipFrame(for: controller.model.id).contains(screenPoint) {
            return controller.model.id
        }
        if let current = destination, case .list(let pin) = current,
           clipFrame(for: pin.windowID).contains(screenPoint) {
            return pin.windowID
        }
        return nil
    }

    private func clipFrame(for windowID: UUID) -> CGRect {
        if let zone = zones[windowID]?.view {
            let frame = zone.listScreenFrame
            if !frame.isNull, frame.width > 1, frame.height > 1 { return frame }
        }
        if let row = rows.values.compactMap(\.view).first(where: { $0.windowID == windowID }),
           let scrollView = row.enclosingScrollView,
           let window = scrollView.window {
            let clip = scrollView.contentView.bounds
            return window.convertToScreen(scrollView.contentView.convert(clip, to: nil))
        }
        let frames = visibleRowFrames(in: windowID).map(\.frame)
        guard let first = frames.first else { return .null }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    private func detailFrame(for windowID: UUID) -> CGRect {
        if let zone = details[windowID]?.view {
            let frame = zone.detailScreenFrame
            if !frame.isNull, frame.width > 1, frame.height > 1 { return frame }
        }
        return .null
    }

    private func scrollView(for windowID: UUID) -> NSScrollView? {
        zones[windowID]?.view?.enclosingScrollView
            ?? rows.values.compactMap(\.view).first { $0.windowID == windowID }?.enclosingScrollView
    }

    private func visibleRowFrames(in windowID: UUID) -> [(id: UUID, frame: CGRect)] {
        var rowFrames: [UUID: CGRect] = [:]
        for view in rows.values.compactMap(\.view) where view.windowID == windowID {
            guard let rowID = view.listRowID ?? view.tabID else { continue }
            guard let window = view.window else { continue }
            let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
            rowFrames[rowID] = rowFrames[rowID]?.union(rect) ?? rect
        }
        return rowFrames.map { (id: $0.key, frame: $0.value) }
            .sorted { lhs, rhs in
                if abs(lhs.frame.midY - rhs.frame.midY) > 4 { return lhs.frame.midY > rhs.frame.midY }
                return lhs.frame.minX < rhs.frame.minX
            }
    }

    private func insertionIsStationary(_ pin: TabDragPin, payload: TabDragPayload) -> Bool {
        if let folderID = payload.folderID {
            guard pin.windowID == payload.sourceWindowID,
                  let model = AppDelegate.current?.controllers[pin.windowID]?.model else { return false }
            return !model.folderMoveWouldChange(folderID, before: pin.beforeUnitID)
        }
        if let model = AppDelegate.current?.controllers[pin.windowID]?.model,
           pin.windowID == payload.sourceWindowID {
            return !model.tabMoveWouldChange(
                payload.tabIDs,
                to: pin.canonicalIndex,
                folderID: pin.folderID
            )
        }
        let visibleIDs = visibleRowFrames(in: pin.windowID).map(\.id)
        let movingVisualID = occupyingVisualID(tabID: payload.tabID, windowID: pin.windowID, visualIDs: visibleIDs)
        guard let model = AppDelegate.current?.controllers[pin.windowID]?.model else {
            return TabInsertionGeometry.isNoOpInsertion(
                movingID: movingVisualID,
                visibleInsertion: pin.insertionIndex,
                visibleIDs: visibleIDs
            )
        }
        if model.folderContaining(payload.tabID)?.id != pin.folderID { return false }
        return TabInsertionGeometry.isNoOpInsertion(
            movingID: movingVisualID,
            visibleInsertion: pin.insertionIndex,
            visibleIDs: visibleIDs
        )
    }

    private func occupyingVisualID(tabID: UUID, windowID: UUID, visualIDs: [UUID]) -> UUID {
        if visualIDs.contains(tabID) { return tabID }
        if let view = rows.values.compactMap(\.view).first(where: { $0.tabID == tabID && $0.windowID == windowID }),
           let listRowID = view.listRowID,
           visualIDs.contains(listRowID) {
            return listRowID
        }
        guard let model = AppDelegate.current?.controllers[windowID]?.model,
              let split = model.split(containing: tabID),
              let partner = split.partner(of: tabID),
              visualIDs.contains(partner) else { return tabID }
        return partner
    }

    private func applyVisuals(_ next: TabDragDestination?) {
        switch next {
        case .list(let pin):
            setVisualPin(pin)
            setSplitPreview(nil)
        case .split(let preview):
            setVisualPin(nil)
            setSplitPreview(preview)
        case .windowNoOp(_), nil:
            setVisualPin(nil)
            setSplitPreview(nil)
        }
    }

    private func setVisualPin(_ next: TabDragPin?) {
        let visual: TabDragPin?
        if let next, let payload, next.windowID == payload.sourceWindowID {
            visual = insertionIsStationary(next, payload: payload) ? nil : next
        } else {
            visual = next
        }
        guard pin != visual else { return }
        pin = visual
        if visual != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func setSplitPreview(_ next: TabSplitPreview?) {
        guard splitPreview != next else { return }
        splitPreview = next
        if next != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    // MARK: Autoscroll

    private func updateAutoScroll(destinationWindowID: UUID?, screenPoint: CGPoint) {
        guard let destinationWindowID,
              let scrollView = scrollView(for: destinationWindowID) else {
            stopAutoScroll()
            return
        }
        let clip = clipFrame(for: destinationWindowID)
        guard !clip.isNull else {
            stopAutoScroll()
            return
        }
        let fromTop = clip.maxY - screenPoint.y
        let fromBottom = screenPoint.y - clip.minY
        let edge = TabInsertionGeometry.autoScrollEdge
        let horizontallyNear = screenPoint.x >= clip.minX - TabInsertionGeometry.releaseDistance
            && screenPoint.x <= clip.maxX + TabInsertionGeometry.releaseDistance
        guard horizontallyNear, clip.height > edge * 2 else {
            stopAutoScroll()
            return
        }
        let deltaPerSecond: CGFloat
        if fromTop >= 0, fromTop < edge {
            let t = (edge - fromTop) / edge
            deltaPerSecond = -(TabInsertionGeometry.autoScrollMinSpeed + t * (TabInsertionGeometry.autoScrollMaxSpeed - TabInsertionGeometry.autoScrollMinSpeed))
        } else if fromBottom >= 0, fromBottom < edge {
            let t = (edge - fromBottom) / edge
            deltaPerSecond = TabInsertionGeometry.autoScrollMinSpeed + t * (TabInsertionGeometry.autoScrollMaxSpeed - TabInsertionGeometry.autoScrollMinSpeed)
        } else {
            stopAutoScroll()
            return
        }
        startAutoScroll(scrollView: scrollView, deltaPerSecond: deltaPerSecond)
    }

    private func startAutoScroll(scrollView: NSScrollView, deltaPerSecond: CGFloat) {
        autoScrollView = scrollView
        autoScrollDeltaPerSecond = deltaPerSecond
        guard autoScrollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            Task { @MainActor in
                TabDragCoordinator.shared.tickAutoScroll()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func tickAutoScroll() {
        guard payload != nil, !cancelled,
              let scrollView = autoScrollView,
              let document = scrollView.documentView else {
            stopAutoScroll()
            return
        }
        let clip = scrollView.contentView
        var origin = clip.bounds.origin
        let delta = autoScrollDeltaPerSecond / 60
        let maxY = max(0, document.bounds.height - clip.bounds.height)
        if clip.isFlipped {
            origin.y = min(max(origin.y + delta, 0), maxY)
        } else {
            origin.y = min(max(origin.y - delta, 0), maxY)
        }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        updatePointer(lastScreenPoint)
    }

    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
        autoScrollView = nil
        autoScrollDeltaPerSecond = 0
    }

    // MARK: Commit

    private func commit(_ payload: TabDragPayload, destination: TabDragDestination?, screenPoint: CGPoint) {
        if let folderID = payload.folderID {
            guard case .list(let pin)? = destination, pin.windowID == payload.sourceWindowID,
                  let source = AppDelegate.current?.controllers[payload.sourceWindowID] else { return }
            source.model.moveFolder(folderID, before: pin.beforeUnitID)
            return
        }
        guard let app = AppDelegate.current,
              let source = app.controllers[payload.sourceWindowID],
              source.model.openSessionInAnySpace(id: payload.tabID) != nil || source.model.settledSession(id: payload.tabID) != nil else { return }
        let draggedActiveOpenTabs = payload.tabIDs.allSatisfy { id in source.model.tabs.contains { $0.id == id } }

        switch destination {
        case .list(let pin) where pin.windowID == payload.sourceWindowID:
            let visibleIDs = visibleRowFrames(in: pin.windowID)
                .sorted { $0.frame.midY > $1.frame.midY }
                .compactMap(\.id)
            let settledIDs = Set(source.model.settled.map(\.id))
            let targetTouchesSettled = visibleIDs.indices.contains(pin.insertionIndex - 1) && settledIDs.contains(visibleIDs[pin.insertionIndex - 1])
                || visibleIDs.indices.contains(pin.insertionIndex) && settledIDs.contains(visibleIDs[pin.insertionIndex])
            if settledIDs.contains(payload.tabID), targetTouchesSettled {
                let settledInsertion = visibleIDs.prefix(pin.insertionIndex).filter { settledIDs.contains($0) }.count
                source.model.moveSettled(payload.tabID, toVisibleIndex: settledInsertion)
                return
            }
            if draggedActiveOpenTabs {
                source.model.moveTabs(
                    payload.tabIDs,
                    to: pin.canonicalIndex,
                    folderID: pin.folderID,
                    assignsFolder: true
                )
            } else {
                let tabs = source.model.detachTabsInAnySpace(payload.tabIDs)
                guard !tabs.isEmpty else { return }
                source.model.adopt(tabs, at: pin.canonicalIndex, selecting: payload.tabID)
                source.model.setFolderMembership(tabs.map(\.id), folderID: pin.folderID)
                source.refresh()
            }
            return
        case .list(let pin):
            guard let dest = app.controllers[pin.windowID] else { return }
            let tabs = source.model.detachTabsInAnySpace(payload.tabIDs)
            guard !tabs.isEmpty else { return }
            dest.model.adopt(tabs, at: pin.canonicalIndex, selecting: payload.tabID)
            dest.model.setFolderMembership(tabs.map(\.id), folderID: pin.folderID)
            dest.refresh()
            closeIfEmpty(source)
            dest.window?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { dest.focusTerminal() }
            return
        case .split(let preview):
            commitSplit(payload, preview: preview, source: source, app: app)
            return
        case .windowNoOp(_):
            return
        case nil:
            break
        }

        let tabs = source.model.detachTabsInAnySpace(payload.tabIDs)
        guard !tabs.isEmpty else { return }
        let created = app.createWindow(adopting: tabs, selectedID: payload.tabID, near: screenPoint)
        closeIfEmpty(source)
        DispatchQueue.main.async { created.focusTerminal() }
    }

    private func commitSplit(
        _ payload: TabDragPayload,
        preview: TabSplitPreview,
        source: TerminalWindowController,
        app: AppDelegate
    ) {
        guard payload.tabIDs.count == 1 else { return }
        if preview.windowID == payload.sourceWindowID, source.model.tabs.contains(where: { $0.id == payload.tabID }) {
            source.model.split(with: payload.tabID, on: preview.side)
            source.refresh()
            DispatchQueue.main.async { source.focusTerminal() }
            return
        }
        guard let dest = app.controllers[preview.windowID] else { return }
        guard let tab = source.model.detachTabsInAnySpace([payload.tabID]).first else { return }
        dest.model.adopt(tab, at: dest.model.tabs.count, selecting: false)
        dest.model.split(with: tab.id, on: preview.side)
        dest.refresh()
        closeIfEmpty(source)
        dest.window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { dest.focusTerminal() }
    }

    private func closeIfEmpty(_ controller: TerminalWindowController) {
        guard controller.model.tabs.isEmpty else {
            controller.refresh()
            return
        }
        controller.window?.performClose(nil)
    }

    private func cleanupDragState() {
        stopAutoScroll()
        removeEscapeMonitor()
        cancelCollapsedDwell()
        payload = nil
        destination = nil
        pin = nil
        splitPreview = nil
        cancelled = false
        displacedID = nil
        draggingSession = nil
        lastPointerY = nil
        dragDirection = nil
    }

    private func refreshReturnAnimation() {
        draggingSession?.animatesToStartingPositionsOnCancelOrFail = shouldAnimateReturn
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                TabDragCoordinator.shared.markCancelled()
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
    }
}

private struct WeakDropZone {
    weak var view: TabListDropZoneNSView?
    init(_ view: TabListDropZoneNSView) { self.view = view }
}

private struct WeakDetailZone {
    weak var view: TabDetailDropZoneNSView?
    init(_ view: TabDetailDropZoneNSView) { self.view = view }
}

private struct WeakRow {
    weak var view: TabRowHitNSView?
    init(_ view: TabRowHitNSView) { self.view = view }
}
