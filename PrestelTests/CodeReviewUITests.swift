import AppKit
import SwiftUI
import Testing
@testable import Prestel

@Suite
@MainActor
struct CodeReviewUITests {
    @Test func progressiveScrollRadiusMirrorsAtEachEdge() throws {
        for scale: CGFloat in [1, 2] {
            func radiusSamples(atTop: Bool) throws -> [UInt8] {
                let image = try #require(EdgeBackdrop.radiusMask(height: 84, scale: scale, atTop: atTop))
                let data = try #require(image.dataProvider?.data)
                let bytes = try #require(CFDataGetBytePtr(data))
                return (0..<image.height).map { bytes[$0 * image.bytesPerRow + 3] }
            }
            let samples = try radiusSamples(atTop: true)
            let bottom = try radiusSamples(atTop: false)
            let span = Int(84 * scale)
            #expect(samples == Array(bottom.reversed()))
            #expect(samples[0] >= 253)
            #expect(samples.last == 0)
            #expect(Set(samples).count > span / 2)
            #expect(zip(samples, samples.dropFirst()).allSatisfy { abs(Int($0) - Int($1)) < 8 })
        }
    }

    @Test(arguments: [CGFloat(180), CGFloat(310), CGFloat(1800)])
    func progressiveScrollEdgesFollowVisibleContent(contentHeight: CGFloat) async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 450),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: ScrollView {
            Color.blue.frame(height: contentHeight).progressiveScrollContent()
        }
        .softScrollBar(.top) { Color.clear.frame(height: 84) }
        .softScrollBar(.bottom) { Color.clear.frame(height: 56) }
        .ignoresSafeArea())
        window.contentView = host
        func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(type, in: $0) }
        }
        host.layoutSubtreeIfNeeded()
        let list = try #require(descendants(NSScrollView.self, in: host).first)
        try await Task.sleep(for: .milliseconds(40))
        host.layoutSubtreeIfNeeded()
        let mask = try #require(list.layer?.mask as? CAGradientLayer)
        #expect(list.layer?.filters?.isEmpty ?? true)
        let strips = descendants(EdgeBackdrop.self, in: host)
        #expect(strips.map { $0.frame.height }.sorted() == [56, 84])
        let filters = strips.compactMap { $0.layer?.filters?.first as? NSObject }
        #expect(filters.count == 2)
        for strip in strips {
            let layer = try #require(strip.layer)
            #expect(!layer.isOpaque)
            #expect(layer.backgroundColor?.alpha == 0)
            let sides = try #require(layer.mask as? CAGradientLayer)
            let coverage = try #require(sides.colors as? [CGColor])
            #expect(coverage.map(\.alpha) == [0, 1, 1, 0])
            #expect(sides.frame == strip.bounds)
        }
        let colors = try #require(mask.colors as? [CGColor])
        #expect(colors.first?.alpha == 0.22)
        #expect(colors.last?.alpha == 0.22)
        #expect(colors[32].alpha == 1 && colors[33].alpha == 1)
        let stops = try #require(mask.locations)
        #expect(stops.count == 66)
        #expect(abs(stops[32].doubleValue * 450 - 84) < 0.01)
        #expect(abs(stops[33].doubleValue * 450 - 394) < 0.01)
        for filter in filters {
            #expect(filter.value(forKey: "inputMaskImage") != nil)
        }
        let end = max(-84, contentHeight - 394)
        for offset: CGFloat in [-84, -150, -15, end, end + 90, -84] {
            // Bypass normal scroll clamping to exercise both elastic extremes.
            list.contentView.setBoundsOrigin(NSPoint(x: 0, y: offset))
            list.reflectScrolledClipView(list.contentView)
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
            #expect(list.layer?.mask === mask)
            #expect(mask.frame == list.bounds)
            #expect(list.layer?.filters?.isEmpty ?? true)
            for (strip, original) in zip(strips, filters) {
                #expect((strip.layer?.filters?.first as? NSObject) === original)
            }
        }
        window.setContentSize(NSSize(width: 250, height: 520))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        #expect(mask.frame == list.bounds)
        #expect(list.layer?.filters?.isEmpty ?? true)
        #expect(strips.allSatisfy { $0.frame.width == list.bounds.width })
        #expect(list.contentView.layer?.filters?.isEmpty ?? true)
    }

    @Test func bundledJetBrainsMonoResolvesForTerminalAndReviewCode() {
        let terminalFont = TerminalFontSize.font()
        #expect(terminalFont.fontName == "JetBrainsMono-Regular")
        #expect(ReviewDiffLayout.codeFont.fontName == "JetBrainsMono-Regular")
        #expect(NSFontManager.shared.convert(terminalFont, toHaveTrait: [.boldFontMask]).fontName == "JetBrainsMono-Bold")
        #expect(NSFontManager.shared.convert(terminalFont, toHaveTrait: [.italicFontMask]).fontName == "JetBrainsMono-Italic")
        #expect(NSFontManager.shared.convert(terminalFont, toHaveTrait: [.boldFontMask, .italicFontMask]).fontName == "JetBrainsMono-BoldItalic")
    }

    @Test func layoutMatchesFourPanelCombinationsAtBaseline() {
        let closed = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: false, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(closed.terminalWidth == 940)
        #expect(closed.detailOriginX == 10)

        let left = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: true, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(left.terminalWidth == 778)

        let review = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: false, reviewVisible: true, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(review.terminalWidth == 530)
        #expect(review.effectiveReviewWidth == 420)
        #expect(review.reviewOriginX == 540)

        let both = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(both.effectiveSidebarWidth == 172)
        #expect(both.effectiveReviewWidth == 420)
        #expect(both.terminalWidth == 368)
        #expect(both.reviewOriginX == 540)
    }

    @Test func minimumWindowPreservesTerminalAndCompressesReview() {
        let both = ShellLayout.resolve(.init(windowWidth: 760, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(both.effectiveSidebarWidth == 172)
        #expect(both.terminalWidth >= 320)
        #expect(both.effectiveReviewWidth >= 256)

        let wideSidebar = ShellLayout.resolve(.init(windowWidth: 760, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 300, preferredReviewWidth: 420))
        #expect(wideSidebar.effectiveSidebarWidth == 184)
        #expect(wideSidebar.effectiveReviewWidth == 256)
        #expect(wideSidebar.terminalWidth == 320)
    }

    @Test func growingWindowRestoresPreferredWidths() {
        let compressed = ShellLayout.resolve(.init(windowWidth: 760, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 300, preferredReviewWidth: 420))
        #expect(compressed.effectiveSidebarWidth == 184)
        let restored = ShellLayout.resolve(.init(windowWidth: 1100, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 300, preferredReviewWidth: 420))
        #expect(restored.effectiveSidebarWidth == 300)
        #expect(restored.effectiveReviewWidth == 420)
    }

    @Test func headerClearanceDependsOnSidebarVisibility() {
        let open = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: true, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        let closed = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: false, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(open.headerLeadingPadding == 12)
        #expect(closed.headerLeadingPadding == 80)
    }

    @Test func firstOpenSpinnerStaysOnHiddenIdentityUntilASnapshotExists() {
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .hidden, lastVisible: .hidden, hasSnapshot: false) == .hidden
        )
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .resolving, lastVisible: .hidden, hasSnapshot: false) == .hidden
        )
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .loading, lastVisible: .hidden, hasSnapshot: false) == .hidden
        )
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .ready, lastVisible: .hidden, hasSnapshot: true) == .ready
        )
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .hidden, lastVisible: .ready, hasSnapshot: true) == .ready
        )
        #expect(
            ReviewDisplayedLoadState.resolve(loadState: .noRepository, lastVisible: .hidden, hasSnapshot: false) == .noRepository
        )
    }

    @Test func slidePaintDoesNotAdoptASnapshotThatArrivesMidSlide() {
        let frozen = ReviewSlidePaint(loadState: .hidden, hasSnapshot: false)
        let live = ReviewSlidePaint(loadState: .ready, hasSnapshot: true)
        #expect(frozen != live)
        #expect(frozen.hasSnapshot == false)
        #expect(frozen.loadState == .hidden)
    }

    @Test func closedPanelsKeepRestingWidthSoShowHideCanSlide() {
        let closed = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: false, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(closed.effectiveSidebarWidth == 0)
        #expect(closed.effectiveReviewWidth == 0)
        #expect(closed.restingSidebarWidth == 172)
        #expect(closed.restingReviewWidth == 420)
        #expect(closed.restingReviewOriginX == 540)
        #expect(closed.reviewOriginX == 960)

        let left = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: true, reviewVisible: false, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(left.restingSidebarWidth == left.effectiveSidebarWidth)
        #expect(left.restingReviewWidth == 420)
        #expect(left.restingReviewOriginX == 540)

        let review = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: false, reviewVisible: true, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(review.restingReviewWidth == review.effectiveReviewWidth)
        #expect(review.restingReviewOriginX == review.reviewOriginX)
        #expect(review.restingSidebarWidth == 172)

        let both = ShellLayout.resolve(.init(windowWidth: 960, sidebarVisible: true, reviewVisible: true, preferredSidebarWidth: 172, preferredReviewWidth: 420))
        #expect(both.restingSidebarWidth == both.effectiveSidebarWidth)
        #expect(both.restingReviewWidth == both.effectiveReviewWidth)
        #expect(both.restingReviewOriginX == both.reviewOriginX)
    }

    @Test func openingReviewOnFirstTabReachesReadyWithoutSwitchingTabs() async throws {
        let repo = try makeTemporaryGitRepository()
        defer { try? FileManager.default.removeItem(at: repo) }
        let model = TerminalModel(directory: repo.path)
        let controller = TerminalWindowController(model: model)
        let window = try #require(controller.window)
        defer { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window)) }
        window.setFrame(NSRect(x: 0, y: 0, width: 960, height: 650), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        ShellPanelAnimation.run { model.reviewVisible = true }
        window.contentView?.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            switch controller.review.loadState {
            case .ready, .noRepository, .noWorkingTree, .unavailable, .error, .noTerminal:
                break
            default:
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            break
        }

        #expect(controller.review.loadState == .ready)
        #expect(controller.review.snapshot != nil)
        #expect(model.tabs.count == 1)
    }

    @Test func hostedReviewToggleDoesNotRecreateSelectedSurface() async throws {
        let model = TerminalModel()
        let controller = TerminalWindowController(model: model)
        let window = try #require(controller.window)
        defer { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window)) }
        window.setFrame(NSRect(x: 0, y: 0, width: 960, height: 650), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let surface = try #require(model.selectedTab?.surface)
        let pid = model.selectedTab?.process?.shellPid
        model.reviewVisible = true
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        model.reviewVisible = false
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.selectedTab?.surface === surface)
        #expect(model.selectedTab?.process?.shellPid == pid)
        #expect(surface.window === window)
    }

    @Test func tallDiffDocumentDoesNotAllocateAFullHeightBackingStore() {
        let file = ChangedFile(
            identityPath: .from("Long.swift"),
            kind: .modified,
            comparisons: [
                ComparisonSummary(
                    kind: .unstaged,
                    additions: 4000,
                    deletions: 0,
                    isBinary: false,
                    oldPath: nil,
                    newPath: .from("Long.swift"),
                    oldMode: nil,
                    newMode: nil,
                    oldOID: nil,
                    newOID: nil
                )
            ],
            oldPath: nil
        )
        let rows: [ReviewDocumentRow] = (0..<4000).map { index in
            .code(
                DiffLine(kind: .addition, oldNumber: nil, newNumber: index + 1, text: "let line\(index) = \(index)", missingNewline: false),
                fileID: file.id,
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let contentHeight = ReviewDiffLayout.layout(rows: rows, width: 420, showWhitespace: false).height
        #expect(contentHeight > 10_000)

        // Production geometry: the pane is the full file, and the file list
        // clips it to the viewport. Vertical scrolling belongs to that list.
        let pane = ReviewDiffPane(frame: NSRect(x: 0, y: 0, width: 420, height: contentHeight))
        pane.reload(rows: rows, highlights: [:], showWhitespace: false, file: file)

        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 280))
        outer.drawsBackground = false
        outer.hasVerticalScroller = false
        outer.hasHorizontalScroller = false
        outer.automaticallyAdjustsContentInsets = false
        // The file list is a flipped scroller: y = 0 is the top of the file.
        let content = FlippedReviewListDocument(frame: NSRect(x: 0, y: 0, width: 420, height: contentHeight))
        pane.frame = NSRect(x: 0, y: 0, width: 420, height: contentHeight)
        content.addSubview(pane)
        outer.documentView = content

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 280),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 280))
        root.wantsLayer = true
        window.contentView = root
        outer.frame = root.bounds
        root.addSubview(outer)

        let scrolled: CGFloat = 1800
        outer.contentView.scroll(to: NSPoint(x: 0, y: scrolled))
        outer.reflectScrolledClipView(outer.contentView)
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let document = pane.subviews.first
        #expect(pane.diffDocumentHeight > 10_000)
        #expect(abs(pane.diffDocumentHeight - contentHeight) < 1)

        let slice = pane.diffDrawingSliceFrame
        #expect(slice.height > 40)
        #expect(slice.height < 400)
        #expect(abs(slice.minY - scrolled) < 2)
        #expect(pane.diffVisibleOrigin.y == 0)
        #expect(pane.stickyGutterFrame.minX == 0)
        let tall = fullHeightBackingStores(in: root, tallerThan: 2_000)
        #expect(tall.isEmpty, "full-height backing stores: \(tall.joined(separator: "; "))")
        #expect(sliceHasPaint(document?.subviews.first { $0.frame.height > 40 && $0.frame.height < 400 }))
        #expect(layerTreeHasPaint(root))
    }

    @Test func maskedTallDiffStillPaintsWithoutAFullHeightBackingStore() {
        let file = ChangedFile(
            identityPath: .from("Long.swift"),
            kind: .modified,
            comparisons: [
                ComparisonSummary(
                    kind: .unstaged,
                    additions: 4000,
                    deletions: 0,
                    isBinary: false,
                    oldPath: nil,
                    newPath: .from("Long.swift"),
                    oldMode: nil,
                    newMode: nil,
                    oldOID: nil,
                    newOID: nil
                )
            ],
            oldPath: nil
        )
        let rows: [ReviewDocumentRow] = (0..<4000).map { index in
            .code(
                DiffLine(kind: .addition, oldNumber: nil, newNumber: index + 1, text: "let line\(index) = \(index)", missingNewline: false),
                fileID: file.id,
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let contentHeight = ReviewDiffLayout.layout(rows: rows, width: 420, showWhitespace: false).height
        let host = NSHostingView(rootView: MaskedDiffProbe(rows: rows, file: file, height: contentHeight))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 280)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 280),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let tall = fullHeightBackingStores(in: host, tallerThan: 2_000)
        #expect(tall.isEmpty, "full-height backing stores: \(tall.joined(separator: "; "))")
        #expect(layerTreeHasPaint(host))
    }

    /// Layers taller than the viewport are fine as containers. A backing store
    /// (drawn contents, or a rasterized layer) of that height is the leak.
    private func fullHeightBackingStores(in root: NSView, tallerThan: CGFloat) -> [String] {
        var found: [String] = []
        func visit(_ view: NSView) {
            if let layer = view.layer {
                visitLayer(layer, viewName: String(describing: type(of: view)), into: &found, tallerThan: tallerThan)
            }
            for subview in view.subviews {
                visit(subview)
            }
        }
        visit(root)
        return found
    }

    private func visitLayer(_ layer: CALayer, viewName: String, into found: inout [String], tallerThan: CGFloat) {
        let height = layer.bounds.height
        if height > tallerThan {
            let pixels = contentsPixelHeight(layer.contents)
            let largeBitmap = (pixels ?? 0) > Int(tallerThan * 2)
            let unknownContents = layer.contents != nil && pixels == nil
            if largeBitmap || unknownContents || (layer.shouldRasterize && height > tallerThan) {
                found.append("\(viewName) \(Int(height))pt \(describeContents(layer.contents)) rasterize=\(layer.shouldRasterize)")
            }
        }
        for sublayer in layer.sublayers ?? [] {
            visitLayer(sublayer, viewName: viewName, into: &found, tallerThan: tallerThan)
        }
    }

    private func layerTreeHasPaint(_ view: NSView) -> Bool {
        guard let layer = view.layer else { return false }
        let width = max(Int(view.bounds.width.rounded(.down)), 1)
        let height = max(Int(view.bounds.height.rounded(.down)), 1)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        layer.render(in: context)
        guard let data = context.data else { return false }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let x = min(width - 1, max(width / 2, 0))
        let y = min(height - 1, max(height / 2, 0))
        return pixels[(y * width + x) * 4 + 3] > 10
    }

    private func sliceHasPaint(_ slice: NSView?) -> Bool {
        guard let slice, slice.bounds.width > 2, slice.bounds.height > 2,
              let rep = slice.bitmapImageRepForCachingDisplay(in: slice.bounds) else { return false }
        slice.cacheDisplay(in: slice.bounds, to: rep)
        let x = max(rep.pixelsWide - 2, 0)
        let y = max(rep.pixelsHigh / 2, 0)
        guard let color = rep.colorAt(x: x, y: y) else { return false }
        return color.alphaComponent > 0.05
    }

    private func describeContents(_ contents: Any?) -> String {
        guard let contents else { return "nil" }
        if let pixels = contentsPixelHeight(contents) {
            return "\(pixels)px \(type(of: contents))"
        }
        let object = contents as AnyObject
        return "\(NSStringFromClass(type(of: object))) \(String(describing: contents).prefix(160))"
    }

    private func contentsPixelHeight(_ contents: Any?) -> Int? {
        guard let contents else { return nil }
        let typeID = CFGetTypeID(contents as CFTypeRef)
        if typeID == CGImage.typeID {
            return (contents as! CGImage).height
        }
        if let image = contents as? NSImage {
            return image.representations.first?.pixelsHigh
        }
        return nil
    }

    @Test func longDiffLinesWrapWithinPaneWidthAndReflow() {
        let pane = ReviewDiffPane(frame: NSRect(x: 0, y: 0, width: 220, height: 140))
        let file = wideDiffFile()
        let rows = wideDiffRows()
        pane.reload(rows: rows, highlights: [:], showWhitespace: false, file: file)
        pane.layoutSubtreeIfNeeded()

        let layout = ReviewDiffLayout.layout(rows: rows, width: 220, showWhitespace: false)
        #expect(layout.height > ReviewDocumentBuilder.height(of: rows[0]) * CGFloat(rows.count))
        #expect(layout.width == 220)
        #expect(pane.diffDocumentWidth == 220)
        #expect(pane.diffVisibleOrigin.x == 0)
        #expect(!pane.subviews.contains { $0 is NSScrollView })

        let font = ReviewDiffLayout.codeFont
        let expectedWidth = ReviewDiffMetrics.stickyWidth(
            gutterWidth: ReviewDiffMetrics.lineNumberGutterWidth(for: rows, font: font)
        )
        #expect(pane.stickyGutterFrame.minX == 0)
        #expect(pane.stickyGutterFrame.width == expectedWidth)
        #expect(pane.codeScrollFrame.minX == pane.stickyGutterFrame.maxX)
        #expect(pane.codeScrollFrame.maxX == pane.bounds.maxX)

        for (_, wrapped) in layout.wrappedCode {
            #expect(wrapped.visualLines.count > 1)
            for visual in wrapped.visualLines {
                #expect(visual.x + visual.width <= layout.codeWidth + 0.5)
            }
            if wrapped.visualLines.count > 1 {
                #expect(wrapped.visualLines[0].x == 0)
                #expect(wrapped.visualLines[1].x == ReviewDiffLayout.hangingIndent)
            }
        }

        let narrower = ReviewDiffLayout.layout(rows: rows, width: 140, showWhitespace: false)
        let wider = ReviewDiffLayout.layout(rows: rows, width: 420, showWhitespace: false)
        #expect(narrower.height > layout.height)
        #expect(wider.height < layout.height)

        pane.setFrameSize(NSSize(width: 140, height: narrower.height))
        pane.layoutSubtreeIfNeeded()
        #expect(pane.diffDocumentWidth == 140)
        #expect(abs(pane.diffDocumentHeight - narrower.height) < 1)

        pane.scrollDiffDocument(to: NSPoint(x: 90, y: 0))
        #expect(pane.diffVisibleOrigin.x == 0)
        #expect(pane.diffDocumentWidth == 140)
    }

    @Test func unbrokenLongTokenWrapsAtClusterBoundariesWithoutOverflow() {
        let token = String(repeating: "x", count: 300)
        let row = ReviewDocumentRow.code(
            DiffLine(kind: .addition, oldNumber: nil, newNumber: 1, text: token, missingNewline: false),
            fileID: "Token.swift",
            comparison: .unstaged,
            revision: "rev",
            hunkIndex: 0,
            lineIndex: 0
        )
        let layout = ReviewDiffLayout.layout(rows: [row], width: 120, showWhitespace: false)
        let wrapped = layout.wrappedCode[0]
        #expect((wrapped?.visualLines.count ?? 0) > 2)
        guard let lines = wrapped?.visualLines else { return }
        #expect(lines.first?.range.location == 0)
        for pair in zip(lines, lines.dropFirst()) {
            #expect(NSMaxRange(pair.0.range) == pair.1.range.location)
            #expect(pair.0.x + pair.0.width <= layout.codeWidth + 0.5)
        }
        #expect(lines.last.map { NSMaxRange($0.range) } == (token as NSString).length)
        #expect(lines.last.map { $0.x + $0.width <= layout.codeWidth + 0.5 } == true)
    }

    @Test func blankCodeRowKeepsOneVisualLineAndRowHeight() {
        let row = ReviewDocumentRow.code(
            DiffLine(kind: .addition, oldNumber: nil, newNumber: 1, text: "", missingNewline: false),
            fileID: "Blank.swift",
            comparison: .unstaged,
            revision: "rev",
            hunkIndex: 0,
            lineIndex: 0
        )
        let layout = ReviewDiffLayout.layout(rows: [row], width: 180, showWhitespace: false)
        let visual = layout.wrappedCode[0]?.visualLines.first
        #expect(layout.wrappedCode[0]?.visualLines.count == 1)
        #expect(visual?.range.length == 0)
        #expect(visual?.width == 0)
        #expect(layout.height == ReviewDiffLayout.lineHeight)
    }

    @Test func copySelectionPreservesBlankRows() {
        func row(_ text: String, _ index: Int) -> ReviewDocumentRow {
            .code(
                DiffLine(kind: .addition, oldNumber: nil, newNumber: index + 1, text: text, missingNewline: false),
                fileID: "BlankCopy.swift",
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let rows = [row("first", 0), row("", 1), row("third", 2)]
        let selection = ReviewSelectionController()
        selection.select(fileID: "BlankCopy.swift", comparison: .unstaged, revision: "rev", row: 0, utf16: 0, extending: false)
        selection.select(fileID: "BlankCopy.swift", comparison: .unstaged, revision: "rev", row: 2, utf16: 5, extending: true)
        #expect(selection.copyText(from: rows) == "first\n\nthird")
    }

    @Test func wrappedSelectionCopyUsesLogicalTextAcrossVisualLines() {
        let text = String(repeating: "wrappedtoken", count: 30)
        let line = DiffLine(kind: .addition, oldNumber: nil, newNumber: 1, text: text, missingNewline: false)
        let row = ReviewDocumentRow.code(
            line,
            fileID: "Selection.swift",
            comparison: .unstaged,
            revision: "rev",
            hunkIndex: 0,
            lineIndex: 0
        )
        let rows = [row]
        let layout = ReviewDiffLayout.layout(rows: rows, width: 120, showWhitespace: false)
        #expect((layout.wrappedCode[0]?.visualLines.count ?? 0) > 1)

        let selection = ReviewSelectionController()
        selection.select(fileID: "Selection.swift", comparison: .unstaged, revision: "rev", row: 0, utf16: 0, extending: false)
        selection.select(fileID: "Selection.swift", comparison: .unstaged, revision: "rev", row: 0, utf16: (text as NSString).length, extending: true)
        #expect(selection.copyText(from: rows) == text)

        guard let visual = layout.wrappedCode[0]?.visualLines.first else { return }
        #expect(visual.range.location == 0)
        #expect(ReviewDiffLayout.measureWidth(layout.wrappedCode[0]!.attributedText, range: visual.range) == visual.width)
    }

    @Test func tintedBlocksBreakAtKindAndNonCodeBoundaries() {
        func row(_ kind: DiffLineKind, _ index: Int) -> ReviewDocumentRow {
            .code(
                DiffLine(kind: kind, oldNumber: kind == .addition ? nil : index, newNumber: kind == .deletion ? nil : index, text: "let x = \(index)", missingNewline: false),
                fileID: "Blocks.swift",
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let rows = [
            row(.addition, 1),
            row(.addition, 2),
            row(.context, 3),
            row(.deletion, 4),
            row(.addition, 5),
            row(.addition, 6)
        ]
        let layout = ReviewDiffLayout.layout(rows: rows, width: 220, showWhitespace: false)
        #expect(layout.changeBlocks.count == 3)
        #expect(layout.changeBlocks[0].kind == .addition)
        #expect(abs(layout.changeBlocks[0].y - 0) < 0.01)
        #expect(abs(layout.changeBlocks[0].height - 36) < 0.01)
        #expect(layout.changeBlocks[1].kind == .deletion)
        #expect(abs(layout.changeBlocks[1].y - 54) < 0.01)
        #expect(abs(layout.changeBlocks[1].height - 18) < 0.01)
        #expect(layout.changeBlocks[2].kind == .addition)
        #expect(abs(layout.changeBlocks[2].y - 72) < 0.01)
        #expect(abs(layout.changeBlocks[2].height - 36) < 0.01)
        #expect(abs(layout.changeBlocks[1].y + layout.changeBlocks[1].height - layout.changeBlocks[2].y) < 0.01)

        #expect(layout.changeRegions.count == 2)
        #expect(abs(layout.changeRegions[0].y - 0) < 0.01)
        #expect(abs(layout.changeRegions[0].height - 36) < 0.01)
        #expect(layout.changeRegions[0].blockRange == 0..<1)
        #expect(abs(layout.changeRegions[1].y - 54) < 0.01)
        #expect(abs(layout.changeRegions[1].height - 54) < 0.01)
        #expect(layout.changeRegions[1].blockRange == 1..<3)
    }

    @Test func adjacentDeletionAndAdditionRowsShareOneChangeRegion() {
        func row(_ kind: DiffLineKind, _ index: Int) -> ReviewDocumentRow {
            .code(
                DiffLine(kind: kind, oldNumber: kind == .addition ? nil : index, newNumber: kind == .deletion ? nil : index, text: "let x = \(index)", missingNewline: false),
                fileID: "JoinedRegion.swift",
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let layout = ReviewDiffLayout.layout(rows: [row(.deletion, 1), row(.addition, 2)], width: 220, showWhitespace: false)
        #expect(layout.changeBlocks.count == 2)
        #expect(layout.changeBlocks.map(\.kind) == [.deletion, .addition])
        #expect(abs(layout.changeBlocks[0].y + layout.changeBlocks[0].height - layout.changeBlocks[1].y) < 0.01)
        #expect(layout.changeRegions.count == 1)
        #expect(abs(layout.changeRegions[0].y - 0) < 0.01)
        #expect(abs(layout.changeRegions[0].height - 36) < 0.01)
        #expect(layout.changeRegions[0].blockRange == 0..<2)
    }

    @Test func separatedChangesProduceSeparateChangeRegions() {
        func changedRow(_ index: Int) -> ReviewDocumentRow {
            .code(
                DiffLine(kind: .addition, oldNumber: nil, newNumber: index, text: "let x = \(index)", missingNewline: false),
                fileID: "SeparateRegions.swift",
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let contextRow = ReviewDocumentRow.code(
            DiffLine(kind: .context, oldNumber: 2, newNumber: 2, text: "let context = true", missingNewline: false),
            fileID: "SeparateRegions.swift",
            comparison: .unstaged,
            revision: "rev",
            hunkIndex: 0,
            lineIndex: 2
        )
        let layout = ReviewDiffLayout.layout(rows: [changedRow(1), contextRow, changedRow(3)], width: 220, showWhitespace: false)
        #expect(layout.changeBlocks.count == 2)
        #expect(layout.changeRegions.count == 2)
        #expect(layout.changeRegions[0].blockRange == 0..<1)
        #expect(layout.changeRegions[1].blockRange == 1..<2)
        #expect(abs(layout.changeRegions[0].y + layout.changeRegions[0].height - layout.changeRegions[1].y) > 0.5)
    }

    @Test func gutterWidthUsesTheWidestDigit() {
        let font = ReviewDiffLayout.codeFont
        let manual = (0...9).map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        #expect(abs(ReviewDiffLayout.widestDigitWidth(font: font) - manual) < 0.01)
        let row = ReviewDocumentRow.code(
            DiffLine(kind: .context, oldNumber: 1234, newNumber: 1234, text: "", missingNewline: false),
            fileID: "Numbers.swift",
            comparison: .unstaged,
            revision: "rev",
            hunkIndex: 0,
            lineIndex: 0
        )
        let expected = ceil(4 * manual + ReviewDiffLayout.numberLeadingInset + ReviewDiffLayout.numberTrailingInset)
        #expect(abs(ReviewDiffLayout.lineNumberGutterWidth(for: [row], font: font) - expected) < 0.01)
    }

    /// A view between the diff and the list swallows `scrollWheel`. Reaching the
    /// list anyway means the gesture was delivered to that scroll view directly,
    /// which is what keeps elastic overscroll tracking.
    @Test func verticalDiffWheelReachesTheListScrollView() {
        let list = ListScrollRecorder(frame: NSRect(x: 0, y: 0, width: 220, height: 160))
        let content = FlippedReviewListDocument(frame: NSRect(x: 0, y: 0, width: 220, height: 800))
        let swallow = WheelSwallowingView(frame: content.bounds)
        let pane = ReviewDiffPane(frame: NSRect(x: 0, y: 0, width: 220, height: 400))
        pane.reload(rows: wideDiffRows(), highlights: [:], showWhitespace: false, file: wideDiffFile())
        content.addSubview(swallow)
        swallow.addSubview(pane)
        list.documentView = content

        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 0, phase: ReviewWheelPhase.began))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 24, phase: ReviewWheelPhase.changed))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 1, dy: 18, phase: ReviewWheelPhase.changed))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 0, phase: ReviewWheelPhase.ended))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 12, phase: 0, momentum: ReviewWheelPhase.momentumBegan))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 6, dy: 4, phase: 0, momentum: ReviewWheelPhase.momentumChanged))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 0, phase: 0, momentum: ReviewWheelPhase.momentumEnded))

        #expect(list.wheels.map(\.phase.rawValue) == [
            NSEvent.Phase.began.rawValue,
            NSEvent.Phase.changed.rawValue,
            NSEvent.Phase.changed.rawValue,
            NSEvent.Phase.ended.rawValue,
            0, 0, 0
        ])
        #expect(list.wheels.map(\.momentum.rawValue) == [
            0, 0, 0, 0,
            NSEvent.Phase.began.rawValue,
            NSEvent.Phase.changed.rawValue,
            NSEvent.Phase.ended.rawValue
        ])
        #expect(list.wheels[1].dy == 24)
        #expect(pane.diffVisibleOrigin.y == 0)
    }

    @Test func horizontalDiffWheelStaysOutOfTheList() {
        let list = ListScrollRecorder(frame: NSRect(x: 0, y: 0, width: 220, height: 160))
        let content = FlippedReviewListDocument(frame: NSRect(x: 0, y: 0, width: 220, height: 800))
        let pane = ReviewDiffPane(frame: NSRect(x: 0, y: 0, width: 220, height: 140))
        pane.reload(rows: wideDiffRows(), highlights: [:], showWhitespace: false, file: wideDiffFile())
        content.addSubview(pane)
        list.documentView = content

        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 0, phase: ReviewWheelPhase.began))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 40, dy: 2, phase: ReviewWheelPhase.changed))
        pane.scrollDiffWheel(reviewWheelEvent(dx: 0, dy: 0, phase: ReviewWheelPhase.ended))

        #expect(list.wheels.isEmpty)
        #expect(pane.stickyGutterFrame.minX == 0)
    }

    @Test func preparerBuildsCompleteLayoutOffMainAndHonoursCancellation() async throws {
        let file = wideDiffFile()
        var lines: [DiffLine] = []
        var newText = ""
        for index in 0..<5000 {
            let text = "let wrappedValue\(index) = \"\(String(repeating: "abcdefghij", count: 30))\";"
            lines.append(DiffLine(kind: .addition, oldNumber: nil, newNumber: index + 1, text: text, missingNewline: false))
            newText += text + "\n"
        }
        let hunk = DiffHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 5000, header: "@@", lines: lines)
        let source = SourceSnapshot(identity: "new", text: newText, data: Data(newText.utf8), isBinary: false, hasTrailingNewline: true, exceedsBudget: false)
        let empty = SourceSnapshot(identity: "old", text: "", data: Data(), isBinary: false, hasTrailingNewline: false, exceedsBudget: false)
        let diff = FileDiff(
            fileID: file.id,
            comparison: .unstaged,
            revision: "rev",
            hunks: [hunk],
            oldSource: empty,
            newSource: source,
            limitation: .none,
            patchText: "",
            additions: 5000,
            deletions: 0
        )
        let preparer = ReviewDocumentPreparer()
        async let built = preparer.prepare(file: file, diffs: [reviewDiffKey(file.id, .unstaged): diff], revealed: [], width: 300, showWhitespace: false)
        let document = try #require(await built)
        let codeRows = document.rows.filter(\.isCode)
        #expect(codeRows.count == 5000)
        #expect(document.layout.height > 90_000)
        let firstIndex = document.rows.firstIndex(where: \.isCode)!
        let lastIndex = document.rows.lastIndex(where: \.isCode)!
        let firstWrapped = try #require(document.layout.wrappedCode[firstIndex])
        let lastWrapped = try #require(document.layout.wrappedCode[lastIndex])
        #expect(firstWrapped.visualLines.count > 1)
        #expect(firstWrapped.visualLines.first?.range.location == 0)
        #expect(lastWrapped.visualLines.count > 1)
        #expect(lastWrapped.visualLines.first?.range.location == 0)
        if case .code(let firstLine, _, _, _, _, _) = document.rows[firstIndex],
           case .code(let lastLine, _, _, _, _, _) = document.rows[lastIndex] {
            #expect(firstLine.newNumber == 1)
            #expect(lastLine.newNumber == 5000)
            let combined = (firstWrapped.visualLines.reduce(0) { $0 + $1.range.length })
            #expect(combined == (firstLine.text as NSString).length)
        } else {
            Issue.record("expected code rows")
        }

        let cancelled = Task { @MainActor in
            await preparer.prepare(file: file, diffs: [reviewDiffKey(file.id, .unstaged): diff], revealed: [], width: 300, showWhitespace: false)
        }
        cancelled.cancel()
        #expect(await cancelled.value == nil)
    }

    @Test func reviewListPreservesTopOverscrollDuringLayout() async throws {
        let repo = try makeTemporaryGitRepository()
        defer { try? FileManager.default.removeItem(at: repo) }
        for index in 0..<24 {
            let lines = (0..<(8 + index * 73 % 240)).map { "let line\($0) = \($0)" }
            try (lines.joined(separator: "\n") + "\n").write(
                to: repo.appendingPathComponent(String(format: "File%02d.swift", index)),
                atomically: true,
                encoding: .utf8
            )
        }
        let session = TerminalSession(descriptor: TabDescriptor(directory: repo.path))
        let model = CodeReviewModel(expandByDefault: true)
        model.bind(visible: true, windowID: UUID(), session: session)
        defer { model.bind(visible: false, windowID: UUID(), session: session) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while model.loadState != .ready, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.loadState == .ready)

        let host = NSHostingView(rootView: CodeReviewPanel(model: model, visible: true))
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 420, height: 480),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        while model.diffs.count != 24, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
        }
        #expect(model.diffs.count == 24)
        func diffPanes(in view: NSView) -> [ReviewDiffPane] {
            (view as? ReviewDiffPane).map { [$0] } ?? view.subviews.flatMap { diffPanes(in: $0) }
        }
        while diffPanes(in: host).count != 24, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
        }
        #expect(diffPanes(in: host).count == 24)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
        }
        let list = try #require(scrollViews(in: host).first)
        #expect((list.documentView?.frame.height ?? 0) > list.bounds.height * 3)
        var heights = [list.documentView?.frame.height ?? 0]
        for y: CGFloat in [2_000, 12_000, 24_000, 1_000_000, 0] {
            var bounds = list.contentView.bounds
            bounds.origin = NSPoint(x: 0, y: y)
            list.contentView.scroll(to: list.contentView.constrainBoundsRect(bounds).origin)
            list.reflectScrolledClipView(list.contentView)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            heights.append(list.documentView?.frame.height ?? 0)
            let document = try #require(list.documentView)
            let visible = list.documentVisibleRect
            let paneRects = diffPanes(in: host).map { $0.convert($0.bounds, to: document) }
            #expect(paneRects.contains { $0.intersects(visible) }, "No diff at scroll offset \(y): \(paneRects)")
            if y == 1_000_000 {
                #expect(paneRects.contains { abs($0.maxY - document.bounds.maxY + ShellMetrics.sidebarInset) < 1 }, "The last diff must reach the bottom of the document")
            }
        }
        var proposed = list.contentView.bounds
        proposed.origin = NSPoint(x: 0, y: -1_000_000)
        list.contentView.scroll(to: list.contentView.constrainBoundsRect(proposed).origin)
        list.reflectScrolledClipView(list.contentView)
        try await Task.sleep(for: .milliseconds(50))
        let top = list.contentView.bounds.minY
        var offsets: [CGFloat] = []
        for step in 1...12 {
            // AppKit's elastic scrolling moves the clip beyond its constrained
            // top. The next SwiftUI layout must preserve that native offset.
            list.contentView.scroll(to: NSPoint(x: 0, y: top - CGFloat(step) * 8))
            list.reflectScrolledClipView(list.contentView)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(16))
            offsets.append(list.contentView.bounds.minY - top)
        }
        let expected = (1...12).map { -CGFloat($0) * 8 }
        print("REVIEW_TOP_BOUNCE heights=\(heights) offsets=\(offsets)")
        #expect(heights.max()! - heights.min()! < 1, "Scrolling changed the document height: \(heights)")
        #expect(zip(offsets, expected).allSatisfy { abs($0 - $1) < 1 }, "Layout cancelled the elastic offsets: \(offsets)")
    }

    @Test func diffSliceFollowsListOverscrollOrigin() {
        let rows = (0..<80).map { index in
            ReviewDocumentRow.code(
                DiffLine(kind: .addition, oldNumber: nil, newNumber: index + 1, text: "let line\(index) = \(index)", missingNewline: false),
                fileID: "Overscroll.swift",
                comparison: .unstaged,
                revision: "rev",
                hunkIndex: 0,
                lineIndex: index
            )
        }
        let contentHeight = ReviewDiffLayout.layout(rows: rows, width: 240, showWhitespace: false).height
        #expect(contentHeight > 400)
        let file = ChangedFile(
            identityPath: .from("Overscroll.swift"),
            kind: .modified,
            comparisons: [
                ComparisonSummary(
                    kind: .unstaged,
                    additions: 80,
                    deletions: 0,
                    isBinary: false,
                    oldPath: nil,
                    newPath: .from("Overscroll.swift"),
                    oldMode: nil,
                    newMode: nil,
                    oldOID: nil,
                    newOID: nil
                )
            ],
            oldPath: nil
        )

        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 220))
        let clip = OverscrollClipView(frame: outer.bounds)
        outer.contentView = clip
        outer.hasVerticalScroller = false
        outer.hasHorizontalScroller = false
        outer.automaticallyAdjustsContentInsets = false
        let content = FlippedReviewListDocument(frame: NSRect(x: 0, y: 0, width: 240, height: contentHeight))
        let pane = ReviewDiffPane(frame: NSRect(x: 0, y: 0, width: 240, height: contentHeight))
        pane.reload(rows: rows, highlights: [:], showWhitespace: false, file: file)
        content.addSubview(pane)
        outer.documentView = content

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 220),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = outer
        outer.layoutSubtreeIfNeeded()

        let overscroll: CGFloat = -48
        outer.contentView.setBoundsOrigin(NSPoint(x: 0, y: overscroll))
        #expect(outer.contentView.bounds.origin.y < -20)
        pane.needsLayout = true
        pane.layoutSubtreeIfNeeded()
        pane.scrollDiffDocument(to: .zero)

        let slice = pane.diffDrawingSliceFrame
        #expect(slice.minY < -20)
        #expect(slice.height > 180)
        #expect(slice.height < 400)
        #expect(pane.stickyGutterFrame.minX == 0)
    }

    @Test func gutterNumberColorIsOpaqueAndHigherContrastThanTertiary() {
        let light = ReviewDiffMetrics.gutterNumberColor(dark: false).usingColorSpace(.sRGB)!
        let dark = ReviewDiffMetrics.gutterNumberColor(dark: true).usingColorSpace(.sRGB)!
        #expect(light.alphaComponent == 1)
        #expect(dark.alphaComponent == 1)
        #expect(light.redComponent < 0.45)
        #expect(dark.redComponent > 0.65)
    }

    @Test func gutterShowsASingleLineNumber() {
        let deletion = DiffLine(kind: .deletion, oldNumber: 678, newNumber: nil, text: "", missingNewline: false)
        let addition = DiffLine(kind: .addition, oldNumber: nil, newNumber: 678, text: "", missingNewline: false)
        let contextSame = DiffLine(kind: .context, oldNumber: 675, newNumber: 675, text: "", missingNewline: false)
        let contextShifted = DiffLine(kind: .context, oldNumber: 679, newNumber: 681, text: "", missingNewline: false)
        #expect(ReviewDiffMetrics.displayNumber(for: deletion) == "678")
        #expect(ReviewDiffMetrics.displayNumber(for: addition) == "678")
        #expect(ReviewDiffMetrics.displayNumber(for: contextSame) == "675")
        #expect(ReviewDiffMetrics.displayNumber(for: contextShifted) == "681")
    }

    @Test func highlightMapsSwiftSnapshotOntoDiffLines() {
        let oldText = "let foo = 1\nlet bar = 2\n"
        let newText = "let foo = 1\nlet baz = 3\n"
        let oldStarts = ReviewSyntaxHighlighter.lineStarts(for: oldText)
        let newStarts = ReviewSyntaxHighlighter.lineStarts(for: newText)
        #expect(oldStarts == [0, 12])
        #expect(newStarts == [0, 12])

        func keyword(at start: Int) -> SyntaxSpan {
            SyntaxSpan(utf16Start: start, utf16Length: 3, red: 0.8, green: 0.1, blue: 0.1, alpha: 1)
        }
        let fileID = "Test.swift"
        let key = reviewDiffKey(fileID, .unstaged)
        let highlights: [String: HighlightedSource] = [
            "old:\(key)": HighlightedSource(
                identity: "old",
                appearanceGeneration: 1,
                spans: [keyword(at: 0), keyword(at: 12)],
                lineStarts: oldStarts
            ),
            "new:\(key)": HighlightedSource(
                identity: "new",
                appearanceGeneration: 1,
                spans: [keyword(at: 0), keyword(at: 12)],
                lineStarts: newStarts
            ),
        ]

        let deletion = DiffLine(kind: .deletion, oldNumber: 2, newNumber: nil, text: "let bar = 2", missingNewline: false)
        let addition = DiffLine(kind: .addition, oldNumber: nil, newNumber: 2, text: "let baz = 3", missingNewline: false)
        let context = DiffLine(kind: .context, oldNumber: 1, newNumber: 1, text: "let foo = 1", missingNewline: false)

        let delRuns = ReviewHighlightMapper.runs(for: deletion, fileID: fileID, comparison: .unstaged, highlights: highlights)
        let addRuns = ReviewHighlightMapper.runs(for: addition, fileID: fileID, comparison: .unstaged, highlights: highlights)
        let ctxRuns = ReviewHighlightMapper.runs(for: context, fileID: fileID, comparison: .unstaged, highlights: highlights)

        #expect(delRuns?.count == 1)
        #expect(delRuns?.first?.location == 0 && delRuns?.first?.length == 3)
        #expect(addRuns?.count == 1)
        #expect(addRuns?.first?.location == 0 && addRuns?.first?.length == 3)
        #expect(ctxRuns?.count == 1)
        #expect(ctxRuns?.first?.location == 0 && ctxRuns?.first?.length == 3)
    }

    @Test func highlightContextFallsBackToOldWhenNewIsMissing() {
        let oldText = "let foo = 1\n"
        let oldStarts = ReviewSyntaxHighlighter.lineStarts(for: oldText)
        let fileID = "Fallback.swift"
        let key = reviewDiffKey(fileID, .unstaged)
        let highlights: [String: HighlightedSource] = [
            "old:\(key)": HighlightedSource(
                identity: "old",
                appearanceGeneration: 1,
                spans: [SyntaxSpan(utf16Start: 0, utf16Length: 3, red: 0.1, green: 0.5, blue: 0.9, alpha: 1)],
                lineStarts: oldStarts
            ),
        ]
        let context = DiffLine(kind: .context, oldNumber: 1, newNumber: 1, text: "let foo = 1", missingNewline: false)
        let runs = ReviewHighlightMapper.runs(for: context, fileID: fileID, comparison: .unstaged, highlights: highlights)
        #expect(runs?.count == 1)
        #expect(runs?.first?.location == 0 && runs?.first?.length == 3)
    }

    @Test func stickyFileHeaderStaysPinnedThenPushesOutWithTheFile() {
        let header = ReviewFileStickyMetrics.headerHeight
        let pinTop: CGFloat = 12

        #expect(ReviewFileStickyMetrics.headerOffset(sectionMinY: pinTop, sectionMaxY: 400, pinTop: pinTop) == 0)
        #expect(ReviewFileStickyMetrics.headerOffset(sectionMinY: 80, sectionMaxY: 400, pinTop: pinTop) == 0)

        let pinned = ReviewFileStickyMetrics.headerOffset(sectionMinY: -20, sectionMaxY: 500, pinTop: pinTop)
        #expect(pinned == pinTop - (-20))

        let leaving = ReviewFileStickyMetrics.headerOffset(sectionMinY: -200, sectionMaxY: 30, pinTop: pinTop)
        #expect(leaving == 30 - (-200) - header)
        #expect(-200 + leaving + header == 30)
        #expect(ReviewFileStickyMetrics.contentCull(headerOffset: leaving) == leaving)
    }

    @Test func stickyFileHeaderCullMatchesOverlap() {
        #expect(ReviewFileStickyMetrics.contentCull(headerOffset: 0) == 0)
        #expect(ReviewFileStickyMetrics.contentCull(headerOffset: 18) == 18)
        #expect(ReviewFileStickyMetrics.contentCull(headerOffset: -4) == 0)
    }

    @Test func highlightMissingSpansFallsBackToLabelColor() {
        let fileID = "Missing.swift"
        let deletion = DiffLine(kind: .deletion, oldNumber: 1, newNumber: nil, text: "let x = 1", missingNewline: false)
        #expect(ReviewHighlightMapper.runs(for: deletion, fileID: fileID, comparison: .unstaged, highlights: [:]) == nil)

        let key = reviewDiffKey(fileID, .unstaged)
        let empty = HighlightedSource(identity: "new", appearanceGeneration: 1, spans: [], lineStarts: [0])
        #expect(ReviewHighlightMapper.runs(for: deletion, fileID: fileID, comparison: .unstaged, highlights: ["old:\(key)": empty]) == nil)

        let outOfRange = HighlightedSource(
            identity: "new",
            appearanceGeneration: 1,
            spans: [SyntaxSpan(utf16Start: 0, utf16Length: 3, red: 1, green: 0, blue: 0, alpha: 1)],
            lineStarts: [0]
        )
        let badLine = DiffLine(kind: .deletion, oldNumber: 99, newNumber: nil, text: "let x = 1", missingNewline: false)
        #expect(ReviewHighlightMapper.runs(for: badLine, fileID: fileID, comparison: .unstaged, highlights: ["old:\(key)": outOfRange]) == nil)
    }
}

private final class FlippedReviewListDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class ListScrollRecorder: NSScrollView {
    struct Wheel: Equatable {
        var phase: NSEvent.Phase
        var momentum: NSEvent.Phase
        var dx: CGFloat
        var dy: CGFloat
    }

    var wheels: [Wheel] = []

    override func scrollWheel(with event: NSEvent) {
        wheels.append(Wheel(
            phase: event.phase,
            momentum: event.momentumPhase,
            dx: event.scrollingDeltaX,
            dy: event.scrollingDeltaY
        ))
    }
}

/// Stops the responder chain so a vertical wheel only reaches the list if the
/// diff scroll view forwards it to that scroll view directly.
private final class WheelSwallowingView: NSView {
    override func scrollWheel(with event: NSEvent) {}
}

/// Lets a test place the clip origin above the document, the way a rubber-band does.
private final class OverscrollClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        proposedBounds
    }
}

private enum ReviewWheelPhase {
    static let began: Int64 = 1
    static let changed: Int64 = 2
    static let ended: Int64 = 4
    static let momentumBegan: Int64 = 1
    static let momentumChanged: Int64 = 2
    static let momentumEnded: Int64 = 3
}

private func reviewWheelEvent(dx: Int32, dy: Int32, phase: Int64, momentum: Int64 = 0) -> NSEvent {
    let event = CGEvent(
        scrollWheelEvent2Source: nil,
        units: .pixel,
        wheelCount: 2,
        wheel1: dy,
        wheel2: dx,
        wheel3: 0
    )!
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
    return NSEvent(cgEvent: event)!
}

private func wideDiffFile() -> ChangedFile {
    ChangedFile(
        identityPath: .from("Wide.swift"),
        kind: .modified,
        comparisons: [
            ComparisonSummary(
                kind: .unstaged,
                additions: 1,
                deletions: 1,
                isBinary: false,
                oldPath: nil,
                newPath: .from("Wide.swift"),
                oldMode: nil,
                newMode: nil,
                oldOID: nil,
                newOID: nil
            )
        ],
        oldPath: nil
    )
}

private func wideDiffRows() -> [ReviewDocumentRow] {
    let file = wideDiffFile()
    let long = String(repeating: "let value = 1234567890; ", count: 12)
    return [
        .code(DiffLine(kind: .deletion, oldNumber: 40, newNumber: nil, text: long, missingNewline: false), fileID: file.id, comparison: .unstaged, revision: "rev", hunkIndex: 0, lineIndex: 0),
        .code(DiffLine(kind: .addition, oldNumber: nil, newNumber: 41, text: long, missingNewline: false), fileID: file.id, comparison: .unstaged, revision: "rev", hunkIndex: 0, lineIndex: 1),
        .code(DiffLine(kind: .context, oldNumber: 41, newNumber: 42, text: long, missingNewline: false), fileID: file.id, comparison: .unstaged, revision: "rev", hunkIndex: 0, lineIndex: 2)
    ]
}

private struct MaskedDiffProbe: View {
    var rows: [ReviewDocumentRow]
    var file: ChangedFile
    var height: CGFloat

    var body: some View {
        ScrollView(.vertical) {
            ProbePane(rows: rows, file: file)
                .frame(height: height, alignment: .top)
                .compositingGroup()
                .mask(alignment: .top) {
                    Rectangle().padding(.top, 12)
                }
        }
        .frame(width: 420, height: 280)
    }
}

private struct ProbePane: NSViewRepresentable {
    var rows: [ReviewDocumentRow]
    var file: ChangedFile

    func makeNSView(context: Context) -> ReviewDiffPane {
        ReviewDiffPane()
    }

    func updateNSView(_ nsView: ReviewDiffPane, context: Context) {
        nsView.reload(rows: rows, highlights: [:], showWhitespace: false, file: file)
    }
}

private func makeTemporaryGitRepository() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("prestel-review-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-c", "init.defaultBranch=main", "init"]
    process.currentDirectoryURL = url
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "PrestelTests", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "git init failed"])
    }
    return url
}
