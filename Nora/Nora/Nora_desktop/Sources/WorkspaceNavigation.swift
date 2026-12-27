import Foundation

enum InterfaceLayout: String, CaseIterable {
    case classic, modern, studio, pistachio

    var usesWorkspace: Bool { self != .classic }

    private static let key = "nora_interface_layout"
    static let active = preferred()

    static func preferred(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .pistachio
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }

    func appearanceKey(_ key: String) -> String {
        switch self {
        case .classic: return key
        case .modern, .studio, .pistachio: return "nora_\(rawValue)_" + String(key.dropFirst("nora_".count))
        }
    }

    func hidesChatHistory(in defaults: UserDefaults = .standard) -> Bool {
        let key = "nora_hide_chat_history"
        let current = appearanceKey(key)
        if let value = defaults.object(forKey: current) as? Bool { return value }
        if self == .modern, let previous = defaults.object(forKey: key) as? Bool {
            defaults.set(previous, forKey: current)
            return previous
        }
        return usesWorkspace
    }

    var avatarScreen: Int { usesWorkspace ? WorkspaceNavigation.avatar : 16 }

    var title: String {
        switch self {
        case .classic: return "Классический"
        case .modern: return "Новый"
        case .studio: return "Студия"
        case .pistachio: return "Фисташка"
        }
    }
}

struct NoraSection {
    let screen: Int
    let symbol: String
    let title: String

    var alwaysVisible: Bool { [WorkspaceNavigation.settings, WorkspaceNavigation.avatar, WorkspaceNavigation.usage].contains(screen) }
}

enum WorkspaceNavigation: Int, CaseIterable {
    case workspace, planning, media, tools, nora

    static let settings = 21
    static let avatar = 22
    static let usage = 23
    static let quickTools = 24
    static let home = 25

    var title: String {
        switch self {
        case .workspace: return "Рабочее пространство"
        case .planning: return "Планирование"
        case .media: return "Медиа и утилиты"
        case .tools: return "Инструменты"
        case .nora: return "Нора"
        }
    }

    var symbol: String {
        switch self {
        case .workspace: return "square.grid.2x2"
        case .planning: return "calendar"
        case .media: return "play.circle"
        case .tools: return "wrench"
        case .nora: return "person.crop.circle"
        }
    }

    var sections: [NoraSection] {
        let entries: [(Int, String, String)]
        switch self {
        case .workspace:
            entries = [(0, "gauge", "Обзор"), (9, "mic", "Ассистент"),
                       (2, "note.text", "Заметки"), (11, "square.grid.2x2", "Виджеты"),
                       (Self.usage, "chart.bar", "Мониторинг ИИ"),
                       (Self.quickTools, "wrench.and.screwdriver", "Инструменты")]
        case .planning:
            entries = [(15, "calendar", "Календарь"), (14, "checklist", "Дела"),
                       (4, "bell", "Напоминания"), (3, "cart", "Покупки"),
                       (12, "timer", "Таймеры"), (13, "alarm", "Будильник")]
        case .media:
            entries = [(1, "music.note", "Музыка"), (5, "newspaper", "Новости"),
                       (6, "cloud.sun", "Погода"), (7, "arrow.left.arrow.right", "Конвертер")]
        case .tools:
            entries = [(8, "brain.head.profile", "Память"), (19, "command", "Команды"),
                       (20, "play.square.stack", "Сценарии"), (Self.home, "house", "Умный дом"),
                       (10, "desktopcomputer", "Устройство"),
                       (16, "puzzlepiece.extension", "Расширения"), (17, "link", "Подключения")]
        case .nora:
            entries = [(Self.avatar, "person.crop.circle", "Аватар"), (18, "paintpalette", "Оформление"),
                       (Self.settings, "gearshape", "Настройки")]
        }
        return entries.map { NoraSection(screen: $0.0, symbol: $0.1, title: $0.2) }
    }

    // Uppercase keys use Shift. Direct shortcuts follow the screen ID even if the sidebar is reordered.
    static let directShortcutKeys: [Int: String] = [
        0: "o", 9: "a", 2: "n", 11: "v", usage: "u", quickTools: "P",
        15: "c", 14: "t", 4: "r", 3: "b", 12: "g", 13: "G",
        1: "p", 5: "N", 6: "E", 7: "C",
        8: "M", 19: "k", 20: "K", 10: "i", 16: "X", 17: "l",
        avatar: "A", 18: "T", home: "H",
    ]

    static let sections = allCases.flatMap(\.sections)
    enum SidebarGroup: Int, CaseIterable {
        case workspace, library, nora

        func title(for layout: InterfaceLayout) -> String {
            if layout == .studio, self == .library { return "Другие разделы" }
            return title
        }

        var title: String {
            switch self {
            case .workspace: return "Рабочее пространство"
            case .library: return "Библиотека"
            case .nora: return "Нора и Mac"
            }
        }

        var symbol: String {
            switch self {
            case .workspace: return "square.grid.2x2"
            case .library: return "books.vertical"
            case .nora: return "desktopcomputer"
            }
        }

        func screens(for layout: InterfaceLayout) -> [Int] {
            if layout == .pistachio {
                switch self {
                case .workspace: return [0, 9, 2, 14, 15]
                case .library: return [1, 6, 5, WorkspaceNavigation.usage]
                case .nora: return [11, 3, 4, 12, 13, 7, 8, 19, 20, WorkspaceNavigation.home, 10, 16, 17,
                                    WorkspaceNavigation.quickTools, WorkspaceNavigation.avatar, 18, WorkspaceNavigation.settings]
                }
            }
            if layout == .studio {
                switch self {
                case .workspace: return [9, 0, 11, WorkspaceNavigation.usage, 19]
                case .library: return [2, 14, 15, WorkspaceNavigation.quickTools, 1, 5, 6, 3, 4, 12, 13, 7]
                case .nora: return [WorkspaceNavigation.avatar, 8, 20, WorkspaceNavigation.home, 10, 16, 17, 18, WorkspaceNavigation.settings]
                }
            }
            switch self {
            case .workspace: return [0, 9, 11, 2, 14, 15, WorkspaceNavigation.usage, WorkspaceNavigation.quickTools]
            case .library: return [1, 5, 6, 3, 4, 12, 13, 7]
            case .nora:
                let tools = [8, 19, 20, WorkspaceNavigation.home, 10, 16, 17, 18]
                return layout == .modern ? [WorkspaceNavigation.avatar] + tools + [WorkspaceNavigation.settings] : tools
            }
        }
    }

    static func displaySections(for layout: InterfaceLayout, enabled: (Int) -> Bool) -> [NoraSection] {
        SidebarGroup.allCases.flatMap { $0.screens(for: layout) }.compactMap { id in
            guard let section = sections.first(where: { $0.screen == id }),
                  section.alwaysVisible || enabled(id) else { return nil }
            return presentedSection(section, in: layout)
        }
    }

    static func presentedSection(_ section: NoraSection, in layout: InterfaceLayout) -> NoraSection {
        if layout == .studio {
            switch section.screen {
            case 0: return NoraSection(screen: 0, symbol: "calendar", title: "День")
            case 9: return NoraSection(screen: 9, symbol: "waveform", title: "Голос")
            default: break
            }
        }
        if layout == .pistachio, section.screen == 14 {
            return NoraSection(screen: 14, symbol: "checkmark.circle", title: "Задачи")
        }
        if layout == .modern, section.screen == 9 {
            return NoraSection(screen: 9, symbol: "sparkles", title: section.title)
        }
        return section
    }

    private static let classicTitles = Set(sections.filter { !$0.alwaysVisible }.map(\.title))
    private static let modernTitles = Set(sections.map(\.title))

    static func allowsLocalizedTitle(_ candidate: String, for title: String, layout: InterfaceLayout,
                                     translations: [String: String]) -> Bool {
        let titles: Set<String>
        switch layout {
        case .classic: titles = classicTitles
        case .modern: titles = modernTitles
        case .pistachio: titles = modernTitles.union(["Задачи"])
        case .studio: titles = modernTitles.subtracting(["Обзор", "Ассистент"]).union(["День", "Голос"])
        }
        guard titles.contains(title) else { return true }
        let normalized = normalizedTitle(candidate)
        guard !normalized.isEmpty else { return false }
        return !titles.contains { other in
            guard other != title else { return false }
            return normalizedTitle(other) == normalized
                || translations[other].map(normalizedTitle) == normalized
        }
    }

    private static func normalizedTitle(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "ru_RU"))
    }

    static let allScreenIDs = Set(sections.map(\.screen))
    static func group(containing screen: Int) -> Self? {
        allCases.first { $0.sections.contains { $0.screen == screen } }
    }

    static func sidebarSections(enabled: (Int) -> Bool) -> [NoraSection] {
        sections.filter { $0.alwaysVisible || enabled($0.screen) }
    }
}

// The existing visibility preference only controls sections that could previously be hidden.
let kAllSections = WorkspaceNavigation.sections.filter { !$0.alwaysVisible }

final class SidebarNavigationState {
    private static let collapseKey = "nora_navigation_collapsed_groups"
    private let modernCollapseKey: String
    private let favoritesKey: String
    private let defaults: UserDefaults
    private(set) var collapsed: Set<WorkspaceNavigation>
    private(set) var favorites: [Int]
    private(set) var collapsedModernGroups: Set<WorkspaceNavigation.SidebarGroup>

    init(defaults: UserDefaults = .standard, layout: InterfaceLayout = .active) {
        self.defaults = defaults
        let workspace = layout == .classic ? InterfaceLayout.modern : layout
        modernCollapseKey = workspace.appearanceKey("nora_sidebar_collapsed_groups")
        favoritesKey = (layout == .studio || layout == .pistachio) ? layout.appearanceKey("nora_navigation_favorites") : "nora_navigation_favorites"
        if let stored = defaults.array(forKey: Self.collapseKey) as? [Int] {
            collapsed = Set(stored.compactMap(WorkspaceNavigation.init(rawValue:)))
        } else {
            collapsed = [.media, .tools]
        }
        if let stored = defaults.array(forKey: modernCollapseKey) as? [Int] {
            collapsedModernGroups = Set(stored.compactMap(WorkspaceNavigation.SidebarGroup.init(rawValue:))).subtracting([.workspace])
        } else {
            collapsedModernGroups = [.library, .nora]
        }
        var seen = Set<Int>()
        favorites = (defaults.array(forKey: favoritesKey) as? [Int] ?? []).filter {
            WorkspaceNavigation.allScreenIDs.contains($0) && seen.insert($0).inserted
        }
    }

    func setCollapsed(_ value: Bool, for group: WorkspaceNavigation) {
        if value { collapsed.insert(group) } else { collapsed.remove(group) }
        defaults.set(collapsed.map(\.rawValue).sorted(), forKey: Self.collapseKey)
    }

    func toggleModernGroup(_ group: WorkspaceNavigation.SidebarGroup) {
        guard group != .workspace else { return }
        if !collapsedModernGroups.insert(group).inserted { collapsedModernGroups.remove(group) }
        defaults.set(collapsedModernGroups.map(\.rawValue).sorted(), forKey: modernCollapseKey)
    }

    func modernRows(in group: WorkspaceNavigation.SidebarGroup, order: [Int], selected: Int,
                    layout: InterfaceLayout = .modern) -> [Int] {
        let groupIDs = group.screens(for: layout)
        return order.filter {
            groupIDs.contains($0) && !favorites.contains($0)
                && (!collapsedModernGroups.contains(group) || $0 == selected)
        }
    }

    func toggleFavorite(_ screen: Int) {
        guard WorkspaceNavigation.allScreenIDs.contains(screen) else { return }
        if let index = favorites.firstIndex(of: screen) { favorites.remove(at: index) }
        else { favorites.append(screen) }
        defaults.set(favorites, forKey: favoritesKey)
    }

    func rows(in group: WorkspaceNavigation, order: [Int]) -> [Int] {
        order.filter { WorkspaceNavigation.group(containing: $0) == group && !favorites.contains($0) }
    }
}
