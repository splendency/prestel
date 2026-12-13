import AppKit
import SwiftUI

// MARK: - Drag preview (tab icon + title on an accent plate)

enum TabDragPreview {
    struct Item {
        let title: String
        let symbol: TerminalProgramIcon
    }

    static let iconSide: CGFloat = 20
    static let iconGap: CGFloat = 8
    static let iconLeading: CGFloat = 8
    static let plateHorizontalPadding: CGFloat = 6
    static let plateCornerRadius: CGFloat = 6
    static let height: CGFloat = 28
    static let maxTitleWidth: CGFloat = 180
    static let canvasPadding: CGFloat = 10
    private static let stackOffset: CGFloat = 5

    static func size(for title: String) -> CGSize {
        CGSize(width: iconSide + iconGap + titleWidth(for: title) + plateHorizontalPadding, height: height)
    }

    static func titleWidth(for title: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        return min(max(ceil(width), 12), maxTitleWidth)
    }

    static func image(title: String, symbol: TerminalProgramIcon, appearance: NSAppearance) -> NSImage {
        image(items: [Item(title: title, symbol: symbol)], totalCount: 1, appearance: appearance)
    }

    /// Lume-style stacked reorder art. The grabbed tab stays in front, up to
    /// two selected companions peek from behind, and a badge shows block size.
    static func image(items: [Item], totalCount: Int, appearance: NSAppearance) -> NSImage {
        let visible = Array(items.prefix(3))
        let fallback = visible.isEmpty ? [Item(title: "Tab", symbol: "terminal")] : visible
        let largest = fallback.map { size(for: $0.title) }.reduce(CGSize.zero) { current, next in
            CGSize(width: max(current.width, next.width), height: max(current.height, next.height))
        }
        let stack = CGFloat(max(0, fallback.count - 1)) * stackOffset
        let canvasSize = CGSize(
            width: largest.width + canvasPadding * 2 + stack,
            height: largest.height + canvasPadding * 2 + stack
        )
        return NSImage(size: canvasSize, flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                for (index, item) in fallback.enumerated().reversed() {
                    let offset = CGFloat(index) * stackOffset
                    drawStackItem(
                        item,
                        at: CGPoint(x: canvasPadding + offset, y: canvasPadding + offset),
                        index: index
                    )
                }
                if totalCount > 1 {
                    drawCountBadge(totalCount, canvasSize: canvasSize)
                }
            }
            return true
        }
    }

    private static func drawStackItem(_ item: Item, at origin: CGPoint, index: Int) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let itemSize = size(for: item.title)
        context.saveGState()
        context.translateBy(x: origin.x + itemSize.width / 2, y: origin.y + itemSize.height / 2)
        let angle: CGFloat = index == 0 ? 0 : (index.isMultiple(of: 2) ? -1.8 : 1.8) * .pi / 180
        context.rotate(by: angle)
        let scale = 1 - CGFloat(index) * 0.025
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -itemSize.width / 2, y: -itemSize.height / 2)
        context.setAlpha(1 - CGFloat(index) * 0.12)
        draw(title: item.title, symbol: item.symbol, in: CGRect(origin: .zero, size: itemSize))
        context.restoreGState()
    }

    private static func drawCountBadge(_ count: Int, canvasSize: CGSize) {
        let width: CGFloat = count > 99 ? 30 : 22
        let badge = CGRect(x: 1, y: canvasSize.height - 23, width: width, height: 22)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: badge).fill()
        NSColor.white.withAlphaComponent(0.72).setStroke()
        NSBezierPath(ovalIn: badge).stroke()
        let text = String(count) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        text.draw(
            at: CGPoint(x: badge.midX - textSize.width / 2, y: badge.midY - textSize.height / 2),
            withAttributes: attributes
        )
    }

    private static func draw(title: String, symbol: TerminalProgramIcon, in rect: CGRect) {
        let iconRect = CGRect(x: 0, y: (rect.height - iconSide) / 2, width: iconSide, height: iconSide)
        let nameX = iconSide + iconGap
        let nameWidth = titleWidth(for: title)
        let plate = CGRect(
            x: nameX - plateHorizontalPadding,
            y: (rect.height - iconSide) / 2,
            width: plateHorizontalPadding + nameWidth + plateHorizontalPadding,
            height: iconSide
        )

        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: plate, xRadius: plateCornerRadius, yRadius: plateCornerRadius).fill()

        switch SidebarDefaults.currentTabIconStyle {
        case .original:
            TerminalProgramIconArt.drawAppIcon(symbol, in: iconRect)
        case .plain:
            TerminalProgramIconArt.draw(symbol, in: iconRect.insetBy(dx: 3, dy: 3), color: .labelColor)
        case .soft:
            TerminalProgramIconArt.drawSoftBox(symbol, in: iconRect)
        }

        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let nameSize = (title as NSString).size(withAttributes: [.font: font])
        let textRect = CGRect(
            x: nameX,
            y: plate.midY - nameSize.height / 2,
            width: nameWidth,
            height: nameSize.height
        )
        (title as NSString).draw(in: textRect, withAttributes: [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ])
    }
}

// MARK: - Insertion pin

struct TabInsertionPin: View {
    var width: CGFloat
    /// Shifts the needle in from the leading edge. The trailing edge stays put,
    /// so a drop inside a folder draws a shorter pin, same as Lume's track reorder indicator.
    var leadingIndent: CGFloat = 0

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 2)

            Circle()
                .stroke(Color.accentColor, lineWidth: 2)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                .frame(width: 8, height: 8)
                .offset(x: -4)
        }
        .frame(width: max(20, width - 20 - leadingIndent), height: TabInsertionGeometry.pinHeight)
        .padding(.leading, 10 + leadingIndent)
        .padding(.trailing, 10)
        .frame(width: width, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
