import AppKit
import SwiftUI
import Combine

@available(macOS 15, *)
@MainActor
final class WorkspaceChromeState: ObservableObject {
    @Published private(set) var hasBackHistory = false
    @Published private(set) var sidebarVisible: Bool
    let pageIcon = SectionIconView()
    var sidebarChanged: ((Bool) -> Void)?

    init(sidebarVisible: Bool) {
        self.sidebarVisible = sidebarVisible
    }

    func setSidebarVisible(_ value: Bool) {
        guard sidebarVisible != value else { return }
        sidebarVisible = value
        sidebarChanged?(value)
    }

    func update(hasBackHistory: Bool) {
        if self.hasBackHistory != hasBackHistory { self.hasBackHistory = hasBackHistory }
    }
}

@available(macOS 15, *)
struct WorkspaceNativeChrome: View {
    @ObservedObject var state: WorkspaceChromeState
    let sidebar: NSView
    let detail: NSView
    let background: NSView
    let searchField: NSSearchField
    let goBack: () -> Void
    let toggleTheme: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var visibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { state.sidebarVisible ? .all : .detailOnly },
                set: { state.setSidebarVisible($0 != .detailOnly) })
    }

    private var sectionIndicator: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            WorkspaceNativePane(content: state.pageIcon)
                .frame(width: DesignSystem.IconSize.sidebarSlot, height: DesignSystem.IconSize.sidebarSlot)
                .padding(.horizontal, NoraUI.Space.small)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: visibility) {
            WorkspaceNativePane(content: sidebar)
                .padding(NoraUI.Space.small)
                .navigationSplitViewColumnWidth(min: SidebarView.expandedWidth,
                                                ideal: SidebarView.expandedWidth,
                                                max: SidebarView.expandedWidth + NoraUI.Space.section)
        } detail: {
            WorkspaceNativePane(content: detail)
                .frame(minWidth: NoraUI.Space.page * 13)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button(action: goBack) {
                            Label("Назад", systemImage: "chevron.backward")
                        }
                        .disabled(!state.hasBackHistory)
                        .help("Назад (⌥⌘←)")
                    }
                    if #available(macOS 26, *) {
                        sectionIndicator.sharedBackgroundVisibility(.hidden)
                    } else {
                        sectionIndicator
                    }
                    ToolbarItem(placement: .primaryAction) {
                        WorkspaceNativePane(content: searchField)
                            .frame(width: NoraUI.Space.page * 7, height: NoraUI.controlHeight)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: ToolsPanel.show) {
                            Label("Инструменты", systemImage: "slider.horizontal.3")
                        }
                        .help("Панель инструментов (⌃⌥P)")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: toggleTheme) {
                            let light = colorScheme == .light
                            Label(light ? "Включить тёмную тему" : "Включить светлую тему",
                                  systemImage: light ? "moon" : "sun.max")
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .containerBackground(.clear, for: .window)
        .background {
            WorkspaceNativePane(content: background)
                .ignoresSafeArea()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

/// Keeps AppKit responders and editors in place as SwiftUI updates the surrounding navigation.
private struct WorkspaceNativePane: NSViewRepresentable {
    let content: NSView

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        guard content.superview !== host else { return }
        content.removeFromSuperview()
        host.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.pin(to: host)
    }
}

@available(macOS 15, *)
struct WorkspaceNativeChrome_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            sample.preferredColorScheme(.light).previewDisplayName("Светлая")
            sample.preferredColorScheme(.dark).previewDisplayName("Тёмная")
        }
    }

    private static var sample: some View {
        WorkspaceNativeChrome(state: WorkspaceChromeState(sidebarVisible: true),
                             sidebar: NSTextField(labelWithString: "Нора"),
                             detail: NSTextField(labelWithString: "Обзор"),
                             background: NSView(), searchField: NSSearchField(),
                             goBack: {}, toggleTheme: {})
            .frame(width: 940, height: 620)
    }
}
