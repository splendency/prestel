import AppKit
import SwiftUI

struct CodeReviewPanel: View {
    private enum ControlsMetrics {
        static let minimumTitleWidthForLabeledCommit: CGFloat = 52
    }

    @ObservedObject var model: CodeReviewModel
    var visible: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastVisibleLoadState: ReviewLoadState = .hidden
    @State private var frozenPaint: ReviewSlidePaint?
    @State private var freezeToken = UUID()
    @State private var scrollPosition = ScrollPosition()
    /// A reference so scrolling doesn't re-render the panel.
    @State private var scrollOffset = ScrollOffsetBox()
    @State private var controlsWidth: CGFloat = .infinity
    @State private var labeledControlsWidth: CGFloat = 0

    var body: some View {
        Group {
            switch painted.loadState {
            case .hidden, .resolving, .loading:
                if painted.hasSnapshot, let snapshot = model.snapshot {
                    fileListScroll(snapshot)
                } else {
                    statusPage { ReviewStatus(symbol: "progress.indicator", text: "Loading repository changes…", spinning: true) }
                }
            case .noTerminal:
                statusPage { ReviewStatus(symbol: "terminal", text: "Select a terminal to review its repository.") }
            case .noRepository:
                statusPage { ReviewStatus(symbol: "folder", text: "The current terminal is not inside a Git repository.") }
            case .noWorkingTree:
                statusPage { ReviewStatus(symbol: "internaldrive", text: "This repository has no working tree.") }
            case .unavailable(let message):
                statusPage { ReviewStatus(symbol: "exclamationmark.triangle", text: "Git could not be executed.", detail: message, retry: { model.refresh() }) }
            case .error(let message):
                statusPage { ReviewStatus(symbol: "exclamationmark.triangle", text: "Repository changes could not be loaded.", detail: message, retry: { model.refresh() }) }
            case .waitingForGit:
                statusPage { ReviewStatus(symbol: "hourglass", text: "Waiting for the Git operation to finish.", retry: { model.refresh() }) }
            case .ready:
                if painted.hasSnapshot, let snapshot = model.snapshot {
                    if snapshot.isClean, model.presentation.filter == .all {
                        statusPage { ReviewStatus(symbol: "checkmark.circle", text: "No uncommitted changes.") }
                    } else {
                        fileListScroll(snapshot)
                    }
                } else {
                    statusPage { ReviewStatus(symbol: "progress.indicator", text: "Loading repository changes…", spinning: true) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onAppear { rememberVisibleLoadState(model.loadState) }
        .onChange(of: model.loadState) { _, newValue in
            rememberVisibleLoadState(newValue)
        }
        .onChange(of: visible) { _, _ in
            freezePaintedContentForSlide()
        }
        .onChange(of: colorScheme) { _, newValue in
            model.updateAppearance(newValue == .dark)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Code Review")
    }

    /// Bind() sets `.hidden` immediately on close so watchers stop. Keep painting
    /// the last real state so the tab can slide away instead of popping out.
    private var displayedLoadState: ReviewLoadState {
        ReviewDisplayedLoadState.resolve(
            loadState: model.loadState,
            lastVisible: lastVisibleLoadState,
            hasSnapshot: model.snapshot != nil
        )
    }

    private var painted: ReviewSlidePaint {
        frozenPaint ?? ReviewSlidePaint(
            loadState: displayedLoadState,
            hasSnapshot: model.snapshot != nil
        )
    }

    private func rememberVisibleLoadState(_ state: ReviewLoadState) {
        if state != .hidden {
            lastVisibleLoadState = state
        }
    }

    /// Bind can publish `.ready` while the offset is still interpolating. A new
    /// file-list identity then appears at rest. Hold the current paint until
    /// the sidebar-matching slide finishes.
    private func freezePaintedContentForSlide() {
        let token = UUID()
        freezeToken = token
        frozenPaint = ReviewSlidePaint(
            loadState: displayedLoadState,
            hasSnapshot: model.snapshot != nil
        )
        let delay = reduceMotion ? 0 : ShellMetrics.sidebarAnimationDuration
        Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard freezeToken == token else { return }
            frozenPaint = nil
            // The slide is over. A closed panel was still mounted offscreen with
            // the last file list, so its diff text and views lived until quit.
            if !visible {
                lastVisibleLoadState = .hidden
                model.releaseHiddenContents()
            }
        }
    }

    private var barSnapshot: ReviewSnapshot? {
        switch painted.loadState {
        case .hidden, .resolving, .loading, .ready:
            return painted.hasSnapshot ? model.snapshot : nil
        default:
            return nil
        }
    }

    private var isCleanStatus: Bool {
        if case .ready = painted.loadState,
           painted.hasSnapshot,
           let snapshot = model.snapshot,
           snapshot.isClean,
           model.presentation.filter == .all {
            return true
        }
        return false
    }

    @ViewBuilder
    private func statusPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let snapshot = barSnapshot {
                panelBar(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func fileListScroll(_ snapshot: ReviewSnapshot) -> some View {
        GeometryReader { geometry in
                ScrollView(.vertical) {
                    let cards = ForEach(model.visibleFiles(in: snapshot)) { file in
                        ReviewFileCard(
                            model: model,
                            file: file,
                            paneWidth: max(geometry.size.width - ShellMetrics.sidebarInset * 2, 1),
                            onEscape: { model.onRestoreTerminalFocus?() },
                            onCollapseWhilePinned: { pinnedOffset in
                                // Same update as the collapse, so the header stays put instead of
                                // drawing one frame at the old offset.
                                var transaction = Transaction()
                                transaction.animation = nil
                                withTransaction(transaction) {
                                    scrollPosition.scrollTo(y: max(scrollOffset.y - pinnedOffset, 0))
                                }
                            }
                        )
                    }
                    // Small lists keep the exact eager VStack bounce: lazy height
                    // estimates change the scroll document mid-gesture and cancel
                    // AppKit's bounce. Long lists pay for cards only when visible.
                    Group {
                        if snapshot.files.count > 64 {
                            LazyVStack(spacing: 0) { cards }
                        } else {
                            VStack(spacing: 0) { cards }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, ShellMetrics.sidebarInset)
                    .padding(.vertical, ShellMetrics.sidebarInset / 2)
                    .progressiveScrollContent()
                }
                .scrollIndicators(.automatic)
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                    scrollOffset.y = y
                }
                .softScrollBar(.top) {
                    panelBar(snapshot)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func panelBar(_ snapshot: ReviewSnapshot) -> some View {
        VStack(spacing: 0) {
            header(snapshot)
            if !isCleanStatus {
                controls(snapshot)
            }
        }
        .padding(.top, 12)
        // 6pt here + the 6pt control bottom = 12pt below the bar, matching
        // the sidebar bar rhythm.
        .padding(.bottom, 6)
    }

    private func header(_ snapshot: ReviewSnapshot) -> some View {
        let totals = model.filteredTotals(in: snapshot)
        return VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.revision.key.basename)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .help(snapshot.revision.key.worktreeRoot)
            HStack(spacing: 5) {
                BranchPopUp(model: model, revision: snapshot.revision, title: branchLabel(snapshot))
                    .padding(.leading, -8)
                if !isCleanStatus {
                    Text("·")
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                    HStack(spacing: 5) {
                        Text("+\(totals.additions)")
                            .foregroundStyle(AppColors.reviewAddition)
                        Text("−\(totals.deletions)")
                            .foregroundStyle(AppColors.reviewDeletion)
                    }
                    .fixedSize()
                    Text("·")
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                    Text("\(totals.count) file\(totals.count == 1 ? "" : "s")")
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .font(.system(size: 11))
            .help(totalsHelp(snapshot))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ShellMetrics.sidebarInset)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .contextMenu {
            Button("Copy Repository Path") { model.copyRepositoryPath() }
        }
    }

    private func controls(_ snapshot: ReviewSnapshot) -> some View {
        // Not ViewThatFits: glass inside it never shows its interactive press.
        controlsRow(snapshot, symbolOnly: controlsWidth < labeledControlsWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { controlsWidth = $0 }
            .background {
                controlsRow(snapshot, symbolOnly: false)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labeledControlsWidth = $0 }
            }
            .focusable(false)
        .padding(.horizontal, ShellMetrics.sidebarInset)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }

    private func controlsRow(_ snapshot: ReviewSnapshot, symbolOnly: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Uncommitted changes")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(
                    minWidth: symbolOnly ? 0 : ControlsMetrics.minimumTitleWidthForLabeledCommit,
                    maxWidth: .infinity,
                    alignment: .leading
                )
            Button {
                model.openCommitComposer()
            } label: {
                Group {
                    if symbolOnly {
                        Image(systemName: "checkmark.circle")
                            .frame(width: ShellMetrics.navigationHeight)
                    } else {
                        Label("Commit", systemImage: "checkmark.circle")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                    }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(snapshot.waitingOnIndexLock ? 0.25 : 0.78))
                .frame(height: ShellMetrics.navigationHeight)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .chromeGlass(interactive: true)
            .disabled(snapshot.waitingOnIndexLock)
            .help(snapshot.waitingOnIndexLock ? "Wait for the Git operation to finish." : "Commit these changes")
            .accessibilityLabel("Commit changes")

            HStack(spacing: 0) {
                ReviewMenuButton(
                    symbol: filterActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease",
                    isActive: filterActive
                ) {
                    ReviewFilter.allCases.map { filter in
                        ReviewMenuItem(title: filter.title, isChecked: model.presentation.filter == filter) {
                            model.setFilter(filter)
                        }
                    } + [
                        .separator,
                        ReviewMenuItem(title: "Hide Files Without Diffs", isChecked: model.hidesFilesWithoutDiffs) {
                            model.hidesFilesWithoutDiffs.toggle()
                        },
                    ]
                }
                .help(filterActive ? "Filter (on)" : "Filter")
                .accessibilityLabel("Filter")
                .accessibilityValue(filterActive ? "On" : "Off")

                ChromeDivider()

                Button {
                    model.refresh()
                } label: {
                    ZStack {
                        ReviewChromeSymbol(symbol: "arrow.clockwise")
                            .opacity(model.isRefreshing ? 0 : 1)
                        if model.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .animation(.easeOut(duration: 0.22), value: model.isRefreshing)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Refresh")
                .accessibilityLabel("Refresh")

                ChromeDivider()

                ReviewMenuButton(symbol: "ellipsis") {
                    [
                        ReviewMenuItem(title: "Stage All", isEnabled: model.canStageAny) { model.stageAll() },
                        ReviewMenuItem(title: "Unstage All", isEnabled: model.canUnstageAny) { model.unstageAll() },
                        .separator,
                        ReviewMenuItem(title: "Expand All") { model.expandAll() },
                        ReviewMenuItem(title: "Collapse All") { model.collapseAll() },
                        ReviewMenuItem(title: model.showWhitespace ? "Hide Whitespace" : "Show Whitespace") {
                            model.showWhitespace.toggle()
                        },
                        ReviewMenuItem(title: model.expandFilesByDefault ? "Collapse Files by Default" : "Expand Files by Default") {
                            model.expandFilesByDefault.toggle()
                        },
                        .separator,
                        ReviewMenuItem(title: "Copy Repository Path") { model.copyRepositoryPath() },
                    ]
                }
                .help("More")
                .accessibilityLabel("More")
            }
            .frame(width: 118, height: ShellMetrics.navigationHeight)
            .chromeGlass(interactive: true)
            .accessibilityElement(children: .contain)
        }
    }

    private var filterActive: Bool {
        model.presentation.filter != .all || model.hidesFilesWithoutDiffs
    }

    private func branchLabel(_ snapshot: ReviewSnapshot) -> String {
        if snapshot.revision.isDetached {
            let short = snapshot.revision.headOID.map { String($0.prefix(7)) } ?? "HEAD"
            return "Detached · \(short)"
        }
        if snapshot.revision.isUnborn {
            return "\(snapshot.revision.branchName ?? "main") · No commits yet"
        }
        return snapshot.revision.branchName ?? "—"
    }

    private func totalsHelp(_ snapshot: ReviewSnapshot) -> String {
        if snapshot.files.contains(where: { $0.comparisons.count > 1 }) {
            return "Counts sum staged and unstaged comparisons, not a net HEAD-to-working-tree measurement."
        }
        return "Additions and deletions for the active filter."
    }
}

/// A symbol sized like the navigation capsule’s buttons, filling its segment.
private final class ScrollOffsetBox {
    var y: CGFloat = 0
}

private struct ReviewMenuItem {
    var title: String
    var isEnabled = true
    var isChecked = false
    var action: () -> Void = {}
    var isSeparator = false

    static var separator: ReviewMenuItem { ReviewMenuItem(title: "", isSeparator: true) }
}

/// A plain button that opens an AppKit menu on release. SwiftUI's `Menu` tracks the
/// mouse itself, so the glass behind it never sees the press.
private struct ReviewMenuButton: View {
    var symbol: String
    var isActive = false
    var items: () -> [ReviewMenuItem]
    @State private var anchor = MenuAnchor()

    var body: some View {
        Button {
            let entries = items()
            let target = MenuTarget(actions: entries.map(\.action))
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, entry) in entries.enumerated() {
                if entry.isSeparator {
                    menu.addItem(.separator())
                    continue
                }
                let item = NSMenuItem(title: entry.title, action: #selector(MenuTarget.run(_:)), keyEquivalent: "")
                item.target = target
                item.tag = index
                item.isEnabled = entry.isEnabled
                item.state = entry.isChecked ? .on : .off
                menu.addItem(item)
            }
            withExtendedLifetime(target) {
                if let view = anchor.view {
                    let below = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4)
                    _ = menu.popUp(positioning: nil, at: below, in: view)
                } else {
                    _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                }
            }
        } label: {
            ReviewChromeSymbol(symbol: symbol, isActive: isActive)
                .background(MenuAnchorView(anchor: anchor))
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    final class MenuAnchor {
        weak var view: NSView?
    }

    private struct MenuAnchorView: NSViewRepresentable {
        let anchor: MenuAnchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }
        func updateNSView(_ nsView: NSView, context: Context) { anchor.view = nsView }
    }

    private final class MenuTarget: NSObject {
        let actions: [() -> Void]
        init(actions: [() -> Void]) { self.actions = actions }
        @objc func run(_ item: NSMenuItem) { actions[item.tag]() }
    }
}

private struct BranchPopUp: View {
    @ObservedObject var model: CodeReviewModel
    var revision: RepositoryRevision
    var title: String
    @State private var hovered = false
    @State private var isPresented = false
    @State private var dismissedAt = Date.distantPast
    @State private var branches: [BranchSummary] = []

    var body: some View {
        HStack(spacing: 4) {
            if revision.isDetached {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            } else {
                Image(nsImage: BranchGlyph.image)
                    .resizable()
                    .frame(width: 13, height: 13)
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hovered || isPresented ? 0.08 : 0))
        }
        .contentShape(Rectangle())
        .overlay { MouseDownView { _ in toggle() } }
        .onHover { hovering in
            withAnimation(hovering ? nil : .easeOut(duration: TabCloseMetrics.fadeDuration)) { hovered = hovering }
            if hovering { loadBranches() }
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            BranchPicker(branches: branches, current: revision.isDetached ? nil : revision.branchName) { name in
                withAnimation(.easeOut(duration: TabCloseMetrics.fadeDuration)) { isPresented = false }
                model.switchBranch(to: name)
            }
        }
        .onChange(of: isPresented) { _, shown in
            if !shown { dismissedAt = .now }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Switch Branch")
        .accessibilityAction { toggle() }
    }

    private func toggle() {
        // A click on the label while open first dismisses the popover; don't reopen it.
        guard Date.now.timeIntervalSince(dismissedAt) > 0.3 else { return }
        withAnimation(isPresented ? .easeOut(duration: TabCloseMetrics.fadeDuration) : nil) {
            isPresented.toggle()
        }
        if isPresented { loadBranches() }
    }

    private func loadBranches() {
        Task { branches = await model.localBranches() }
    }
}

private struct BranchPicker: View {
    var branches: [BranchSummary]
    var current: String?
    var onPick: (String) -> Void
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var findFocused: Bool

    private static let rowHeight: CGFloat = 46
    private static let headerHeight: CGFloat = 28

    private var matches: [BranchSummary] {
        query.isEmpty ? branches : branches.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    private var currentBranch: BranchSummary? { matches.first { $0.name == current } }
    private var others: [BranchSummary] { matches.filter { $0.name != current } }
    private var order: [String] { (currentBranch.map { [$0.name] } ?? []) + others.map(\.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            findField
                .padding(10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let currentBranch {
                        header("Current Branch")
                        row(currentBranch)
                    }
                    if !others.isEmpty {
                        header("Branches")
                        ForEach(others) { row($0) }
                    }
                    if order.isEmpty {
                        Text(branches.isEmpty ? "Loading Branches…" : "No Matching Branches")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: Self.rowHeight)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(listHeight, 420))
        }
        .frame(width: 320)
        .onAppear {
            findFocused = true
            resetSelection()
        }
        .onChange(of: query) { resetSelection() }
        .onChange(of: branches) { resetSelection() }
    }

    private var listHeight: CGFloat {
        let headers = (currentBranch == nil ? 0 : 1) + (others.isEmpty ? 0 : 1)
        let rows = max(order.count, 1)
        return CGFloat(headers) * Self.headerHeight + CGFloat(rows) * Self.rowHeight + 8
    }

    private var findField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
            TextField("Find", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($findFocused)
                .onSubmit { if let selection { onPick(selection) } }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(height: ShellMetrics.searchHeight)
        .background { Capsule().fill(.quaternary) }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .frame(height: Self.headerHeight, alignment: .bottomLeading)
    }

    private func row(_ branch: BranchSummary) -> some View {
        Button {
            onPick(branch.name)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: BranchGlyph.image)
                    .resizable()
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(branch.name)
                        .font(.system(size: 13, weight: .medium))
                        .truncationMode(.middle)
                    Text("\(Text(branch.author).fontWeight(.semibold)) committed \(Self.dateText(branch.date))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(selection == branch.name ? 0.08 : 0))
                    .animation(.easeInOut(duration: 0.14), value: selection == branch.name)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { selection = branch.name } }
    }

    private func move(_ step: Int) {
        guard !order.isEmpty else { return }
        let index = selection.flatMap { order.firstIndex(of: $0) } ?? -step
        selection = order[min(max(index + step, 0), order.count - 1)]
    }

    private func resetSelection() {
        selection = others.first?.name ?? currentBranch?.name
    }

    static func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .long, time: .omitted)
    }
}

private enum BranchGlyph {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            let unit = rect.width / 16
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
            NSColor.black.set()
            let lines = NSBezierPath()
            lines.lineWidth = 1.05 * unit
            lines.lineCapStyle = .round
            lines.move(to: point(3.5, 3))
            lines.line(to: point(3.5, 13))
            lines.move(to: point(12.5, 3.75))
            lines.curve(to: point(8, 8.25), controlPoint1: point(12.5, 7.25), controlPoint2: point(11, 8.25))
            lines.curve(to: point(3.5, 11.5), controlPoint1: point(5, 8.25), controlPoint2: point(3.5, 9.25))
            lines.stroke()
            for center in [point(3.5, 3), point(12.5, 3.75), point(3.5, 13)] {
                let radius = 1.6 * unit
                NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}

private struct MouseDownView: NSViewRepresentable {
    var onMouseDown: (NSView) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ view: Catcher, context: Context) { view.onMouseDown = onMouseDown }

    final class Catcher: NSView {
        var onMouseDown: ((NSView) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onMouseDown?(self) }
    }
}

private struct ReviewChromeSymbol: View {
    var symbol: String
    var isActive = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.72))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }
}

private struct ReviewStatus: View {
    var symbol: String
    var text: String
    var detail: String? = nil
    var retry: (() -> Void)? = nil
    var spinning = false

    var body: some View {
        VStack(spacing: 8) {
            if spinning {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
            }
            if let retry {
                Button("Retry", action: retry)
                    .font(.system(size: 12, weight: .medium))
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }
}

struct ReviewResizeHandle: NSViewRepresentable {
    let height: CGFloat
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
    let onReset: () -> Void
    let onIncrement: (CGFloat) -> Void

    func makeNSView(context: Context) -> ReviewResizeNSView {
        ReviewResizeNSView()
    }

    func updateNSView(_ nsView: ReviewResizeNSView, context: Context) {
        nsView.onChanged = onChanged
        nsView.onEnded = onEnded
        nsView.onReset = onReset
        nsView.onIncrement = onIncrement
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReviewResizeNSView, context: Context) -> CGSize? {
        CGSize(width: 10, height: height)
    }
}

final class ReviewResizeNSView: NSView {
    var onChanged: ((CGFloat) -> Void)?
    var onEnded: (() -> Void)?
    var onReset: (() -> Void)?
    var onIncrement: ((CGFloat) -> Void)?
    private var dragStartX: CGFloat?

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onReset?()
            return
        }
        dragStartX = event.locationInWindow.x
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStartX else { return }
        onChanged?(dragStartX - event.locationInWindow.x)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartX = nil
        onEnded?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onIncrement?(-16)
        case 124: onIncrement?(16)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    override func accessibilityLabel() -> String? { "Code Review divider" }
    override func accessibilityValue() -> Any? { nil }
}

struct ReviewHairline: View {
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1 / max(scale, 1))
            .frame(maxHeight: .infinity)
            .allowsHitTesting(false)
    }
}

/// Visual load-state for the review panel. First-open bind publishes
/// `.resolving` after the slide starts; keep that on `.hidden` so the
/// spinner already off-screen is the same view that moves into place.
enum ReviewDisplayedLoadState {
    static func resolve(
        loadState: ReviewLoadState,
        lastVisible: ReviewLoadState,
        hasSnapshot: Bool
    ) -> ReviewLoadState {
        if loadState == .hidden, lastVisible != .hidden {
            return lastVisible
        }
        switch loadState {
        case .resolving, .loading:
            return hasSnapshot ? loadState : .hidden
        default:
            return loadState
        }
    }
}

struct ReviewSlidePaint: Equatable {
    var loadState: ReviewLoadState
    var hasSnapshot: Bool
}
