import AppKit
import CoreText
import Foundation

@MainActor
final class ReviewSelectionController {
    var selection: ReviewLineSelection?
    private(set) var anchorRow: Int?
    var onChange: (() -> Void)?

    func clear() {
        selection = nil
        anchorRow = nil
        onChange?()
    }

    func select(fileID: String, comparison: FileComparisonKind, revision: String, row: Int, utf16: Int, extending: Bool) {
        if extending, var current = selection, current.fileID == fileID, current.comparison == comparison, current.revision == revision {
            current.endRow = row
            current.endUTF16 = utf16
            selection = current
        } else {
            selection = ReviewLineSelection(
                fileID: fileID,
                comparison: comparison,
                revision: revision,
                startRow: row,
                endRow: row,
                startUTF16: utf16,
                endUTF16: utf16
            )
            anchorRow = row
        }
        onChange?()
    }

    func selectAll(fileID: String, comparison: FileComparisonKind, revision: String, lastRow: Int, lastUTF16: Int) {
        selection = ReviewLineSelection(
            fileID: fileID,
            comparison: comparison,
            revision: revision,
            startRow: 0,
            endRow: lastRow,
            startUTF16: 0,
            endUTF16: lastUTF16
        )
        onChange?()
    }

    func contains(fileID: String, comparison: FileComparisonKind, row: Int) -> Bool {
        guard let selection, selection.fileID == fileID, selection.comparison == comparison else { return false }
        let bounds = selection.orderedBounds
        return (bounds.fromRow...bounds.toRow).contains(row)
    }

    func utf16Range(fileID: String, comparison: FileComparisonKind, row: Int, lineLength: Int) -> NSRange? {
        guard let selection, selection.fileID == fileID, selection.comparison == comparison else { return nil }
        let bounds = selection.orderedBounds
        guard (bounds.fromRow...bounds.toRow).contains(row) else { return nil }
        if bounds.fromRow == bounds.toRow {
            let loc = min(max(0, bounds.fromUTF16), lineLength)
            let end = min(max(loc, bounds.toUTF16), lineLength)
            return NSRange(location: loc, length: end - loc)
        }
        if row == bounds.fromRow {
            let loc = min(max(0, bounds.fromUTF16), lineLength)
            return NSRange(location: loc, length: lineLength - loc)
        }
        if row == bounds.toRow {
            let len = min(max(0, bounds.toUTF16), lineLength)
            return NSRange(location: 0, length: len)
        }
        return NSRange(location: 0, length: lineLength)
    }

    func copyText(from rows: [ReviewDocumentRow]) -> String {
        guard let selection else { return "" }
        let bounds = selection.orderedBounds
        var lines: [String] = []
        var codeIndex = -1
        for row in rows {
            guard case .code(let line, let fileID, let comparison, _, _, _) = row else { continue }
            guard fileID == selection.fileID, comparison == selection.comparison else { continue }
            codeIndex += 1
            guard codeIndex >= bounds.fromRow && codeIndex <= bounds.toRow else { continue }
            let ns = line.text as NSString
            if let range = utf16Range(fileID: fileID, comparison: comparison, row: codeIndex, lineLength: ns.length) {
                lines.append(ns.substring(with: range))
            }
        }
        return lines.joined(separator: "\n")
    }
}

enum ReviewDocumentRow: Hashable, Sendable {
    case fileHeader(ChangedFile)
    case comparisonHeader(ChangedFile, ComparisonSummary)
    case message(String, String)
    case folded(fileID: String, title: String, hunkIndex: Int)
    case hunkHeader(String)
    case code(DiffLine, fileID: String, comparison: FileComparisonKind, revision: String, hunkIndex: Int, lineIndex: Int)
    case spacing(String)

    var isCode: Bool {
        if case .code = self { return true }
        return false
    }
}

enum ReviewDocumentBuilder {
    static func rows(
        files: [ChangedFile],
        diffs: [String: FileDiff],
        presentation: ReviewPresentationState
    ) -> [ReviewDocumentRow] {
        var rows: [ReviewDocumentRow] = []
        for file in files {
            rows.append(.fileHeader(file))
            if presentation.expandedFileIDs.contains(file.id) {
                rows.append(contentsOf: bodyRows(file: file, diffs: diffs, presentation: presentation))
            }
            rows.append(.spacing(file.id))
        }
        return rows
    }

    static func bodyRows(
        file: ChangedFile,
        diffs: [String: FileDiff],
        presentation: ReviewPresentationState
    ) -> [ReviewDocumentRow] {
        var rows: [ReviewDocumentRow] = []
        let multiple = file.comparisons.count > 1
        for comparison in file.comparisons {
            if multiple {
                rows.append(.comparisonHeader(file, comparison))
            }
            let key = reviewDiffKey(file.id, comparison.kind)
            if let diff = diffs[key] {
                rows.append(contentsOf: diffRows(file: file, comparison: comparison, diff: diff, presentation: presentation))
            } else {
                rows.append(.message(file.id, "Loading diff…"))
            }
        }
        return rows
    }

    static func height(of row: ReviewDocumentRow) -> CGFloat {
        switch row {
        case .fileHeader: 40
        case .comparisonHeader: 28
        case .message: 32
        case .folded: 24
        case .hunkHeader: 22
        case .code: 18
        case .spacing: 8
        }
    }

    static func contentHeight(of rows: [ReviewDocumentRow]) -> CGFloat {
        rows.reduce(0) { $0 + height(of: $1) }
    }

    static func viewportHeight(of rows: [ReviewDocumentRow]) -> CGFloat {
        min(max(contentHeight(of: rows), 72), 420)
    }

    private static func diffRows(
        file: ChangedFile,
        comparison: ComparisonSummary,
        diff: FileDiff,
        presentation: ReviewPresentationState
    ) -> [ReviewDocumentRow] {
        switch diff.limitation {
        case .none:
            break
        case .large(let reason):
            return [.message(file.id, reason)]
        case .binary:
            return [.message(file.id, "Binary file changed.")]
        case .unsupportedEncoding:
            return [.message(file.id, "Text preview is unavailable for this encoding.")]
        case .truncated:
            return [.message(file.id, "This diff was truncated.")]
        case .symlink(let target):
            return [.message(file.id, "Symlink changed: \(target)")]
        case .submodule(let summary):
            return [.message(file.id, summary)]
        case .conflictPreview:
            break
        case .modeOnly:
            return [.message(file.id, "File mode changed.")]
        }

        var rows: [ReviewDocumentRow] = []
        let revealed = presentation.revealedContext[file.id] ?? []
        if let old = diff.oldSource, let new = diff.newSource, let oldText = old.text, new.text != nil, !old.exceedsBudget, !new.exceedsBudget {
            rows.append(contentsOf: foldedRows(file: file, comparison: comparison.kind, diff: diff, oldLines: splitLines(oldText), revealed: revealed))
        } else {
            for (hunkIndex, hunk) in diff.hunks.enumerated() {
                rows.append(.hunkHeader(hunk.header))
                for (lineIndex, line) in hunk.lines.enumerated() {
                    rows.append(.code(line, fileID: file.id, comparison: comparison.kind, revision: diff.revision, hunkIndex: hunkIndex, lineIndex: lineIndex))
                }
            }
        }
        return rows
    }

    private static func foldedRows(
        file: ChangedFile,
        comparison: FileComparisonKind,
        diff: FileDiff,
        oldLines: [String],
        revealed: Set<Int>
    ) -> [ReviewDocumentRow] {
        var rows: [ReviewDocumentRow] = []
        var oldCursor = 1
        var newCursor = 1
        for (hunkIndex, hunk) in diff.hunks.enumerated() {
            let hiddenOld = max(0, hunk.oldStart - oldCursor)
            if hiddenOld > 0 {
                if revealed.contains(hunkIndex) || hiddenOld <= ReviewBudgets.contextLines {
                    let count = hiddenOld
                    for offset in 0..<count {
                        let oldNumber = oldCursor + offset
                        let newNumber = newCursor + offset
                        let text = oldLines.indices.contains(oldNumber - 1) ? oldLines[oldNumber - 1] : ""
                        rows.append(.code(
                            DiffLine(kind: .context, oldNumber: oldNumber, newNumber: newNumber, text: text, missingNewline: false),
                            fileID: file.id,
                            comparison: comparison,
                            revision: diff.revision,
                            hunkIndex: hunkIndex,
                            lineIndex: -offset - 1
                        ))
                    }
                } else {
                    rows.append(.folded(fileID: file.id, title: "\(hiddenOld) unchanged lines", hunkIndex: hunkIndex))
                }
            }
            for (lineIndex, line) in hunk.lines.enumerated() {
                rows.append(.code(line, fileID: file.id, comparison: comparison, revision: diff.revision, hunkIndex: hunkIndex, lineIndex: lineIndex))
            }
            oldCursor = max(oldCursor, hunk.oldStart + hunk.oldCount)
            newCursor = max(newCursor, hunk.newStart + hunk.newCount)
        }
        let trailing = oldLines.isEmpty ? 0 : max(0, oldLines.count - (oldCursor - 1))
        if trailing > 0 {
            let marker = diff.hunks.count
            if revealed.contains(marker) {
                for offset in 0..<trailing {
                    let oldNumber = oldCursor + offset
                    let newNumber = newCursor + offset
                    let text = oldLines.indices.contains(oldNumber - 1) ? oldLines[oldNumber - 1] : ""
                    rows.append(.code(
                        DiffLine(kind: .context, oldNumber: oldNumber, newNumber: newNumber, text: text, missingNewline: false),
                        fileID: file.id,
                        comparison: comparison,
                        revision: diff.revision,
                        hunkIndex: marker,
                        lineIndex: -offset - 1
                    ))
                }
            } else {
                rows.append(.folded(fileID: file.id, title: "\(trailing) unchanged lines", hunkIndex: marker))
            }
        }
        return rows
    }

    private static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if text.hasSuffix("\n") && lines.last == "" { lines.removeLast() }
        return lines
    }
}


struct ReviewDiffVisualLine: Sendable, Equatable {
    let range: NSRange
    let x: CGFloat
    let width: CGFloat
    let lineIndex: Int
}

/// Immutably shared across the preparation actor and the pane; the attributed
/// string is never mutated after `makeAttributedCode` builds it.
struct ReviewDiffWrappedCode: @unchecked Sendable {
    let attributedText: NSAttributedString
    let visualLines: [ReviewDiffVisualLine]
}

struct ReviewDiffChangeBlock: Sendable {
    var kind: DiffLineKind
    var y: CGFloat
    var height: CGFloat
}

struct ReviewDiffChangeRegion: Sendable {
    var y: CGFloat
    var height: CGFloat
    var blockRange: Range<Int>
}

/// Width-bound geometry for one diff document. `offsets` is row-indexed;
/// wrapped code ranges are UTF-16 ranges in the original line text (the
/// whitespace presentation substitutions are one-for-one UTF-16 units).
struct ReviewDiffLayout: Sendable {
    let offsets: [CGFloat]
    let heights: [CGFloat]
    let height: CGFloat
    let width: CGFloat
    let gutterWidth: CGFloat
    let markerSlotWidth: CGFloat
    let codeStartX: CGFloat
    let codeWidth: CGFloat
    let changeBlocks: [ReviewDiffChangeBlock]
    let changeRegions: [ReviewDiffChangeRegion]
    let wrappedCode: [Int: ReviewDiffWrappedCode]

    nonisolated(unsafe) static let codeFont = PrestelMono.font(size: 12)
    static let lineHeight: CGFloat = 18
    static let textDrawingHeight: CGFloat = 16
    static let hangingIndent: CGFloat = 14
    static let markerWidth: CGFloat = 14
    static let codeLeadingInset: CGFloat = 4
    static let numberLeadingInset: CGFloat = 8
    static let numberTrailingInset: CGFloat = 4
    static let trailingInset: CGFloat = 8
    static let blockCornerRadius: CGFloat = 8

    init(rows: [ReviewDocumentRow], width: CGFloat, showWhitespace: Bool, cancelled: () -> Bool = { false }) {
        let normalizedWidth = Self.normalizedWidth(width)
        let gutter = Self.lineNumberGutterWidth(for: rows, font: Self.codeFont)
        let codeStart = gutter + Self.markerWidth + Self.codeLeadingInset
        let availableCodeWidth = max(normalizedWidth - codeStart - Self.trailingInset, 1)

        var offsets: [CGFloat] = []
        var heights: [CGFloat] = []
        var wrapped: [Int: ReviewDiffWrappedCode] = [:]
        var blocks: [ReviewDiffChangeBlock] = []
        var regions: [ReviewDiffChangeRegion] = []
        var activeKind: DiffLineKind?
        var activeStartY: CGFloat = 0
        var activeEndY: CGFloat = 0
        var activeRegionStartY: CGFloat = 0
        var activeRegionEndY: CGFloat = 0
        var activeRegionStartBlockIndex = 0
        var regionIsActive = false
        var y: CGFloat = 0

        func flushBlock() {
            guard let kind = activeKind else { return }
            blocks.append(ReviewDiffChangeBlock(kind: kind, y: activeStartY, height: activeEndY - activeStartY))
            activeKind = nil
        }

        func flushRegion() {
            guard regionIsActive else { return }
            regions.append(ReviewDiffChangeRegion(
                y: activeRegionStartY,
                height: activeRegionEndY - activeRegionStartY,
                blockRange: activeRegionStartBlockIndex..<blocks.count
            ))
            regionIsActive = false
        }

        offsets.reserveCapacity(rows.count)
        heights.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            if index % 64 == 0, cancelled() { break }
            offsets.append(y)
            var rowHeight = ReviewDocumentBuilder.height(of: row)
            if case .code(let line, _, _, _, _, _) = row {
                let attributed = Self.makeAttributedCode(line: line, showWhitespace: showWhitespace)
                let visualLines = Self.wrap(attributed: attributed, width: availableCodeWidth)
                wrapped[index] = ReviewDiffWrappedCode(attributedText: attributed, visualLines: visualLines)
                rowHeight = Self.lineHeight * CGFloat(visualLines.count)
            }
            heights.append(rowHeight)

            if case .code(let line, _, _, _, _, _) = row,
               line.kind == .addition || line.kind == .deletion {
                if !regionIsActive {
                    regionIsActive = true
                    activeRegionStartY = y
                    activeRegionStartBlockIndex = blocks.count
                }
                activeRegionEndY = y + rowHeight

                if activeKind == line.kind {
                    activeEndY = y + rowHeight
                } else {
                    flushBlock()
                    activeKind = line.kind
                    activeStartY = y
                    activeEndY = y + rowHeight
                }
            } else {
                flushBlock()
                flushRegion()
            }
            y += rowHeight
        }
        flushBlock()
        flushRegion()

        self.offsets = offsets
        self.heights = heights
        self.height = y
        self.width = normalizedWidth
        self.gutterWidth = gutter
        self.markerSlotWidth = gutter > 0 ? Self.markerWidth : 0
        self.codeStartX = gutter > 0 ? codeStart : 0
        self.codeWidth = availableCodeWidth
        self.changeBlocks = blocks
        self.changeRegions = regions
        self.wrappedCode = wrapped
    }

    static func layout(rows: [ReviewDocumentRow], width: CGFloat, showWhitespace: Bool) -> ReviewDiffLayout {
        ReviewDiffLayoutStore.shared.layout(rows: rows, width: width, showWhitespace: showWhitespace)
    }

    static func normalizedWidth(_ width: CGFloat) -> CGFloat {
        (max(width, 1) * 2).rounded(.down) / 2
    }

    static func makeAttributedCode(line: DiffLine, showWhitespace: Bool) -> NSAttributedString {
        var display = line.text
        if showWhitespace {
            display = display.replacingOccurrences(of: " ", with: "·").replacingOccurrences(of: "\t", with: "→")
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        let immutableParagraph = (paragraph.copy() as? NSParagraphStyle) ?? paragraph
        return NSAttributedString(string: display, attributes: [
            .font: codeFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: immutableParagraph
        ])
    }

    static func lineNumberGutterWidth(for rows: [ReviewDocumentRow], font: NSFont) -> CGFloat {
        var maxNumber = 1
        var sawCode = false
        for row in rows {
            if case .code(let line, _, _, _, _, _) = row {
                sawCode = true
                maxNumber = max(maxNumber, line.oldNumber ?? 1, line.newNumber ?? 1)
            }
        }
        guard sawCode else { return 0 }
        let digits = max(3, String(maxNumber).count)
        return ceil(CGFloat(digits) * widestDigitWidth(font: font) + numberLeadingInset + numberTrailingInset)
    }

    static func widestDigitWidth(font: NSFont) -> CGFloat {
        var width: CGFloat = 0
        for digit in 0...9 {
            width = max(width, (String(digit) as NSString).size(withAttributes: [.font: font]).width)
        }
        return max(width, 1)
    }

    static func wrap(attributed: NSAttributedString, width: CGFloat) -> [ReviewDiffVisualLine] {
        let length = attributed.length
        guard length > 0 else {
            return [ReviewDiffVisualLine(range: NSRange(location: 0, length: 0), x: 0, width: 0, lineIndex: 0)]
        }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed as CFAttributedString)
        var lines: [ReviewDiffVisualLine] = []
        var start = 0
        while start < length {
            let continuation = !lines.isEmpty
            let available = max(1, width - (continuation ? hangingIndent : 0))
            var count = min(CTTypesetterSuggestLineBreak(typesetter, start, Double(available)), length - start)
            let suggestedRange = NSRange(location: start, length: count)
            var suggestedWidth: CGFloat?
            if count > 0 {
                let measured = measureWidth(attributed, range: suggestedRange)
                if measured <= available + 0.5 {
                    suggestedWidth = measured
                } else {
                    count = clusterFittingLength(attributed: attributed, start: start, limit: length, width: available)
                }
            } else {
                count = clusterFittingLength(attributed: attributed, start: start, limit: length, width: available)
            }
            if count <= 0 {
                count = min(1, length - start)
            }
            let range = NSRange(location: start, length: count)
            let acceptedWidth = range == suggestedRange ? suggestedWidth : nil
            lines.append(ReviewDiffVisualLine(
                range: range,
                x: continuation ? hangingIndent : 0,
                width: acceptedWidth ?? measureWidth(attributed, range: range),
                lineIndex: lines.count
            ))
            start = NSMaxRange(range)
        }
        return lines
    }

    static func measureWidth(_ attributed: NSAttributedString, range: NSRange) -> CGFloat {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= attributed.length else { return 0 }
        guard let line = ctLine(attributed, range: range) else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    static func stringIndex(in attributed: NSAttributedString, range: NSRange, x: CGFloat) -> Int {
        guard range.length > 0, let line = ctLine(attributed, range: range) else { return range.location }
        let index = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        if index == kCFNotFound { return x <= 0 ? range.location : NSMaxRange(range) }
        return min(max(range.location, range.location + index), NSMaxRange(range))
    }

    static func ctLine(_ attributed: NSAttributedString, range: NSRange) -> CTLine? {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= attributed.length else { return nil }
        return CTLineCreateWithAttributedString(attributed.attributedSubstring(from: range) as CFAttributedString)
    }

    private static func clusterFittingLength(attributed: NSAttributedString, start: Int, limit: Int, width: CGFloat) -> Int {
        let string = attributed.string as NSString
        var ends: [Int] = []
        var cursor = start
        // Accumulate cluster ends only until a power-of-two count measures
        // past the width; scanning the whole suffix here was quadratic across
        // the wrap loop for long lines.
        var probe = 1
        while cursor < limit {
            let next = NSMaxRange(string.rangeOfComposedCharacterSequence(at: cursor))
            guard next > cursor else { break }
            ends.append(next)
            cursor = next
            if ends.count == probe {
                if measureWidth(attributed, range: NSRange(location: start, length: cursor - start)) > width {
                    break
                }
                probe *= 2
            }
        }
        guard let firstEnd = ends.first else { return 0 }
        let firstLength = firstEnd - start
        if measureWidth(attributed, range: NSRange(location: start, length: firstLength)) >= width {
            return firstLength
        }
        var low = 1
        var high = ends.count
        var best = 1
        while low <= high {
            let middle = (low + high) / 2
            let length = ends[middle - 1] - start
            if measureWidth(attributed, range: NSRange(location: start, length: length)) <= width {
                best = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return ends[best - 1] - start
    }

    func rowIndex(atY y: CGFloat) -> Int? {
        guard y >= 0, y < height, !heights.isEmpty else { return nil }
        var low = 0
        var high = heights.count
        while low < high {
            let middle = (low + high) / 2
            let minY = offsets[middle]
            let maxY = minY + heights[middle]
            if y < minY {
                high = middle
            } else if y >= maxY {
                low = middle + 1
            } else {
                return middle
            }
        }
        return nil
    }

    func rowIndexesIntersecting(_ rect: NSRect) -> Range<Int> {
        guard !heights.isEmpty, rect.maxY > 0, rect.minY < height else { return 0..<0 }
        let startY = max(rect.minY, 0)
        let start = rowIndex(atY: startY) ?? 0
        var end = start
        let limit = min(rect.maxY, height)
        while end < heights.count, offsets[end] < limit {
            end += 1
        }
        return start..<max(start, end)
    }
}

private final class ReviewDiffLayoutStore: @unchecked Sendable {
    struct Key: Hashable {
        var rows: [ReviewDocumentRow]
        var width: CGFloat
        var showWhitespace: Bool
    }

    static let shared = ReviewDiffLayoutStore()

    private let lock = NSLock()
    private var entries: [Key: ReviewDiffLayout] = [:]
    private var order: [Key] = []

    func layout(rows: [ReviewDocumentRow], width: CGFloat, showWhitespace: Bool) -> ReviewDiffLayout {
        let key = Key(rows: rows, width: ReviewDiffLayout.normalizedWidth(width), showWhitespace: showWhitespace)
        lock.lock()
        if let cached = entries[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let layout = ReviewDiffLayout(rows: rows, width: key.width, showWhitespace: showWhitespace)
        lock.lock()
        if entries[key] == nil {
            order.append(key)
        }
        entries[key] = layout
        if order.count > 96 {
            let remove = order.prefix(32)
            for old in remove {
                entries.removeValue(forKey: old)
            }
            order.removeFirst(32)
        }
        lock.unlock()
        return layout
    }
}

@MainActor
enum ReviewFocus {
    static func isProtected(_ responder: NSResponder?) -> Bool {
        var current = responder
        while let node = current {
            if node is ReviewFocusOwning { return true }
            current = node.nextResponder
        }
        return false
    }
}

protocol ReviewFocusOwning: AnyObject {}


struct PreparedReviewDocument: Sendable {
    let rows: [ReviewDocumentRow]
    let layout: ReviewDiffLayout
    let isMessageOnly: Bool
}

actor ReviewDocumentPreparer {
    func prepare(file: ChangedFile, diffs: [String: FileDiff], revealed: Set<Int>, width: CGFloat, showWhitespace: Bool) -> PreparedReviewDocument? {
        guard !Task.isCancelled, width > 1 else { return nil }
        var presentation = ReviewPresentationState()
        presentation.revealedContext[file.id] = revealed
        let rows = ReviewDocumentBuilder.bodyRows(file: file, diffs: diffs, presentation: presentation)
        guard !Task.isCancelled else { return nil }
        let layout = ReviewDiffLayout(rows: rows, width: width, showWhitespace: showWhitespace, cancelled: { Task.isCancelled })
        guard !Task.isCancelled else { return nil }
        return PreparedReviewDocument(rows: rows, layout: layout, isMessageOnly: !rows.contains(where: \.isCode))
    }
}
