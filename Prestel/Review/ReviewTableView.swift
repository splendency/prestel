import AppKit
import SwiftUI

@MainActor
protocol ReviewDiffCoordinating: AnyObject {
    func reveal(fileID: String, hunkIndex: Int)
    func loadLarge(fileID: String, comparison: FileComparisonKind)
    var onEscape: () -> Void { get }
    var onFocusChange: (Bool) -> Void { get }
}

/// Sticky math for an expanded file header. Warp overlays a second header and
/// hides the original; we keep the original in layout and translate it so the
/// row is never duplicated. The diff is culled by the same offset so scrolled
/// content never intersects the translated header.
enum ReviewFileStickyMetrics {
    static let headerHeight: CGFloat = 30
    /// Breathing room between a file's header and its expanded diff surface.
    static let diffTopSpacing: CGFloat = 6

    /// Offset applied to the original header so it stays `sidebarInset` below
    /// the list header while its file is on screen, then is pushed out by the
    /// file's bottom. `.scrollView` frames are already below the safe-area bar,
    /// so pin against `ShellMetrics.sidebarInset`, not `contentInsets.top`.
    static func headerOffset(
        sectionMinY: CGFloat,
        sectionMaxY: CGFloat,
        pinTop: CGFloat,
        headerHeight: CGFloat = headerHeight
    ) -> CGFloat {
        let distancePastPin = pinTop - sectionMinY
        let roomInsideSection = sectionMaxY - sectionMinY - headerHeight
        return min(max(distancePastPin, 0), max(roomInsideSection, 0))
    }

    /// Top of the diff to hide so it never intersects the translated header.
    static func contentCull(headerOffset: CGFloat) -> CGFloat {
        max(headerOffset, 0)
    }
}

/// File header row for the SwiftUI review file list. Tapping anywhere but the
/// file-actions menu toggles.
struct ReviewFileHeaderRow: View {
    let file: ChangedFile
    let expanded: Bool
    let hovered: Bool
    let indexLocked: Bool
    let onToggle: () -> Void
    let onStage: () -> Void
    let onUnstage: () -> Void
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onCopyRelative: () -> Void
    let onCopyAbsolute: () -> Void
    let onCopyPatch: () -> Void
    let onAddToGitignore: () -> Void

    @FocusState private var isMenuFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: expanded)
                    .frame(width: 18)
                HStack(spacing: 0) {
                    if let parent = lastParentComponent {
                        Text(parent)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Text("/")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    Text(file.identityPath.basename)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                }
                .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
                if file.showsLineCounts {
                    HStack(spacing: 10) {
                        Text("+\(file.additions)")
                            .foregroundStyle(AppColors.reviewAddition)
                        Text("−\(file.deletions)")
                            .foregroundStyle(AppColors.reviewDeletion)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize()
                    .frame(minWidth: 26, alignment: .trailing)
                    .opacity(hovered || isMenuFocused ? 0 : 1)
                    .animation(.easeInOut(duration: 0.12), value: hovered || isMenuFocused)
                } else {
                    Color.clear.frame(width: 26, height: 1)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: ReviewFileStickyMetrics.headerHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(SymbolPressStyle())
        .help(pathHelp)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(expanded ? "expanded" : "collapsed")
        .overlay(alignment: .trailing) {
            Menu {
                fileMenuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(SymbolPressStyle())
            .menuIndicator(.hidden)
            .focused($isMenuFocused)
            .opacity(hovered || isMenuFocused ? 1 : 0.01)
            .animation(.easeInOut(duration: 0.12), value: hovered || isMenuFocused)
            .allowsHitTesting(hovered || isMenuFocused)
            .help("File actions")
            .accessibilityLabel("File actions")
            .padding(.trailing, 6)
        }
        .contextMenu {
            fileMenuItems
        }
    }

    @ViewBuilder
    private var fileMenuItems: some View {
        if file.canStage || file.canUnstage {
            if file.canStage {
                Button(file.isStaged ? "Stage Remaining Changes" : "Stage File", action: onStage)
                    .disabled(indexLocked)
            }
            if file.canUnstage {
                Button("Unstage File", action: onUnstage)
                    .disabled(indexLocked)
            }
            Divider()
        }
        Button("Copy Relative Path", action: onCopyRelative)
            .disabled(!file.identityPath.isLossless)
        Button("Copy Absolute Path", action: onCopyAbsolute)
            .disabled(!file.identityPath.isLossless)
        Button("Open File", action: onOpen)
            .disabled(file.kind == .deleted || !file.identityPath.isLossless)
        Button("Reveal in Finder", action: onReveal)
            .disabled(!file.identityPath.isLossless)
        Button("Copy Patch", action: onCopyPatch)
        if file.kind == .untracked {
            Divider()
            Button("Add to .gitignore", action: onAddToGitignore)
                .disabled(!file.identityPath.isLossless)
        }
    }

    private var lastParentComponent: String? {
        file.identityPath.display.split(separator: "/").dropLast().last.map(String.init)
    }

    private var accessibilityLabel: String {
        var parts = [file.identityPath.basename, file.metadataLabel]
        if file.showsLineCounts {
            parts.append("\(file.additions) additions, \(file.deletions) deletions")
        }
        return parts.joined(separator: ", ")
    }

    private var pathHelp: String {
        file.oldPath.map { "\($0.display) → \(file.identityPath.display)" } ?? file.identityPath.display
    }
}

/// One file in the review list. Expanded files keep their original header in
/// layout and translate it to `pinTop` while the file is on screen.
struct ReviewFileCard: View {
    @ObservedObject var model: CodeReviewModel
    var file: ChangedFile
    var paneWidth: CGFloat
    var onEscape: () -> Void
    /// Receives the header's pinned offset so the list can scroll back by exactly that much.
    var onCollapseWhilePinned: (CGFloat) -> Void

    @State private var stickyOffset: CGFloat = 0
    @State private var hovered = false
    @State private var prepared: (key: CodeReviewModel.DocumentKey, document: PreparedReviewDocument)?

    private var expanded: Bool {
        model.presentation.expandedFileIDs.contains(file.id)
    }

    var body: some View {
        let key: CodeReviewModel.DocumentKey? = expanded && model.loadState == .ready
            ? model.documentKey(for: file, width: paneWidth)
            : nil
        // A prepared document keeps painting across width-only resizes,
        // reveals and the close slide; different repo/file/revisions fall back
        // to the placeholder until their own document arrives.
        let activePrepared: (key: CodeReviewModel.DocumentKey, document: PreparedReviewDocument)? = {
            if let key, let cached = model.cachedDocument(key) { return (key, cached) }
            guard let prepared else { return nil }
            guard let key else { return prepared }
            return prepared.key.sameContent(as: key) ? prepared : nil
        }()
        let paneHeight = expanded ? activePrepared?.document.layout.height ?? 0 : 0
        // Snapshot Sendable values for the visualEffect closure below, which
        // cannot reference main-actor-isolated view state.
        let showsBody = expanded && activePrepared != nil
        let visualExpanded = showsBody
        let visualPaneHeight = paneHeight
        // State-driven value now feeds the diff's drawing cull. Header position
        // is synchronous (visualEffect below). Same math, same numbers.
        let offset = showsBody ? stickyOffset : 0
        // A stale offset from a fast fling must never cull the whole pane.
        let cull = min(ReviewFileStickyMetrics.contentCull(headerOffset: offset), max(paneHeight - 1, 0))
        let showsClipDivider = showsBody && offset > 0.5 && offset < paneHeight - 0.5
        VStack(spacing: showsBody ? ReviewFileStickyMetrics.diffTopSpacing : 0) {
            ReviewFileHeaderRow(
                file: file,
                expanded: expanded,
                hovered: hovered,
                indexLocked: model.snapshot?.waitingOnIndexLock == true,
                onToggle: toggle,
                onStage: { model.stageFile(file) },
                onUnstage: { model.unstageFile(file) },
                onOpen: { model.openFile(file) },
                onReveal: { model.reveal(file) },
                onCopyRelative: { model.copyPath(file, absolute: false) },
                onCopyAbsolute: { model.copyPath(file, absolute: true) },
                onCopyPatch: { model.copyPatch(for: file) },
                onAddToGitignore: { model.addToGitignore(file) }
            )
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: 1)
                    .offset(y: ReviewFileStickyMetrics.diffTopSpacing)
                    .opacity(showsClipDivider ? 1 : 0)
                    .animation(.easeOut(duration: 0.18), value: showsClipDivider)
                    .allowsHitTesting(false)
            }
            .visualEffect { content, proxy in
                // Synchronous with the scroll pass: no @State round-trip, so
                // fast flings can't leave the header a frame behind to snap
                // back later. Layout frame is pre-effect, so no feedback loop.
                let minY = proxy.frame(in: .scrollView(axis: .vertical)).minY
                let offset: CGFloat
                if visualExpanded {
                    offset = ReviewFileStickyMetrics.headerOffset(
                        sectionMinY: minY,
                        sectionMaxY: minY + ReviewFileStickyMetrics.headerHeight + ReviewFileStickyMetrics.diffTopSpacing + visualPaneHeight,
                        pinTop: ShellMetrics.sidebarInset
                    )
                } else {
                    offset = 0
                }
                return content.offset(y: offset)
            }
            .zIndex(1)

            if expanded {
                Group {
                    if let activePrepared {
                        ReviewDiffHost(
                            model: model,
                            file: file,
                            preparedKey: activePrepared.key,
                            document: activePrepared.document,
                            topCull: cull,
                            onEscape: onEscape,
                            onFocusChange: { _ in }
                        )
                        .frame(height: paneHeight, alignment: .top)
                        // The cull keeps a 1pt row and lags a frame; once the pane's
                        // bottom is behind the pinned header, nothing of it may show.
                        .visualEffect { content, proxy in
                            let maxY = proxy.frame(in: .scrollView(axis: .vertical)).maxY
                            let hidden = maxY <= ShellMetrics.sidebarInset
                                + ReviewFileStickyMetrics.headerHeight
                                + ReviewFileStickyMetrics.diffTopSpacing
                            return content.opacity(hidden ? 0 : 1)
                        }
                    } else {
                        Color.clear.frame(height: 0)
                    }
                }
                .task(id: model.bodyRequest(for: file)) {
                    await model.loadBodies(for: file)
                }
                .task(id: key) {
                    guard let key, prepared?.key != key else { return }
                    guard let document = await model.prepareDocument(key), !Task.isCancelled else { return }
                    prepared = (key, document)
                }
            }
        }
        .animation(nil, value: stickyOffset)
        .onChange(of: expanded) { _, nowExpanded in
            if !nowExpanded { prepared = nil }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            let frame = proxy.frame(in: .scrollView(axis: .vertical))
            if visualExpanded {
                return ReviewFileStickyMetrics.headerOffset(
                    sectionMinY: frame.minY,
                    sectionMaxY: frame.maxY,
                    pinTop: ShellMetrics.sidebarInset
                )
            }
            return 0
        } action: { next in
            if abs(next - stickyOffset) > 0.01 {
                stickyOffset = next
            }
        }
        // The list has no spacing of its own so the gap between files still hovers a file.
        .padding(.vertical, ShellMetrics.sidebarInset / 2)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private func toggle() {
        let pinnedOffset = expanded ? stickyOffset : 0
        model.toggleFile(file.id)
        if pinnedOffset > 0.5 {
            onCollapseWhilePinned(pinnedOffset)
        }
    }
}

struct ReviewDiffHost: NSViewRepresentable {
    @ObservedObject var model: CodeReviewModel
    var file: ChangedFile
    var preparedKey: CodeReviewModel.DocumentKey
    var document: PreparedReviewDocument
    var topCull: CGFloat = 0
    var onEscape: () -> Void
    var onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, onEscape: onEscape, onFocusChange: onFocusChange)
    }

    func makeNSView(context: Context) -> ReviewDiffPane {
        let view = ReviewDiffPane()
        view.coordinator = context.coordinator
        return view
    }

    private func fileHighlights() -> [String: HighlightedSource] {
        var result: [String: HighlightedSource] = [:]
        for comparison in file.comparisons {
            let key = reviewDiffKey(file.id, comparison.kind)
            if let old = model.highlights["old:\(key)"] { result["old:\(key)"] = old }
            if let new = model.highlights["new:\(key)"] { result["new:\(key)"] = new }
        }
        return result
    }

    func updateNSView(_ nsView: ReviewDiffPane, context: Context) {
        context.coordinator.model = model
        context.coordinator.onEscape = onEscape
        context.coordinator.onFocusChange = onFocusChange
        nsView.coordinator = context.coordinator
        nsView.setTopCull(topCull)
        let highlights = fileHighlights()
        let reloadKey = Coordinator.ReloadKey(
            key: preparedKey,
            highlightTokens: file.comparisons.flatMap { comparison -> [String?] in
                let key = reviewDiffKey(file.id, comparison.kind)
                let old = highlights["old:\(key)"].map { "\($0.identity):\($0.appearanceGeneration)" }
                let new = highlights["new:\(key)"].map { "\($0.identity):\($0.appearanceGeneration)" }
                return [old, new]
            }
        )
        if context.coordinator.lastReloadKey != reloadKey {
            context.coordinator.lastReloadKey = reloadKey
            nsView.reload(
                rows: document.rows,
                highlights: highlights,
                showWhitespace: model.showWhitespace,
                file: file,
                prepared: document
            )
        }
    }

    static func dismantleNSView(_ nsView: ReviewDiffPane, coordinator: Coordinator) {
        nsView.shutdown()
    }

    @MainActor
    final class Coordinator: NSObject, ReviewDiffCoordinating {
        struct ReloadKey: Equatable {
            var key: CodeReviewModel.DocumentKey
            var highlightTokens: [String?]
        }

        var model: CodeReviewModel
        var onEscape: () -> Void
        var onFocusChange: (Bool) -> Void
        var lastReloadKey: ReloadKey?

        init(model: CodeReviewModel, onEscape: @escaping () -> Void, onFocusChange: @escaping (Bool) -> Void) {
            self.model = model
            self.onEscape = onEscape
            self.onFocusChange = onFocusChange
        }

        func reveal(fileID: String, hunkIndex: Int) { model.revealContext(fileID: fileID, hunkIndex: hunkIndex) }
        func loadLarge(fileID: String, comparison: FileComparisonKind) { model.loadLargeDiff(fileID: fileID, comparison: comparison) }
    }
}

enum ReviewDiffMetrics {
    static let markerSlotWidth: CGFloat = ReviewDiffLayout.markerWidth
    static let numberLeadingInset: CGFloat = ReviewDiffLayout.numberLeadingInset
    static let codeTextLeading: CGFloat = ReviewDiffLayout.codeLeadingInset

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func lineNumberGutterWidth(for rows: [ReviewDocumentRow], font: NSFont) -> CGFloat {
        ReviewDiffLayout.lineNumberGutterWidth(for: rows, font: font)
    }

    /// Single line-number column (GEN-51 follow-up): deletion shows the old
    /// number, everything else shows the new number with old as fallback.
    /// Context lines no longer render the same number twice.
    static func displayNumber(for line: DiffLine) -> String {
        switch line.kind {
        case .deletion:
            return line.oldNumber.map(String.init) ?? ""
        case .addition, .context:
            return line.newNumber.map(String.init) ?? line.oldNumber.map(String.init) ?? ""
        }
    }

    static func stickyWidth(gutterWidth: CGFloat) -> CGFloat {
        gutterWidth + markerSlotWidth
    }

    /// Opaque, mid-weight gray. `tertiaryLabelColor` is too faint on window glass
    /// and on the add/delete fills, in both appearances.
    /// Color lives in `Assets.xcassets/ReviewGutterNumber` (Any + Dark).
    static func gutterNumberColor(dark: Bool) -> NSColor {
        return AppColors.gutterNumber(dark: dark)
    }

    /// Row backgrounds. Colors live in `ReviewAdditionFill` / `ReviewDeletionFill`.
    static func changeFillColor(kind: DiffLineKind, dark: Bool) -> NSColor? {
        switch kind {
        case .addition:
            return AppColors.additionFill(dark: dark)
        case .deletion:
            return AppColors.deletionFill(dark: dark)
        case .context:
            return nil
        }
    }

}

/// Line-relative syntax color run. Coordinates are UTF-16 offsets into the
/// `DiffLine.text` (which matches the snapshot line, so 1:1 with the file).
struct ReviewHighlightRun: Hashable, Sendable {
    var location: Int
    var length: Int
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    var nsRange: NSRange { NSRange(location: location, length: length) }

    func makeColor() -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Maps file-absolute `SyntaxSpan`s (UTF-16 + sRGB, see `ReviewSyntaxHighlighter`)
/// onto a single `DiffLine` via its 1-based `oldNumber` / `newNumber`.
///
/// Rules (GEN-51):
/// - deletion → `old:` snapshot, addition → `new:` snapshot,
///   context → `new:` with `old:` fallback.
/// - Unknown language / over budget / binary → no entry in `highlights`,
///   so this returns nil and the caller keeps `NSColor.labelColor`.
/// - Foreground only. Row fills, gutter, selection, and whitespace dots are
///   owned by the caller.
enum ReviewHighlightMapper {
    static func runs(
        for line: DiffLine,
        fileID: String,
        comparison: FileComparisonKind,
        highlights: [String: HighlightedSource]
    ) -> [ReviewHighlightRun]? {
        let key = reviewDiffKey(fileID, comparison)
        switch line.kind {
        case .deletion:
            guard let number = line.oldNumber,
                  let source = highlights["old:\(key)"] else { return nil }
            return lineRuns(source: source, lineNumber: number, lineText: line.text)
        case .addition:
            guard let number = line.newNumber,
                  let source = highlights["new:\(key)"] else { return nil }
            return lineRuns(source: source, lineNumber: number, lineText: line.text)
        case .context:
            if let number = line.newNumber,
               let source = highlights["new:\(key)"],
               let runs = lineRuns(source: source, lineNumber: number, lineText: line.text) {
                return runs
            }
            if let number = line.oldNumber,
               let source = highlights["old:\(key)"],
               let runs = lineRuns(source: source, lineNumber: number, lineText: line.text) {
                return runs
            }
            return nil
        }
    }

    /// Converts file-absolute spans onto one line. Returns nil when nothing
    /// covers the line so the caller falls back to `labelColor`.
    static func lineRuns(
        source: HighlightedSource,
        lineNumber: Int,
        lineText: String
    ) -> [ReviewHighlightRun]? {
        guard lineNumber >= 1, lineNumber <= source.lineStarts.count else { return nil }
        let lineStart = source.lineStarts[lineNumber - 1]
        let lineLength = (lineText as NSString).length
        guard lineLength > 0, !source.spans.isEmpty else { return nil }
        let lineEnd = lineStart + lineLength
        // Enumerated attribute runs are ordered and non-overlapping, so only
        // the spans intersecting this line need scanning.
        var low = 0
        var high = source.spans.count
        while low < high {
            let middle = (low + high) / 2
            let span = source.spans[middle]
            if span.utf16Start + span.utf16Length > lineStart {
                high = middle
            } else {
                low = middle + 1
            }
        }
        var out: [ReviewHighlightRun] = []
        out.reserveCapacity(4)
        var index = low
        while index < source.spans.count {
            let span = source.spans[index]
            index += 1
            guard span.utf16Length > 0 else { continue }
            let spanStart = span.utf16Start
            if spanStart >= lineEnd { break }
            let spanEnd = spanStart + span.utf16Length
            if spanEnd <= lineStart { continue }
            let clippedStart = max(spanStart, lineStart)
            let clippedEnd = min(spanEnd, lineEnd)
            guard clippedStart < clippedEnd else { continue }
            out.append(
                ReviewHighlightRun(
                    location: clippedStart - lineStart,
                    length: clippedEnd - clippedStart,
                    red: span.red,
                    green: span.green,
                    blue: span.blue,
                    alpha: span.alpha
                )
            )
        }
        return out.isEmpty ? nil : out
    }
}

/// Portion of `view` that sits inside the list viewport. The pane itself stays
/// as tall as the file so the list can scroll through it; only this rect is drawn.
///
/// Clip bounds are used as-is, including a negative origin while the list
/// rubber-bands past the top. Intersecting with `view.bounds` first clamps that
/// origin back to zero, and the slice then jumps while the scroll view stretches.
/// A clip that already covers the document height does not constrain vertical
/// visibility and must not clamp the list's vertical overscroll.
@MainActor
private func clippedViewport(of view: NSView) -> NSRect {
    guard view.window != nil else { return .zero }
    var clips: [NSRect] = []
    var ancestor = view.superview
    while let current = ancestor {
        if let clip = current as? NSClipView {
            let local = view.convert(clip.bounds, from: clip)
            if local.isNull || local.width < 1 || local.height < 1 { return .zero }
            clips.append(local)
        }
        ancestor = current.superview
    }
    guard !clips.isEmpty else { return .zero }

    var minX = -CGFloat.greatestFiniteMagnitude
    var maxX = CGFloat.greatestFiniteMagnitude
    var minY = -CGFloat.greatestFiniteMagnitude
    var maxY = CGFloat.greatestFiniteMagnitude
    let document = view.bounds
    var constrainedVertical = false
    for local in clips {
        minX = max(minX, local.minX)
        maxX = min(maxX, local.maxX)
        let coversDocumentHeight = local.height + 0.5 >= document.height
            && local.minY <= document.minY + 0.5
            && local.maxY >= document.maxY - 0.5
        if coversDocumentHeight { continue }
        constrainedVertical = true
        minY = max(minY, local.minY)
        maxY = min(maxY, local.maxY)
    }
    if !constrainedVertical {
        for local in clips {
            minY = max(minY, local.minY)
            maxY = min(maxY, local.maxY)
        }
    }
    let rect = NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    if rect.width < 1 || rect.height < 1 { return .zero }
    return rect
}

/// Draws one visible slice. The parent stays the full content height (that is
/// the scrollable size) but does not rasterize it; this view's layer is only
/// as tall as the clip.
private final class ReviewDiffDrawingSlice: NSView {
    var render: ((NSRect) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        layer?.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull()
        ]
        autoresizingMask = []
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Clicks belong to the full-height document, not the slice.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        render?(dirtyRect)
    }

    func place(in viewport: NSRect) {
        let target = (viewport.isNull || viewport.width < 1 || viewport.height < 1) ? NSRect.zero : viewport
        if nearlyEqual(frame, target), nearlyEqual(bounds, NSRect(origin: target.origin, size: target.size)) {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = target
        bounds = NSRect(origin: target.origin, size: target.size)
        CATransaction.commit()
        needsDisplay = true
    }

    private func nearlyEqual(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.minX - b.minX) < 0.5
            && abs(a.minY - b.minY) < 0.5
            && abs(a.width - b.width) < 0.5
            && abs(a.height - b.height) < 0.5
    }
}

final class ReviewDiffPane: NSView, ReviewFocusOwning {
    weak var coordinator: ReviewDiffCoordinating?
    private let document = ReviewDiffDocumentView()
    private var isUpdatingSlices = false
    private var clipObservers: [NSObjectProtocol] = []
    private var verticalPassthrough: Bool?
    private var stashedWheel: NSEvent?
    private var isForwardingWheel = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        layerContentsRedrawPolicy = .never
        canDrawSubviewsIntoLayer = false
        clipsToBounds = true
        document.pane = self
        addSubview(document)
    }

    isolated deinit {
        for token in clipObservers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    func reload(
        rows: [ReviewDocumentRow],
        highlights: [String: HighlightedSource],
        showWhitespace: Bool,
        file: ChangedFile,
        prepared: PreparedReviewDocument? = nil
    ) {
        document.reload(rows: rows, highlights: highlights, showWhitespace: showWhitespace, file: file, prepared: prepared)
        layoutDocument()
    }

    func setTopCull(_ cull: CGFloat) {
        let clamped = max(0, cull)
        guard abs(document.topCull - clamped) > 0.01 else { return }
        document.topCull = clamped
        document.redrawSlice()
    }

    func shutdown() {
        coordinator = nil
        document.reload(rows: [], highlights: [:], showWhitespace: false, file: nil)
        document.setFrameSize(NSSize(width: 1, height: 1))
    }

    override func layout() {
        super.layout()
        layoutDocument()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeEnclosingClips()
        guard window != nil else { return }
        layoutDocument()
        document.redrawSlice()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeEnclosingClips()
        updateDrawingSlices()
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        updateDrawingSlices()
    }

    private func observeEnclosingClips() {
        for token in clipObservers {
            NotificationCenter.default.removeObserver(token)
        }
        clipObservers.removeAll()
        guard window != nil else { return }
        var ancestor = superview
        while let current = ancestor {
            if let clip = current as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                clipObservers.append(NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clip,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.updateDrawingSlices()
                    }
                })
            }
            ancestor = current.superview
        }
    }

    private func updateDrawingSlices() {
        guard !isUpdatingSlices else { return }
        isUpdatingSlices = true
        defer { isUpdatingSlices = false }
        document.placeDrawingSlice()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutDocument()
    }

    private func layoutDocument() {
        document.sizeToFit(width: max(bounds.width, 1))
        updateDrawingSlices()
    }

    override func scrollWheel(with event: NSEvent) {
        routeWheel(event)
    }

    func scrollDiffWheel(_ event: NSEvent) {
        routeWheel(event)
    }

    private func routeWheel(_ event: NSEvent) {
        if isForwardingWheel { return }
        if event.phase.contains(.mayBegin) { return }

        if event.phase.isEmpty, event.momentumPhase.isEmpty {
            verticalPassthrough = nil
            stashedWheel = nil
            deliverWheel(event, vertically: !isHorizontal(event))
            return
        }

        if event.phase.contains(.began) {
            verticalPassthrough = nil
            stashedWheel = nil
        }

        if verticalPassthrough == nil {
            if event.scrollingDeltaX == 0, event.scrollingDeltaY == 0 {
                if event.phase.contains(.began) {
                    stashedWheel = event
                } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                    stashedWheel = nil
                }
                return
            }
            verticalPassthrough = !isHorizontal(event)
        }

        let vertically = verticalPassthrough ?? !isHorizontal(event)
        if let began = stashedWheel {
            stashedWheel = nil
            deliverWheel(began, vertically: vertically)
        }
        deliverWheel(event, vertically: vertically)

        if event.phase.contains(.cancelled)
            || event.momentumPhase.contains(.ended)
            || event.momentumPhase.contains(.cancelled) {
            verticalPassthrough = nil
            stashedWheel = nil
        }
    }

    private func isHorizontal(_ event: NSEvent) -> Bool {
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        return dx != 0 && abs(dx) >= abs(dy)
    }

    private func deliverWheel(_ event: NSEvent, vertically: Bool) {
        guard vertically else { return }
        guard let list = enclosingListScrollView else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        isForwardingWheel = true
        defer { isForwardingWheel = false }
        list.scrollWheel(with: event)
    }

    private var enclosingListScrollView: NSScrollView? {
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? NSScrollView {
                return scroll
            }
            ancestor = view.superview
        }
        return nil
    }

    var stickyGutterFrame: NSRect {
        NSRect(x: 0, y: 0, width: document.stickyWidth, height: bounds.height)
    }

    var codeScrollFrame: NSRect {
        let x = document.stickyWidth
        return NSRect(x: x, y: 0, width: max(bounds.width - x, 0), height: bounds.height)
    }

    var diffVisibleOrigin: NSPoint { .zero }
    var diffDocumentWidth: CGFloat { document.frame.width }
    var diffDocumentHeight: CGFloat { document.frame.height }
    var diffDrawingSliceFrame: NSRect { document.drawingSliceFrame }

    func scrollDiffDocument(to _: NSPoint) {}

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            coordinator?.onEscape()
            return
        }
        if event.charactersIgnoringModifiers == "c" && event.modifierFlags.contains(.command) {
            document.copySelection()
            return
        }
        if event.charactersIgnoringModifiers == "a" && event.modifierFlags.contains(.command) {
            document.selectAllInComparison()
            return
        }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        coordinator?.onFocusChange(true)
        return super.becomeFirstResponder()
    }
}

private final class ReviewDiffDocumentView: NSView {
    weak var pane: ReviewDiffPane?
    private var rows: [ReviewDocumentRow] = []
    private var highlights: [String: HighlightedSource] = [:]
    private var showWhitespace = false
    private var file: ChangedFile?
    private let font = ReviewDiffLayout.codeFont
    private var layout = ReviewDiffLayout(rows: [], width: 1, showWhitespace: false)
    private var isMessageOnly = true
    var topCull: CGFloat = 0
    private let selection = ReviewSelectionController()
    private let drawingSlice = ReviewDiffDrawingSlice()

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    var stickyWidth: CGFloat {
        guard !isMessageOnly else { return 0 }
        return layout.gutterWidth + layout.markerSlotWidth
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        layerContentsRedrawPolicy = .never
        canDrawSubviewsIntoLayer = false
        drawingSlice.render = { [weak self] rect in
            self?.renderRows(in: rect)
        }
        addSubview(drawingSlice)
        selection.onChange = { [weak self] in self?.drawingSlice.needsDisplay = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reload(
        rows: [ReviewDocumentRow],
        highlights: [String: HighlightedSource],
        showWhitespace: Bool,
        file: ChangedFile?,
        prepared: PreparedReviewDocument? = nil
    ) {
        self.rows = rows
        self.highlights = highlights
        self.showWhitespace = showWhitespace
        self.file = file
        if let prepared {
            isMessageOnly = prepared.isMessageOnly
            usesPreparedLayout = true
            layout = prepared.layout
            let size = NSSize(width: max(frame.width, 1), height: max(layout.height, 1))
            if frame.size != size {
                setFrameSize(size)
            }
            placeDrawingSlice()
            drawingSlice.needsDisplay = true
        } else {
            isMessageOnly = !rows.contains(where: { if case .code = $0 { return true }; return false })
            usesPreparedLayout = false
            lastLayoutWidth = -1
            sizeToFit(width: max(frame.width, 1))
        }
    }

    private var lastLayoutWidth: CGFloat = -1
    private var usesPreparedLayout = false

    func sizeToFit(width: CGFloat) {
        let targetWidth = max(width, 1)
        if usesPreparedLayout {
            // The layout belongs to the prepared document; resizing only
            // re-frames, a fresh document arrives from the preparer instead.
            guard targetWidth > 1 else {
                placeDrawingSlice()
                return
            }
            let size = NSSize(width: targetWidth, height: max(layout.height, 1))
            if frame.size != size {
                setFrameSize(size)
            }
            placeDrawingSlice()
            return
        }
        guard targetWidth > 1 else {
            placeDrawingSlice()
            return
        }
        let normalized = ReviewDiffLayout.normalizedWidth(targetWidth)
        guard normalized != lastLayoutWidth else {
            placeDrawingSlice()
            return
        }
        lastLayoutWidth = normalized
        layout = ReviewDiffLayout.layout(rows: rows, width: targetWidth, showWhitespace: showWhitespace)
        let size = NSSize(width: targetWidth, height: max(layout.height, 1))
        if frame.size != size {
            setFrameSize(size)
        }
        placeDrawingSlice()
        drawingSlice.needsDisplay = true
    }

    var drawingSliceFrame: NSRect { drawingSlice.frame }

    func placeDrawingSlice() {
        drawingSlice.place(in: clippedViewport(of: self))
    }

    func redrawSlice() {
        drawingSlice.needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        pane?.scrollDiffWheel(event)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        drawingSlice.needsDisplay = true
    }

    override func draw(_: NSRect) {}

    private func visibleDrawingRect(for dirtyRect: NSRect) -> NSRect? {
        let minY = max(dirtyRect.minY, topCull)
        guard dirtyRect.maxY > minY, dirtyRect.width > 0 else { return nil }
        return NSRect(x: dirtyRect.minX, y: minY, width: dirtyRect.width, height: dirtyRect.maxY - minY)
    }

    func renderRows(in dirtyRect: NSRect) {
        guard let visible = visibleDrawingRect(for: dirtyRect), !rows.isEmpty else { return }
        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: visible).addClip()
        drawChangeBlocks(in: visible)
        for index in layout.rowIndexesIntersecting(visible) {
            let rect = NSRect(x: 0, y: layout.offsets[index], width: bounds.width, height: layout.heights[index])
            draw(row: rows[index], rowIndex: index, in: rect, clippingTo: visible)
        }
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    private func drawChangeBlocks(in visible: NSRect) {
        let dark = ReviewDiffMetrics.isDark(effectiveAppearance)
        for region in layout.changeRegions {
            let regionRect = NSRect(x: 0, y: region.y, width: bounds.width, height: region.height)
            guard regionRect.intersects(visible), regionRect.height > 0 else { continue }
            let radius = min(ReviewDiffLayout.blockCornerRadius, regionRect.height / 2, regionRect.width / 2)
            NSGraphicsContext.current?.saveGraphicsState()
            NSBezierPath(roundedRect: regionRect, xRadius: radius, yRadius: radius).addClip()
            for block in layout.changeBlocks[region.blockRange] {
                let rect = NSRect(x: 0, y: block.y, width: bounds.width, height: block.height)
                guard rect.intersects(visible), rect.height > 0,
                      let fill = ReviewDiffMetrics.changeFillColor(kind: block.kind, dark: dark) else { continue }
                fill.setFill()
                rect.fill()
            }
            NSGraphicsContext.current?.restoreGraphicsState()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(pane)
        let point = convert(event.locationInWindow, from: nil)
        guard let (item, rect, rowIndex) = row(at: point) else { return }
        switch item {
        case .folded(let fileID, _, let hunkIndex):
            pane?.coordinator?.reveal(fileID: fileID, hunkIndex: hunkIndex)
        case .code(let line, let fileID, let comparison, let revision, _, _):
            let extending = event.modifierFlags.contains(.shift)
            let logicalIndex = codeIndex(fileID: fileID, comparison: comparison, line: line)
            let utf16 = utf16Index(at: point, in: rect, rowIndex: rowIndex, line: line)
            selection.select(fileID: fileID, comparison: comparison, revision: revision, row: logicalIndex, utf16: utf16, extending: extending)
        case .message(_, let text):
            if text.contains("exceeds"), let file {
                pane?.coordinator?.loadLarge(fileID: file.id, comparison: file.comparisons.first?.kind ?? .unstaged)
            }
        default:
            break
        }
        redrawSlice()
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard let target = codeTarget(at: point) else {
            redrawSlice()
            return
        }
        selection.select(
            fileID: target.fileID,
            comparison: target.comparison,
            revision: target.revision,
            row: target.rowIndex,
            utf16: target.utf16,
            extending: true
        )
        redrawSlice()
    }

    func copySelection() {
        let text = selection.copyText(from: rows)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func selectAllInComparison() {
        guard let selection = selection.selection else { return }
        var last = 0
        var lastUTF = 0
        var index = -1
        for row in rows {
            guard case .code(let line, let fileID, let comparison, _, _, _) = row else { continue }
            guard fileID == selection.fileID, comparison == selection.comparison else { continue }
            index += 1
            last = index
            lastUTF = (line.text as NSString).length
        }
        self.selection.selectAll(fileID: selection.fileID, comparison: selection.comparison, revision: selection.revision, lastRow: last, lastUTF16: lastUTF)
        redrawSlice()
    }

    private func row(at point: NSPoint) -> (ReviewDocumentRow, NSRect, Int)? {
        guard let index = layout.rowIndex(atY: point.y), rows.indices.contains(index) else { return nil }
        let rect = NSRect(x: 0, y: layout.offsets[index], width: bounds.width, height: layout.heights[index])
        return (rows[index], rect, index)
    }

    private func draw(row: ReviewDocumentRow, rowIndex: Int, in rect: NSRect, clippingTo visible: NSRect) {
        switch row {
        case .code(let line, let fileID, let comparison, _, _, _):
            drawCode(line: line, fileID: fileID, comparison: comparison, rowIndex: rowIndex, in: rect, clippingTo: visible)
        case .comparisonHeader(_, let comparison):
            drawLabel("\(comparison.kind.shortTitle)  \(comparison.kind.subtitle)", in: rect, font: .systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor)
        case .message(_, let text):
            if isMessageOnly {
                drawCenteredLabel(text, in: rect, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            } else {
                drawLabel(text, in: rect, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
            }
        case .folded(_, let text, _):
            drawLabel(text, in: rect, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        case .hunkHeader(let header):
            drawLabel(header, in: rect, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
        default:
            break
        }
    }

    private func drawLabel(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let x = rect.minX + max(layout.codeStartX + ReviewDiffLayout.codeLeadingInset, 8)
        let drawRect = NSRect(x: x, y: rect.minY + 4, width: max(0, rect.maxX - x - 8), height: max(0, rect.height - 8))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: drawRect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }

    private func drawCenteredLabel(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let drawRect = NSRect(x: rect.minX, y: rect.minY + 4, width: rect.width, height: max(0, rect.height - 8))
        (text as NSString).draw(in: drawRect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }

    private func drawCode(line: DiffLine, fileID: String, comparison: FileComparisonKind, rowIndex: Int, in rect: NSRect, clippingTo visible: NSRect) {
        guard let wrapped = layout.wrappedCode[rowIndex] else { return }
        let dark = ReviewDiffMetrics.isDark(effectiveAppearance)
        drawGutter(line: line, in: rect, dark: dark)

        let logicalIndex = codeIndex(fileID: fileID, comparison: comparison, line: line)
        let selectionRange = selection.utf16Range(
            fileID: fileID,
            comparison: comparison,
            row: logicalIndex,
            lineLength: (line.text as NSString).length
        )
        let attributed = attributedCode(wrapped: wrapped, line: line, fileID: fileID, comparison: comparison)

        for visual in wrapped.visualLines {
            let lineY = rect.minY + CGFloat(visual.lineIndex) * ReviewDiffLayout.lineHeight
            let textX = rect.minX + layout.codeStartX + visual.x
            let lineRect = NSRect(x: textX, y: lineY, width: max(visual.width, 1), height: ReviewDiffLayout.lineHeight)
            guard lineRect.intersects(visible) else { continue }

            if let selectionRange, selectionRange.length > 0 {
                let intersection = NSIntersectionRange(selectionRange, visual.range)
                if intersection.length > 0 {
                    let prefixRange = NSRange(location: visual.range.location, length: intersection.location - visual.range.location)
                    let prefixWidth = ReviewDiffLayout.measureWidth(attributed, range: prefixRange)
                    let selectedWidth = ReviewDiffLayout.measureWidth(attributed, range: intersection)
                    NSColor.selectedTextBackgroundColor.setFill()
                    NSRect(
                        x: textX + prefixWidth,
                        y: lineY,
                        width: max(selectedWidth, 2),
                        height: ReviewDiffLayout.lineHeight
                    ).fill()
                }
            }

            guard visual.range.length > 0 else { continue }
            let visualText = attributed.attributedSubstring(from: visual.range)
            let textY = lineY + max(0, (ReviewDiffLayout.lineHeight - ReviewDiffLayout.textDrawingHeight) / 2)
            visualText.draw(in: NSRect(
                x: textX,
                y: textY,
                width: max(visual.width + 1, 1),
                height: ReviewDiffLayout.textDrawingHeight
            ))
        }

        if line.missingNewline, let last = wrapped.visualLines.last {
            let lineY = rect.minY + CGFloat(last.lineIndex) * ReviewDiffLayout.lineHeight
            let textX = rect.minX + layout.codeStartX + last.x + last.width + 6
            let width = min(140, max(0, bounds.maxX - textX - 4))
            if width > 32, NSRect(x: textX, y: lineY, width: width, height: ReviewDiffLayout.lineHeight).intersects(visible) {
                ("No newline at end of file" as NSString).draw(
                    in: NSRect(x: textX, y: lineY + 4, width: width, height: 10),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.tertiaryLabelColor]
                )
            }
        }
    }

    private func attributedCode(wrapped: ReviewDiffWrappedCode, line: DiffLine, fileID: String, comparison: FileComparisonKind) -> NSAttributedString {
        guard let runs = ReviewHighlightMapper.runs(for: line, fileID: fileID, comparison: comparison, highlights: highlights) else {
            return wrapped.attributedText
        }
        let attributed = NSMutableAttributedString(attributedString: wrapped.attributedText)
        for run in runs {
            guard run.length > 0, run.location >= 0, run.location < attributed.length else { continue }
            let length = min(run.length, attributed.length - run.location)
            attributed.addAttribute(.foregroundColor, value: run.makeColor(), range: NSRange(location: run.location, length: length))
        }
        return attributed
    }

    private func drawGutter(line: DiffLine, in rect: NSRect, dark: Bool) {
        guard layout.gutterWidth > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        paragraph.alignment = .right
        let numberColor = ReviewDiffMetrics.gutterNumberColor(dark: dark)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: numberColor,
            .paragraphStyle: paragraph
        ]
        let textY = rect.minY + max(0, (ReviewDiffLayout.lineHeight - ReviewDiffLayout.textDrawingHeight) / 2)
        let number = ReviewDiffMetrics.displayNumber(for: line)
        (number as NSString).draw(
            in: NSRect(
                x: rect.minX + ReviewDiffLayout.numberLeadingInset,
                y: textY,
                width: max(0, layout.gutterWidth - ReviewDiffLayout.numberLeadingInset - ReviewDiffLayout.numberTrailingInset),
                height: ReviewDiffLayout.textDrawingHeight
            ),
            withAttributes: attributes
        )
        let marker: String
        let markerColor: NSColor
        switch line.kind {
        case .addition:
            marker = "+"
            markerColor = AppColors.addition(dark: dark)
        case .deletion:
            marker = "−"
            markerColor = AppColors.deletion(dark: dark)
        case .context:
            marker = " "
            markerColor = numberColor
        }
        let markerStyle = NSMutableParagraphStyle()
        markerStyle.alignment = .center
        (marker as NSString).draw(
            in: NSRect(x: rect.minX + layout.gutterWidth, y: textY, width: layout.markerSlotWidth, height: ReviewDiffLayout.textDrawingHeight),
            withAttributes: [.font: font, .foregroundColor: markerColor, .paragraphStyle: markerStyle]
        )
    }

    private func utf16Index(at point: NSPoint, in rect: NSRect, rowIndex: Int, line: DiffLine) -> Int {
        guard let wrapped = layout.wrappedCode[rowIndex], !wrapped.visualLines.isEmpty else { return 0 }
        let rawIndex = Int((point.y - rect.minY) / ReviewDiffLayout.lineHeight)
        let visualIndex = min(max(rawIndex, 0), wrapped.visualLines.count - 1)
        let visual = wrapped.visualLines[visualIndex]
        let textX = rect.minX + layout.codeStartX + visual.x
        let x = point.x - textX
        if x <= 0 { return visual.range.location }
        if x >= visual.width { return NSMaxRange(visual.range) }
        return ReviewDiffLayout.stringIndex(in: wrapped.attributedText, range: visual.range, x: x)
    }

    private func codeTarget(at point: NSPoint) -> (fileID: String, comparison: FileComparisonKind, revision: String, rowIndex: Int, utf16: Int)? {
        if let (item, rect, rowIndex) = row(at: point), case .code(let line, let fileID, let comparison, let revision, _, _) = item {
            return (
                fileID,
                comparison,
                revision,
                codeIndex(fileID: fileID, comparison: comparison, line: line),
                utf16Index(at: point, in: rect, rowIndex: rowIndex, line: line)
            )
        }
        var nearest: (distance: CGFloat, index: Int)?
        for (index, row) in rows.enumerated() {
            guard case .code = row else { continue }
            let minY = layout.offsets[index]
            let maxY = minY + layout.heights[index]
            let distance = min(abs(point.y - minY), abs(point.y - maxY))
            if nearest == nil || distance < nearest!.distance {
                nearest = (distance, index)
            }
        }
        guard let nearest, case .code(let line, let fileID, let comparison, let revision, _, _) = rows[nearest.index] else { return nil }
        let rect = NSRect(x: 0, y: layout.offsets[nearest.index], width: bounds.width, height: layout.heights[nearest.index])
        return (
            fileID,
            comparison,
            revision,
            codeIndex(fileID: fileID, comparison: comparison, line: line),
            utf16Index(at: point, in: rect, rowIndex: nearest.index, line: line)
        )
    }

    private func codeIndex(fileID: String, comparison: FileComparisonKind, line: DiffLine) -> Int {
        var index = -1
        for row in rows {
            guard case .code(let candidate, let rowFile, let rowComparison, _, _, _) = row else { continue }
            guard rowFile == fileID, rowComparison == comparison else { continue }
            index += 1
            if candidate == line { return index }
        }
        return max(0, index)
    }
}
