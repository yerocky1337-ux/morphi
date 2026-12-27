import AppKit

/// Searches only the folders selected in the Nora menu. Files are opened by the existing result action.
final class FolderContents {
    private static let key = "nora_spotlight_folders"
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    private var timeout: DispatchWorkItem?
    private var pending: DispatchWorkItem?
    var busy: Bool { query != nil || pending != nil }

    static var roots: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).prefix(8).compactMap {
            guard $0.hasPrefix("/"), $0 != "/" else { return nil }
            return URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
        }
    }

    @MainActor static func choose() {
        guard !Monitor.isDemo, !AppLock.shared.isLocked else { return }
        if !roots.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Поиск по содержимому"
            alert.informativeText = roots.map(\.path).joined(separator: "\n")
                + "\n\nВ поиске Норы откройте «Файлы» и введите не меньше трёх символов. Поиск по именам работает отдельно."
            alert.addButton(withTitle: "Заменить папки…")
            alert.addButton(withTitle: "Закрыть")
            alert.addButton(withTitle: "Отключить")
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertThirdButtonReturn: UserDefaults.standard.removeObject(forKey: key); return
            default: return
            }
        }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        picker.message = "Выберите до восьми папок. Во вкладке «Файлы» Нора будет искать текст через индекс Spotlight на этом Mac."
        guard picker.runModal() == .OK, !AppLock.shared.isLocked else { return }
        let paths = picker.urls.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        guard !paths.contains("/"), paths.count <= 8 else {
            Monitor.shared.toast("Выберите до восьми папок, кроме корня диска.")
            return
        }
        UserDefaults.standard.set(paths, forKey: key)
        Monitor.shared.toast("Откройте поиск Норы и выберите «Файлы».")
    }

    func stop() {
        pending?.cancel()
        pending = nil
        timeout?.cancel()
        timeout = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        query?.stop()
        query = nil
    }
    deinit { stop() }

    static func allowed(_ url: URL, in roots: [URL]) -> Bool {
        let path = url.standardizedFileURL.path
        guard url.isFileURL, !url.pathComponents.contains(where: { $0.hasPrefix(".") }),
              !["app","command","scpt","workflow","pkg","dmg","webloc","inetloc"].contains(url.pathExtension.lowercased())
        else { return false }
        return roots.contains { $0.path != "/" && path.hasPrefix($0.standardizedFileURL.path + "/") }
    }

    func start(_ text: String, result: @escaping ([SearchHit]) -> Void) {
        stop()
        let roots = Self.roots
        guard !roots.isEmpty, (3...150).contains(text.count) else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            let search = NSMetadataQuery()
            self.query = search
            search.searchScopes = roots
            search.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", "kMDItemTextContent", text)
            let finish = { [weak self, weak search] in
                guard let self, let search, self.query === search else { return }
                search.disableUpdates()
                let urls = (0..<min(search.resultCount,80)).compactMap { i in
                    (search.result(at: i) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL
                }
                self.stop()
                guard roots == Self.roots else { result([]); return }
                let hits = urls.filter { Self.allowed($0, in: roots) }.prefix(9).map { url in
                    SearchHit(title: url.lastPathComponent, path: "В тексте · " + url.deletingLastPathComponent().lastPathComponent,
                              symbol: "doc.text.magnifyingglass", target: .file(url), rank: 1)
                }
                result(Array(hits))
            }
            self.observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                object: search, queue: .main) { _ in finish() }
            let timeout = DispatchWorkItem(block: finish)
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now()+3, execute: timeout)
            if !search.start() { finish() }
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now()+0.22, execute: task)
    }
}
