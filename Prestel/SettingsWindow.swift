import AppKit
import Observation
import SwiftUI

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case appearance
    case terminal
    case codeReview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .terminal: "Terminal"
        case .codeReview: "Code Review"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .terminal: "apple.terminal"
        case .codeReview: "arrow.triangle.branch"
        }
    }

    private var keywords: [String] {
        switch self {
        case .general: ["starting folder", "directory", "new window", "sidebar", "notification", "long commands"]
        case .appearance: ["theme", "light", "dark", "system", "tab icons", "material", "clear", "solid", "glass", "performance"]
        case .terminal: ["text size", "font", "option", "meta", "keyboard"]
        case .codeReview: ["review", "diff", "expand", "files", "git"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(query)
            || keywords.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

@MainActor
@Observable
final class SettingsNavigation {
    var current: SettingsCategory = .general
    var searchText = ""
    var sidebarVisible = true
    var sidebarWidth: CGFloat = 200
    private var backStack: [SettingsCategory] = []
    private var forwardStack: [SettingsCategory] = []

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func navigate(to category: SettingsCategory) {
        guard category != current else { return }
        backStack.append(current)
        forwardStack.removeAll()
        current = category
    }

    func navigate(_ step: Int) {
        if step < 0, let previous = backStack.popLast() {
            forwardStack.append(current)
            current = previous
        } else if step > 0, let next = forwardStack.popLast() {
            backStack.append(current)
            current = next
        }
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    static let defaultSize = NSSize(width: 860, height: 620)

    let navigation = SettingsNavigation()
    private(set) var window: NSWindow?

    func show() {
        let window = window ?? makeWindow()
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = SettingsPanelWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.navigation = navigation
        let root = WindowRootView(frame: NSRect(origin: .zero, size: Self.defaultSize))
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        let glass = ThemedGlassView(frame: root.bounds)
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        let hosting = NSHostingView(rootView: SettingsShellView(navigation: navigation))
        hosting.sizingOptions = []
        hosting.frame = glass.bounds
        hosting.autoresizingMask = [.width, .height]
        glass.contentView = hosting
        glass.refreshTint()

        InterfaceMaterial.apply(to: window)
        window.titlebarAppearsTransparent = true
        window.title = "Settings"
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.minSize = NSSize(width: 680, height: 460)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        window.center()
        self.window = window
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.endEditing(for: nil)
        sender.orderOut(nil)
        return false
    }

    private final class SettingsPanelWindow: NSWindow {
        weak var navigation: SettingsNavigation?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let navigation {
                switch event.charactersIgnoringModifiers {
                case "[" where navigation.canGoBack:
                    navigation.navigate(-1)
                    return true
                case "]" where navigation.canGoForward:
                    navigation.navigate(1)
                    return true
                default: break
                }
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}

private struct SettingsShellView: View {
    @Bindable var navigation: SettingsNavigation
    @State private var resizeStartWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sidebarMinimumWidth: CGFloat = 170
    private static let sidebarMaximumWidth: CGFloat = 260

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let sidebarWidth = min(max(navigation.sidebarWidth, Self.sidebarMinimumWidth), Self.sidebarMaximumWidth)
            let detailX = navigation.sidebarVisible ? sidebarWidth : ShellMetrics.detailInset
            let card = CGRect(
                x: detailX,
                y: ShellMetrics.detailInset,
                width: max(0, size.width - detailX - ShellMetrics.detailInset),
                height: max(0, size.height - ShellMetrics.detailInset * 2)
            )
            let animation = reduceMotion ? nil : Animation.smooth(duration: ShellMetrics.sidebarAnimationDuration)

            ZStack(alignment: .topLeading) {
                WindowBackdrop()

                DetailCard {
                    PrestelSettingsView(navigation: navigation)
                }
                .frame(width: card.width, height: card.height)
                .offset(x: card.minX, y: card.minY)

                SettingsSidebar(navigation: navigation, width: sidebarWidth)
                    .frame(width: sidebarWidth, height: size.height)
                    .geometryGroup()
                    .offset(x: navigation.sidebarVisible ? 0 : -sidebarWidth)
                    .allowsHitTesting(navigation.sidebarVisible)
                    .accessibilityHidden(!navigation.sidebarVisible)

                WindowGrain(card: card)

                if navigation.sidebarVisible {
                    SidebarResizeHandle(height: size.height) { translation in
                        if resizeStartWidth == nil { resizeStartWidth = sidebarWidth }
                        navigation.sidebarWidth = min(
                            max((resizeStartWidth ?? sidebarWidth) + translation, Self.sidebarMinimumWidth),
                            Self.sidebarMaximumWidth
                        )
                    } onEnded: {
                        resizeStartWidth = nil
                    }
                    .frame(width: 10, height: size.height)
                    .offset(x: sidebarWidth - 5)
                    .accessibilityHidden(true)
                }

                ManualTrafficLights(sidebarVisible: navigation.sidebarVisible)
            }
            .animation(animation, value: navigation.sidebarVisible)
        }
        .ignoresSafeArea()
    }
}

private struct SettingsSidebar: View {
    @Bindable var navigation: SettingsNavigation
    let width: CGFloat

    var body: some View {
        let categories = SettingsCategory.allCases.filter { $0.matches(navigation.searchText) }
        ScrollView(.vertical) {
            VStack(spacing: ShellMetrics.sidebarRowSpacing) {
                if categories.isEmpty {
                    Text("No matching settings")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
                ForEach(categories) { category in
                    SettingsSidebarRow(category: category, isSelected: navigation.current == category) {
                        navigation.navigate(to: category)
                    }
                }
            }
            .padding(.horizontal, ShellMetrics.sidebarInset)
            .padding(.bottom, ShellMetrics.sidebarInset)
            .progressiveScrollContent()
        }
        .scrollIndicators(.automatic)
        .softScrollBar(.top) {
            SidebarSearchField(text: $navigation.searchText, accessibilityLabel: "Search settings")
                .frame(height: ShellMetrics.searchHeight)
                .padding(.horizontal, ShellMetrics.sidebarInset)
                .frame(width: width)
                .padding(.top, ShellMetrics.searchTop)
                .padding(.bottom, ShellMetrics.sidebarInset)
        }
        .accessibilityLabel("Settings categories")
    }
}

private struct SettingsSidebarRow: View {
    let category: SettingsCategory
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SidebarTile(symbol: .sfSymbol(category.symbol), boxable: true)
                Text(category.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: ShellMetrics.sidebarRowHeight)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isSelected ? 0.16 : isHovered ? 0.075 : 0))
                    .animation(.easeInOut(duration: 0.14), value: isHovered)
                    .animation(.easeInOut(duration: 0.16), value: isSelected)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SettingsToolbar: View {
    let navigation: SettingsNavigation

    var body: some View {
        HStack(spacing: 12) {
            NavigationCapsule(
                sidebarVisible: navigation.sidebarVisible,
                canGoBack: navigation.canGoBack,
                canGoForward: navigation.canGoForward,
                toggleSidebar: { navigation.sidebarVisible.toggle() },
                navigate: { navigation.navigate($0) }
            )
            HStack(spacing: 8) {
                SidebarTile(symbol: .sfSymbol(navigation.current.symbol), size: 22, boxable: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(navigation.current.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("Settings")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, navigation.sidebarVisible ? 12 : 80)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings toolbar")
    }
}
