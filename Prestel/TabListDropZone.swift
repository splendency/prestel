import AppKit
import SwiftUI

// MARK: - Tab-list drop zone (geometry + autoscroll; not an insertion target itself)

struct TabListDropZone: NSViewRepresentable {
    let windowID: UUID

    func makeNSView(context: Context) -> TabListDropZoneNSView {
        TabListDropZoneNSView(windowID: windowID)
    }

    func updateNSView(_ nsView: TabListDropZoneNSView, context: Context) {
        nsView.windowID = windowID
        TabDragCoordinator.shared.registerZone(nsView)
    }
}

final class TabListDropZoneNSView: NSView {
    var windowID: UUID

    init(windowID: UUID) {
        self.windowID = windowID
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            TabDragCoordinator.shared.registerZone(self)
        } else {
            TabDragCoordinator.shared.unregisterZone(self)
        }
    }

    /// Visible clip of the scrolling tab list, in screen coordinates. Excludes the pinned search field.
    var listScreenFrame: CGRect {
        guard let scrollView = enclosingScrollView, let window = scrollView.window,
              window.isVisible, !window.isMiniaturized else { return .null }
        let clip = scrollView.contentView.bounds
        let inWindow = scrollView.contentView.convert(clip, to: nil)
        return window.convertToScreen(inWindow)
    }
}
