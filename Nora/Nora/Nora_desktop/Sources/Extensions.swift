import AppKit

/// Готовая надстройка Норы: необязательный раздел, который ставится по желанию.
///
/// Пока расширение не установлено, его раздел не показывается в сайдбаре и
/// никакие данные не хранятся. Удаление выключает раздел и стирает ключи —
/// поэтому лишние модули не занимают место.
struct NoraExtension {
    let id: String
    /// Номер экрана: совпадает с `kAllSections`.
    let screen: Int
    let symbol: String
    let title: String
    let note: String
    /// Что стираем при удалении.
    let keys: [String]
}

/// Каталог расширений и их состояние.
///
/// Единственный источник правды — включённость раздела в `Monitor`: если
/// раздел включён, расширение установлено. Отдельный список не нужен, иначе
/// состояние расходилось бы с сайдбаром.
final class ExtensionStore {

    static let shared = ExtensionStore()

    private let defaults = UserDefaults.standard

    private init() {}

    /// Только то, что действительно есть в приложении: никаких обещаний
    /// «в разработке». Встроенные экраны (Обзор, Ассистент, Устройство…)
    /// сюда не входят — они есть всегда.
    let catalog: [NoraExtension] = [
        NoraExtension(id: "notes", screen: 2, symbol: "note.text", title: "Заметки",
                      note: "Быстрые записи", keys: ["nora_notes"]),
        NoraExtension(id: "shopping", screen: 3, symbol: "cart", title: "Покупки",
                      note: "Список с отметками", keys: ["nora_shopping"]),
        NoraExtension(id: "reminders", screen: 4, symbol: "bell", title: "Напоминания",
                      note: "Срок и живой отсчёт", keys: ["nora_reminders"]),
        NoraExtension(id: "timers", screen: 12, symbol: "timer", title: "Таймеры",
                      note: "Помодоро и обратный отсчёт", keys: ["nora_timers"]),
        NoraExtension(id: "alarm", screen: 13, symbol: "alarm", title: "Будильник",
                      note: "Плавный подъём громкости", keys: ["nora_alarms"]),
        NoraExtension(id: "todos", screen: 14, symbol: "checklist", title: "Дела",
                      note: "Задачи со сроком", keys: ["nora_todos"]),
        NoraExtension(id: "news", screen: 5, symbol: "newspaper", title: "Новости",
                      note: "Заголовки из открытых лент", keys: ["nora_feed_url"]),
        NoraExtension(id: "weather", screen: 6, symbol: "cloud.sun", title: "Погода",
                      note: "Текущая погода и прогноз", keys: ["nora_city"]),
        NoraExtension(id: "converter", screen: 7, symbol: "arrow.left.arrow.right", title: "Конвертер",
                      note: "Валюты по курсу, длина и вес", keys: []),
        NoraExtension(id: "memory", screen: 8, symbol: "brain.head.profile", title: "Память",
                      note: "Факты из brain.json", keys: ["nora_owner_facts"]),
        NoraExtension(id: "calendar", screen: 15, symbol: "calendar", title: "Календарь",
                      note: "События и даты", keys: ["nora_events"]),
        NoraExtension(id: "music", screen: 1, symbol: "music.note", title: "Музыка",
                      note: "Плеер, плейлисты и обложки", keys: ["nora_playlists"]),
        NoraExtension(id: "widgets", screen: 11, symbol: "square.grid.2x2", title: "Виджеты",
                      note: "Плитки-показатели на одном экране", keys: ["nora_widget_order"]),
        NoraExtension(id: "connections", screen: 17, symbol: "link", title: "Подключения",
                      note: "Быстрый доступ к сервисам", keys: ["nora_custom_connections"]),
        NoraExtension(id: "appearance", screen: 18, symbol: "paintpalette", title: "Оформление",
                      note: "Тема и свои цвета по зонам", keys: ["nora_zone_bg", "nora_zone_sidebar", "nora_zone_chat"]),
    ]

    /// Карточки каталога для отдельного окна: установка/удаление по нажатию.
    @MainActor func catalogItems() -> [CatalogItem] {
        catalog.map { ext in
            let installed = isInstalled(ext.id)
            let size = !installed ? "не установлено" : (ext.keys.isEmpty ? "ничего не хранит" : sizeText(ext))
            return CatalogItem(
                id: ext.id,
                symbol: ext.symbol,
                title: ext.title,
                subtitle: "\(ext.note) · \(size)",
                tint: installed ? Theme.good : Theme.accent,
                actionTitle: installed ? "Удалить" : "Установить",
                active: installed,
                group: "Модули",
                action: { [weak self] in
                    guard let self else { return }
                    let message = installed ? self.uninstall(ext.id) : self.install(ext.id)
                    Monitor.shared.toast(message)
                })
        }
    }

    func item(_ id: String) -> NoraExtension? {
        catalog.first { $0.id == id }
    }

    /// Установлено ли расширение: раздел включён в сайдбаре.
    func isInstalled(_ id: String) -> Bool {
        guard let ext = item(id) else { return false }
        return Monitor.shared.isSectionEnabled(ext.screen)
    }

    var installed: [NoraExtension] { catalog.filter { isInstalled($0.id) } }

    /// Сколько занимают сохранённые данные модуля.
    func sizeBytes(_ ext: NoraExtension) -> Int {
        savedKeys(for: ext).reduce(0) { total, key in
            guard let value = defaults.object(forKey: key) else { return total }
            if let data = value as? Data { return total + data.count }
            return total + String(describing: value).utf8.count
        }
    }

    private func savedKeys(for ext: NoraExtension) -> [String] {
        if ext.id == "appearance" { return ext.keys.map(InterfaceLayout.active.appearanceKey) }
        return ext.keys
    }

    func sizeText(_ ext: NoraExtension) -> String {
        ExtensionStore.bytesText(sizeBytes(ext))
    }

    var installedSizeBytes: Int {
        installed.reduce(0) { $0 + sizeBytes($1) }
    }

    var installedSizeText: String { ExtensionStore.bytesText(installedSizeBytes) }

    static func bytesText(_ bytes: Int) -> String {
        if bytes <= 0 { return "нет данных" }
        if bytes < 1024 { return "\(bytes) Б" }
        if bytes < 1024 * 1024 { return String(format: "%.1f КБ", Double(bytes) / 1024) }
        return String(format: "%.1f МБ", Double(bytes) / 1_048_576)
    }

    /// Ставит расширение: раздел появляется в сайдбаре.
    @discardableResult
    func install(_ id: String) -> String {
        guard let ext = item(id) else { return "Неизвестное расширение" }
        guard !isInstalled(id) else { return "«\(ext.title)» уже установлено" }
        Monitor.shared.setSectionEnabled(ext.screen, true)
        return "«\(ext.title)» установлено"
    }

    /// Удаляет расширение: раздел скрывается, сохранённые данные стираются.
    @discardableResult
    @MainActor func uninstall(_ id: String) -> String {
        guard let ext = item(id) else { return "Неизвестное расширение" }
        let freed = sizeText(ext)
        Monitor.shared.setSectionEnabled(ext.screen, false)
        let keys = savedKeys(for: ext)
        if keys.contains("nora_playlists") {
            MusicMatchJob.shared.cancel()
            Monitor.shared.prepareForMusicRemoval()
        }
        for key in keys { defaults.removeObject(forKey: key) }
        return "«\(ext.title)» удалено · освобождено \(freed)"
    }
}
