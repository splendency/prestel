import AppKit
import SwiftUI

extension View {
    /// Attach inside the scroll document, where AppKit can locate its clip view.
    func progressiveScrollContent() -> some View {
        background { ScrollEdgeInstaller().allowsHitTesting(false).accessibilityHidden(true) }
    }

    func softScrollBar<Bar: View>(_ edge: VerticalEdge, @ViewBuilder bar: () -> Bar) -> some View {
        systemScrollEdgeEffectHidden(edge)
            .safeAreaInset(edge: edge, spacing: 0, content: bar)
    }

    @ViewBuilder
    private func systemScrollEdgeEffectHidden(_ edge: VerticalEdge) -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: edge == .top ? .top : .bottom)
        } else {
            self
        }
    }

    @ViewBuilder
    func topSafeAreaBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: .top, spacing: 0, content: bar)
        } else {
            safeAreaInset(edge: .top, spacing: 0, content: bar)
        }
    }

    @ViewBuilder
    func hardScrollEdgeEffect(_ edges: Edge.Set) -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: edges)
        } else {
            self
        }
    }
}

private struct ScrollEdgeInstaller: NSViewRepresentable {
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency

    func makeNSView(context: Context) -> SoftScrollEdgeEffectView {
        SoftScrollEdgeEffectView(frame: .zero)
    }

    func updateNSView(_ view: SoftScrollEdgeEffectView, context: Context) {
        if view.reduceTransparency != reduceTransparency {
            view.reduceTransparency = reduceTransparency
            view.needsLayout = true
        }
    }

    static func dismantleNSView(_ view: SoftScrollEdgeEffectView, coordinator: ()) {
        view.detach()
    }
}


/// Keep both ramps in viewport coordinates. AppKit scrolls the document
/// underneath them without a bounds-change callback or a second copy of rows.
final class SoftScrollEdgeEffectView: NSView {
    var reduceTransparency = false
    private weak var scroll: NSScrollView?
    private let fade = CAGradientLayer()
    private let top = EdgeBackdrop(atTop: true)
    private let bottom = EdgeBackdrop(atTop: false)
    private struct Layout: Equatable {
        let frame, bounds: CGRect
        let top, bottom: CGFloat
        let flipped, reduced: Bool
    }
    private var lastLayout: Layout?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detach() } else { needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard window != nil, let list = enclosingScrollView else { return }
        if scroll !== list {
            detach()
            scroll = list
            for view in [list, list.contentView] {
                view.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(sync),
                    name: NSView.frameDidChangeNotification, object: view)
            }
        }
        sync()
    }

    func detach() {
        NotificationCenter.default.removeObserver(self)
        if let layer = scroll?.layer, layer.mask === fade { layer.mask = nil }
        top.removeFromSuperview()
        bottom.removeFromSuperview()
        lastLayout = nil
        scroll = nil
    }

    @objc private func sync() {
        guard let scroll, let parent = scroll.superview, let viewport = scroll.layer else { return }
        let bounds = scroll.bounds
        let h = bounds.height
        let insets = scroll.contentInsets
        // Short lists can also move under either bar during rubber-banding.
        let topInset = max(0, insets.top), bottomInset = max(0, insets.bottom)
        let fit = min(1, h / max(1, topInset + bottomInset))
        let layout = Layout(frame: scroll.frame, bounds: bounds,
                            top: topInset * fit, bottom: bottomInset * fit,
                            flipped: scroll.isFlipped, reduced: reduceTransparency)
        guard layout != lastLayout else { return }
        lastLayout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard layout.top > 0 || layout.bottom > 0 else {
            top.removeFromSuperview()
            bottom.removeFromSuperview()
            if viewport.mask === fade { viewport.mask = nil }
            return
        }

        func place(_ strip: EdgeBackdrop, inset: CGFloat, atTop: Bool) {
            guard inset > 0, !reduceTransparency else {
                strip.removeFromSuperview()
                return
            }
            let y = atTop == layout.flipped ? bounds.minY : bounds.maxY - inset
            let rect = CGRect(x: bounds.minX, y: y, width: bounds.width, height: inset)
            strip.frame = scroll.convert(rect, to: parent)
            if strip.superview !== parent {
                parent.addSubview(strip, positioned: .above, relativeTo: scroll)
            }
            strip.sync()
        }

        place(top, inset: layout.top, atTop: true)
        place(bottom, inset: layout.bottom, atTop: false)
        // Lume automation graph's content falloff, rotated into the bar.
        // Both the fade and the blur reach neutral at the first visible row.
        var locations: [NSNumber] = []
        var colors: [CGColor] = []
        func stop(_ y: CGFloat, _ alpha: CGFloat) {
            locations.append(NSNumber(value: Double(y / h)))
            colors.append(CGColor(gray: 1, alpha: alpha))
        }
        func ramp(_ inset: CGFloat, atTop: Bool) {
            let outer = atTop ? 0 : h
            let inner = atTop ? inset : h - inset
            if inset == 0 {
                stop(outer, 1)
            } else if reduceTransparency {
                stop(inner, atTop ? 0 : 1)
                stop(inner, atTop ? 1 : 0)
            } else {
                for i in 0...32 {
                    let u = CGFloat(atTop ? 32 - i : i) / 32
                    stop(inner + (outer - inner) * u, EdgeBackdrop.contentAlpha(forNormalizedDistance: u))
                }
            }
        }
        ramp(layout.top, atTop: true)
        ramp(layout.bottom, atTop: false)
        fade.frame = bounds
        fade.startPoint = CGPoint(x: 0.5, y: layout.flipped ? 0 : 1)
        fade.endPoint = CGPoint(x: 0.5, y: layout.flipped ? 1 : 0)
        fade.locations = locations
        fade.colors = colors
        if viewport.mask !== fade { viewport.mask = fade }
    }
}

/// Lume's LeadingProgressiveBlurView, with its ramp running vertically.
/// Only these two transparent siblings sample the backdrop. The scrolling
/// layer keeps its original compositing and owns just the opacity gradient.
final class EdgeBackdrop: NSView {
    static let defaultMaxBlurRadius: CGFloat = 14
    static let minimumContentAlpha: CGFloat = 0.22
    private let atTop: Bool
    private let sides = CAGradientLayer()
    private var blurFilter: NSObject?
    private var lastSize: CGSize = .zero
    private var lastScale: CGFloat = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func blurProgress(forNormalizedDistance u: CGFloat) -> CGFloat {
        let clamped = min(max(u, 0), 1)
        return pow(clamped, 1.25)
    }

    static func contentAlpha(forNormalizedDistance u: CGFloat) -> CGFloat {
        let clamped = min(max(u, 0), 1)
        let eased = 1 - pow(clamped, 1.35)
        return minimumContentAlpha + (1 - minimumContentAlpha) * eased
    }

    override func makeBackingLayer() -> CALayer {
        if let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type {
            let layer = cls.init()
            layer.setValue(1.0, forKey: "scale")
            if layer.responds(to: NSSelectorFromString("setEnabled:")) {
                layer.setValue(false, forKey: "enabled")
            }
            return layer
        }
        return CALayer()
    }

    init(atTop: Bool) {
        self.atTop = atTop
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor

        // The terminal and window material meet at the sides of the bar.
        // Blend out only inside the empty horizontal padding.
        let clear = CGColor(gray: 1, alpha: 0)
        let solid = CGColor(gray: 1, alpha: 1)
        sides.colors = [clear, solid, solid, clear]
        sides.startPoint = CGPoint(x: 0, y: 0.5)
        sides.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = sides
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sync()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastSize = .zero
        sync()
    }

    override func viewDidHide() {
        super.viewDidHide()
        disableBackdrop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        lastSize = .zero
        sync()
    }

    override func layout() {
        super.layout()
        sync()
    }

    private func disableBackdrop() {
        lastSize = .zero
        layer?.filters = nil
        layer?.backgroundFilters = nil
        setBackdropEnabled(false)
    }

    private func setBackdropEnabled(_ enabled: Bool) {
        guard let layer,
              NSStringFromClass(type(of: layer)).contains("Backdrop"),
              layer.responds(to: NSSelectorFromString("setEnabled:")) else { return }
        layer.setValue(enabled, forKey: "enabled")
    }

    private var shouldRenderBlur: Bool {
        window != nil
            && !isHidden
            && !isHiddenOrHasHiddenAncestor
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    func sync() {
        guard shouldRenderBlur else {
            disableBackdrop()
            return
        }
        wantsLayer = true
        guard let layer else { return }
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard size.width > 1, size.height > 1 else {
            disableBackdrop()
            return
        }
        setBackdropEnabled(true)
        guard size != lastSize || scale != lastScale else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let pad = min(0.5, 12 / size.width)
        sides.frame = bounds
        sides.locations = [0, pad as NSNumber, (1 - pad) as NSNumber, 1]
        guard size.height != lastSize.height || scale != lastScale else {
            lastSize = size
            return
        }
        lastSize = size
        lastScale = scale
        if NSStringFromClass(type(of: layer)).contains("Backdrop") {
            layer.setValue("prestel.edge.\(ObjectIdentifier(self))", forKey: "groupName")
        }
        installFilter(on: layer, height: size.height, scale: scale)
    }

    private func installFilter(on layer: CALayer, height: CGFloat, scale: CGFloat) {
        let blur: NSObject
        if let blurFilter {
            blur = blurFilter
        } else if let cls = NSClassFromString("CAFilter") as? NSObject.Type,
                  cls.responds(to: NSSelectorFromString("filterWithType:")),
                  let made = cls.perform(NSSelectorFromString("filterWithType:"), with: "variableBlur")?
                    .takeUnretainedValue() as? NSObject {
            made.setValue(Self.defaultMaxBlurRadius, forKey: "inputRadius")
            made.setValue(true, forKey: "inputNormalizeEdges")
            made.setValue(true, forKey: "inputDither")
            blurFilter = made
            blur = made
        } else {
            return
        }
        guard let mask = Self.radiusMask(height: height, scale: scale, atTop: atTop) else { return }
        blur.setValue(mask, forKey: "inputMaskImage")
        if NSStringFromClass(type(of: layer)).contains("Backdrop") {
            layer.filters = [blur]
        } else {
            layer.backgroundFilters = [blur]
        }
    }

    static func radiusMask(height: CGFloat, scale: CGFloat, atTop: Bool) -> CGImage? {
        let rows = max(2, Int(ceil(height * scale)))
        guard let context = CGContext(data: nil, width: 4, height: rows,
            bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let raw = context.data else { return nil }
        for row in 0..<rows {
            let u = 1 - (CGFloat(row) + 0.5) / CGFloat(rows)
            let alpha = blurProgress(forNormalizedDistance: u)
            let target = atTop ? row : rows - 1 - row
            memset(raw.advanced(by: target * 16), Int32((alpha * 255).rounded()), 16)
        }
        return context.makeImage()
    }
}
