import AppKit
import SwiftUI

private struct MusicSearchStatus: View {
    enum Content {
        case empty(title: String, message: String)
        case loading(String)
        case error(title: String, message: String, retry: () -> Void)
        case message(String)
    }

    let content: Content

    var body: some View {
        Group {
            switch content {
            case let .empty(title, message):
                EmptyState(title: title, message: message, symbol: "magnifyingglass")
            case let .loading(title):
                LoadingState(title: title)
            case let .error(title, message, retry):
                ErrorState(title: title, message: message, retry: retry)
            case let .message(message):
                Text(message)
                    .font(NoraUI.body)
                    .foregroundStyle(NoraUI.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

final class MusicSearchView: NSView {
    var activePlaylistID: (() -> String?)?

    private var query = ""
    var suggest: ((String) -> Void)?
    var localSearch: Bool { scope.selectedSegment == 0 }
    private var recent = [String]()
    private var playFirst = false
    private let filter = NSSegmentedControl(labels: ["Все", "Треки", "Артисты", "Альбомы"], trackingMode: .selectOne, target: nil, action: nil)
    private final class ResultClick: NSClickGestureRecognizer {
        var play: (() -> Void)?
        @objc func activate() { play?() }
    }
    private var filesOnly = false
    private var loadedFiles = false
    func configureFiles(open: @escaping () -> Void) {
        filesOnly = true
        let controls = scope.superview as? NSStackView
        scope.isHidden = true
        filter.isHidden = true
        sourcesButton.isHidden = true
        let button = InstrumentButton("Открыть файл…")
        button.onTap = open
        controls?.insertArrangedSubview(button,at:0)
        sourceNote.stringValue = "Здесь собраны файлы, добавленные в плейлисты Норы на этом Mac."
    }
    private let scope = NSSegmentedControl(labels: ["Моя медиатека", "В интернете"], trackingMode: .selectOne, target: nil, action: nil)
    private let results = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
    private let status = NSHostingView(rootView: MusicSearchStatus(content: .empty(
        title: "Найдите трек",
        message: "Начните вводить название или имя. Return включит первый результат."
    )))
    private let transferStatus = NSHostingView(rootView: MusicSearchStatus(content: .message("")))
    private let sourceNote = makeFlowLabel("", font: DesignSystem.Text.body.font, color: Theme.textDim)
    private static let sourcesKey = "nora_music_website_sources"
    private lazy var sourcesButton = makePillButton("Сайты поиска…", symbol: "gearshape",
                                                   style: .ghost, target: self, action: #selector(editSources))
    private lazy var cancelButton = makePillButton("Отменить", style: .ghost,
                                                  target: self, action: #selector(cancel))
    private var searchTask: Task<Void, Never>?
    private var searchID = UUID()
    private var transfer: MusicDiscoveryDownload?
    private var libraryRevision: UInt64 = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        styleAsCard(radius: NoraUI.Radius.card)
        let column = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
        addSubview(column)
        let inset = NoraUI.Space.control
        column.pin(to: self, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        scope.selectedSegment = 0
        scope.target = self
        scope.action = #selector(scopeChanged)
        sizeWorkspaceControl(scope)
        scope.setAccessibilityLabel("Где искать музыку")
        let scopes = NSStackView.horizontal(spacing: NoraUI.Space.small)
        scopes.addArrangedSubview(scope)
        scopes.addArrangedSubview(sourcesButton)
        column.addArrangedSubview(scopes)
        filter.selectedSegment = 0
        filter.target = self
        filter.action = #selector(scopeChanged)
        filter.setAccessibilityLabel("Искать по полю")
        column.addArrangedSubview(filter)
        column.addArrangedSubview(sourceNote)
        sourceNote.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        cancelButton.isHidden = true
        scopes.addArrangedSubview(cancelButton)
        scopes.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true

        let content = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .leading)
        for view in [transferStatus, status, results] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            content.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        transferStatus.isHidden = true
        let (scroll, _) = makePanelScroll(content, insets: NSEdgeInsets(top: 0, left: 0,
                                                                       bottom: NoraUI.Space.small, right: NoraUI.Space.small))
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        updateSourceNote()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    deinit { searchTask?.cancel(); transfer?.cancel() }

    @objc private func editSources() {
        let alert = NSAlert()
        alert.messageText = "Сайты поиска музыки"
        alert.informativeText = "Вставьте по одному HTTPS-адресу на строку. Для ru.hitmox.net достаточно адреса сайта. Для других сайтов откройте поиск в браузере и замените поисковую фразу в адресе на {query}. Нора ищет на страницах прямые ссылки на аудио."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 130))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let editor = NSTextView(frame: scroll.bounds)
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.string = (UserDefaults.standard.stringArray(forKey: Self.sourcesKey) ?? []).joined(separator: "\n")
        scroll.documentView = editor
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = editor
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        while alert.runModal() == .alertFirstButtonReturn {
            var seen = Set<String>()
            let addresses = editor.string.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            if addresses.count <= 12, addresses.allSatisfy({ MusicDiscovery.websiteURL($0, query: "track") != nil }) {
                UserDefaults.standard.set(addresses, forKey: Self.sourcesKey)
                updateSourceNote()
                if !query.isEmpty { search() }
                return
            }
            alert.informativeText = "Проверьте адреса. Можно сохранить до 12 сайтов по одному HTTPS-адресу на строку."
        }
    }

    private func updateSourceNote() {
        let online = scope.selectedSegment == 1
        filter.isHidden = online || filesOnly
        sourcesButton.isHidden = !online
        sourceNote.stringValue = scope.selectedSegment == 0
            ? "Треки из всех ваших плейлистов. Найденный трек можно включить или добавить в другой плейлист."
            : "Введите название трека или вставьте HTTPS-ссылку на страницу с аудио."
    }

    private func showStatus(_ content: MusicSearchStatus.Content) {
        status.rootView = MusicSearchStatus(content: content)
        status.invalidateIntrinsicContentSize()
    }

    private func showTransferStatus(_ content: MusicSearchStatus.Content) {
        transferStatus.rootView = MusicSearchStatus(content: content)
        transferStatus.isHidden = false
        transferStatus.invalidateIntrinsicContentSize()
    }

    func run(_ value: String, play: Bool = false) {
        playFirst = play && localSearch && value.count >= 2
        query = value
        search()
    }

    @objc private func scopeChanged() {
        playFirst = false
        updateSourceNote()
        search()
    }
    @objc private func cancel() {
        if let searchTask {
            searchID = UUID()
            searchTask.cancel()
            self.searchTask = nil
            showStatus(.message("Поиск отменён."))
        }
        transfer?.cancel()
        cancelButton.isHidden = transfer == nil
    }
    @objc private func search() {
        searchTask?.cancel()
        searchTask = nil
        let id = UUID()
        searchID = id
        if transfer == nil { transferStatus.isHidden = true }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        results.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if filesOnly {
            loadedFiles = true
            renderLibrary(text)
            return
        }
        if text.isEmpty {
            let hint = scope.selectedSegment == 1 ? "Введите название трека, имя исполнителя или ссылку."
                : "Начните вводить название или имя. Return включит первый результат."
            showStatus(.empty(title: "Найдите трек", message: hint))
            if localSearch {
                let artists = Monitor.shared.playlists.prefix(4).flatMap { $0.tracks.prefix(3).compactMap(\.artist) }
                var seen = Set<String>()
                for value in (recent + artists).filter({ !$0.isEmpty && seen.insert($0).inserted }).prefix(6) {
                    let button = InstrumentButton((recent.contains(value) ? "Недавно · " : "Исполнитель · ") + value)
                    button.onTap = { [weak self] in self?.filter.selectedSegment = 0; self?.suggest?(value) }
                    results.addArrangedSubview(button)
                }
            }
            cancelButton.isHidden = transfer == nil
            return
        }
        guard text.count >= 2 else {
            showStatus(.message("Введите не менее двух символов."))
            cancelButton.isHidden = transfer == nil
            return
        }
        if scope.selectedSegment == 0 { renderLibrary(text); return }
        let link = (text.contains("://") || (text.contains(".") && !text.contains(where: \.isWhitespace)))
            ? MusicDiscovery.websiteURL(text) : nil
        if text.contains("://") && link == nil {
            showStatus(.message("Введите действительный HTTPS-адрес."))
            cancelButton.isHidden = transfer == nil
            return
        }
        showStatus(.loading("Ищу записи для скачивания…"))
        cancelButton.isHidden = false
        if let link {
            let row = resultRow(title: link.host ?? "Источник", subtitle: "Страница может открывать музыку в своём плеере")
            let open = InstrumentButton("Открыть сайт")
            open.onTap = { NSWorkspace.shared.open(link) }
            row.addArrangedSubview(open)
        } else {
            renderServiceSearch(text)
        }
        let sites = UserDefaults.standard.stringArray(forKey: Self.sourcesKey) ?? []
        searchTask = Task { @MainActor [weak self] in
            var unavailableSites: [String] = []
            do {
                let tracks: [MusicDiscovery.Track]
                if link != nil {
                    tracks = try await MusicDiscovery.searchWebsite(text, query: "")
                } else {
                    tracks = try await MusicDiscovery.firstAvailable(sites.map(Optional.some) + [nil]) { site in
                        guard let site else { return try await MusicDiscovery.search(text) }
                        do {
                            return try await MusicDiscovery.searchWebsite(site, query: text)
                        } catch {
                            if let host = MusicDiscovery.websiteURL(site)?.host { unavailableSites.append(host) }
                            throw error
                        }
                    }
                }
                guard let self, self.searchID == id, !Task.isCancelled else { return }
                if tracks.isEmpty {
                    let message = link == nil ? "Можно продолжить поиск на музыкальных сервисах."
                        : "Попробуйте открыть страницу в браузере."
                    let unavailable = unavailableSites.isEmpty ? ""
                        : " Не удалось проверить: " + unavailableSites.joined(separator: ", ") + "."
                    self.showStatus(.empty(title: "Прямых аудиофайлов не найдено", message: message + unavailable))
                } else {
                    self.showStatus(.message("Найдено записей: \(tracks.count). Перед скачиванием выберите плейлист."))
                }
                for track in tracks { self.addInternetResult(track) }
                self.cancelButton.isHidden = self.transfer == nil
                self.searchTask = nil
            } catch {
                guard let self, self.searchID == id, !Task.isCancelled else { return }
                let unavailable = unavailableSites.isEmpty ? ""
                    : " Не удалось проверить: " + unavailableSites.joined(separator: ", ") + "."
                self.showStatus(.error(title: "Поиск не завершён", message: error.localizedDescription + unavailable) { [weak self] in
                    self?.search()
                })
                self.cancelButton.isHidden = self.transfer == nil
                self.searchTask = nil
            }
        }
    }
    func refreshLibraryIfNeeded() {
        if filesOnly {
            if !loadedFiles || libraryRevision != Monitor.shared.playlistRevision { search() }
            return
        }
        guard !isHidden, scope.selectedSegment == 0, libraryRevision != Monitor.shared.playlistRevision,
              query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return }
        search()
    }
    private func renderLibrary(_ text: String) {
        libraryRevision = Monitor.shared.playlistRevision
        cancelButton.isHidden = transfer == nil
        let playlists = Monitor.shared.playlists
        let field = filter.selectedSegment
        guard filesOnly || PlayerScreen.isLarge(playlists) else {
            showLibraryHits(PlayerScreen.searchLibrary(text, in: playlists, limit: .max, filter: field), playlists: playlists)
            return
        }
        let id = searchID, revision = libraryRevision, local = filesOnly
        cancelButton.isHidden = false
        showStatus(.loading("Поиск по медиатеке…"))
        searchTask = Task { [weak self] in
            let hits: [(playlist: Int, track: Int)]
            if local {
                let job = Task.detached(priority:.userInitiated) { () -> [(Int,Int)] in
                    var result = [(Int,Int)](), seen = Set<String>()
                    for (i,p) in playlists.enumerated() {
                        for (j,t) in p.tracks.enumerated() {
                            if j.isMultiple(of:128) && Task.isCancelled { return [] }
                            if t.path.hasPrefix("/"), seen.insert(t.path).inserted { result.append((i,j)) }
                        }
                    }
                    return result
                }
                hits = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            } else {
                hits = await PlayerScreen.searchAsync(text, in: playlists, limit: .max, filter: field)
            }
            guard !Task.isCancelled, let self, self.searchID == id else { return }
            self.searchTask = nil
            self.cancelButton.isHidden = self.transfer == nil
            guard Monitor.shared.playlistRevision == revision else { self.search(); return }
            self.showLibraryHits(hits, playlists: playlists)
        }
    }

    private func showLibraryHits(_ hits: [(playlist: Int, track: Int)], playlists: [Monitor.Playlist]) {
        if filesOnly && hits.isEmpty {
            showStatus(.empty(title: "Файлов пока нет", message:"Добавьте песни с Mac в любой плейлист через «+»."))
        } else if hits.isEmpty {
            showStatus(.empty(title: "В медиатеке ничего не найдено", message: "Переключитесь на «В интернете»."))
        } else {
            showStatus(.message("Найдено треков: \(hits.count)"))
        }
        let auto = playFirst
        playFirst = false
        guard !hits.isEmpty else { return }
        if auto, window != nil, !isHiddenOrHasHiddenAncestor {
            let hit = hits[0]
            Monitor.shared.toast(Monitor.shared.playPlaylist(at:hit.playlist,startingAt:hit.track))
            if !query.isEmpty { recent = Array(([query] + recent.filter { $0 != query }).prefix(6)) }
        }
        results.addArrangedSubview(hitWindow)
        hitWindow.fit(results)
        let term = query
        hitWindow.update(hits.count, key: { index in
            let hit = hits[index], list = playlists[hit.playlist], track = list.tracks[hit.track]
            return [term,list.id,list.name,track.path,track.displayName,track.artist ?? "",track.album ?? ""]
        }, bind: { [weak self] view,index in
            guard let self, let cell = view as? HitCell else { return }
            let hit = hits[index], playlist = playlists[hit.playlist], track = playlist.tracks[hit.track]
            cell.row.titleLabel.stringValue = track.displayName
            cell.row.setSubtitle([track.artist, track.album, playlist.name].compactMap { $0 }.joined(separator:" · "))
            cell.track = track
            let play = cell.play
            let playlistID = playlist.id
            play.onTap = { [weak self] in
                guard !AppLock.shared.isLocked else { return }
                if let self, !term.isEmpty {
                    self.recent = Array(([term] + self.recent.filter { $0 != term }).prefix(6))
                }
                guard let index = Monitor.shared.playlists.firstIndex(where: { $0.id == playlistID }),
                      let offset = PlayerScreen.index(of: track.path, hint: hit.track, in: Monitor.shared.playlists[index]) else { return }
                Monitor.shared.toast(Monitor.shared.playPlaylist(at: index, startingAt: offset))
            }
            cell.click.play = play.onTap
            let add = cell.add
            add.onTap = { [weak self] in
                guard let self, let destination = self.choosePlaylist(),
                      let index = Monitor.shared.playlists.firstIndex(where: { $0.id == destination && !$0.isImported }) else { return }
                Monitor.shared.toast(Monitor.shared.copyTrackToPlaylist(track, at: index))
            }
        }) { _ in HitCell() }
    }

    private final class HitCell: NSView {
        let row = ListRowView(title:"")
        let play = InstrumentButton("Слушать")
        let add = InstrumentButton("В плейлист…")
        let click = ResultClick()
        var track: Monitor.PlaylistTrack?
        init() {
            super.init(frame:.zero)
            addSubview(row)
            row.pin(to:self)
            click.numberOfClicksRequired = 2
            click.target = click
            click.action = #selector(ResultClick.activate)
            row.addGestureRecognizer(click)
            for album in [false,true] {
                row.trailing.addArrangedSubview(ClosureButton(symbol:album ? "opticaldisc" : "person.crop.circle",tip:album ? "Открыть альбом" : "Открыть исполнителя") { [weak self] in
                    if let track = self?.track { MusicPage.show(track,album:album) }
                })
            }
            row.trailing.addArrangedSubview(ClosureButton(symbol:"dot.radiowaves.left.and.right",tip:"Играть радио") { [weak self] in
                if let path = self?.track?.path { Monitor.shared.toast(Monitor.shared.startWave(from:path)) }
            })
            row.trailing.addArrangedSubview(play)
            row.trailing.addArrangedSubview(add)
        }
        required init?(coder:NSCoder) { nil }
    }

    private let hitWindow = MusicViewport(pitch: 76)

    private func resultRow(title: String, subtitle: String) -> NSStackView {
        let row = NSStackView.horizontal(spacing: NoraUI.Space.medium)
        row.alignment = .centerY
        let text = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
        let name = makeLabel(title, font: Theme.text(13, .semibold))
        name.lineBreakMode = .byTruncatingTail
        let note = makeFlowLabel(subtitle, font: DesignSystem.Text.caption.font, color: Theme.textDim, lines: 2)
        text.addArrangedSubview(name)
        text.addArrangedSubview(note)
        name.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        note.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        let panel = makePanel(radius: NoraUI.Radius.control, fill: Theme.cardStrong)
        panel.addSubview(row)
        let inset = NoraUI.Space.small
        row.pin(to: panel, insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        results.addArrangedSubview(panel)
        panel.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
        return row
    }
    private func renderServiceSearch(_ text: String) {
        let row = NSStackView.horizontal(spacing: NoraUI.Space.small)
        for service in MusicService.allCases {
            let button = InstrumentButton(service.title)
            button.onTap = { if let url = service.searchURL(text) { NSWorkspace.shared.open(url) } }
            row.addArrangedSubview(button)
        }
        results.addArrangedSubview(row)
    }
    private func addInternetResult(_ track: MusicDiscovery.Track) {
        let size = track.bytes > 0 ? ByteCountFormatter.string(fromByteCount: track.bytes, countStyle: .file) : nil
        let subtitle = [track.artist, track.source.host, size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let row = resultRow(title: track.title, subtitle: subtitle)
        let source = InstrumentButton("Источник")
        source.onTap = { NSWorkspace.shared.open(track.source) }
        row.addArrangedSubview(source)
        let download = InstrumentButton("Скачать…", key: true)
        download.onTap = { [weak self, weak download] in
            guard let self, self.transfer == nil else { return }
            guard let playlistID = self.choosePlaylist() else { return }
            download?.isEnabled = false
            self.cancelButton.isHidden = false
            self.showTransferStatus(.loading("Скачиваю «\(track.title)»…"))
            let transfer = MusicDiscoveryDownload(track: track, progress: { [weak self] fraction in
                let progress = fraction < 0 ? "Скачиваю «\(track.title)»…" : "Скачиваю «\(track.title)» — \(Int(fraction * 100))%"
                self?.showTransferStatus(.loading(progress))
            }, completion: { [weak self, weak download] result in
                guard let self else { return }
                self.transfer = nil
                self.cancelButton.isHidden = self.searchTask == nil
                download?.isEnabled = true
                switch result {
                case .success(let url):
                    guard let index = Monitor.shared.playlists.firstIndex(where: { $0.id == playlistID && !$0.isImported }) else {
                        self.showTransferStatus(.message("Файл скачан, но выбранный плейлист удалён. Файл сохранён в папке загрузок Норы."))
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        return
                    }
                    let message = Monitor.shared.addTrack(url, toPlaylist: index, title: track.title, artist: track.artist)
                    let summary = message + " · «\(Monitor.shared.playlists[index].name)»"
                    self.showTransferStatus(.message(summary))
                    Monitor.shared.toast(summary)
                case .failure(let error):
                    let message = (error as NSError).code == NSURLErrorCancelled ? "Скачивание отменено." : "Не удалось скачать: " + error.localizedDescription
                    self.showTransferStatus(.message(message))
                }
            })
            self.transfer = transfer
            transfer.start()
        }
        row.addArrangedSubview(download)
    }
    private func choosePlaylist() -> String? {
        let playlists = Monitor.shared.playlists.filter { !$0.isImported }
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 28), pullsDown: false)
        for playlist in playlists {
            popup.addItem(withTitle: playlist.name)
            popup.lastItem?.representedObject = playlist.id
        }
        popup.addItem(withTitle: "Создать новый плейлист…")
        popup.lastItem?.representedObject = "new"
        if let current = activePlaylistID?(),
           let index = playlists.firstIndex(where: { $0.id == current }) { popup.selectItem(at: index) }
        let alert = NSAlert()
        alert.messageText = "В какой плейлист добавить трек?"
        alert.informativeText = "Выберите свой плейлист или создайте новый."
        alert.accessoryView = popup
        alert.addButton(withTitle: "Добавить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn, let id = popup.selectedItem?.representedObject as? String else { return nil }
        if id != "new" { return id }
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        name.placeholderString = "Название плейлиста"
        let create = NSAlert()
        create.messageText = "Новый плейлист"
        create.accessoryView = name
        create.addButton(withTitle: "Создать")
        create.addButton(withTitle: "Отмена")
        create.window.initialFirstResponder = name
        guard create.runModal() == .alertFirstButtonReturn else { return nil }
        let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { Monitor.shared.toast("Введите название плейлиста."); return nil }
        let existing = Set(Monitor.shared.playlists.map(\.id))
        Monitor.shared.addPlaylist(name: title)
        return Monitor.shared.playlists.first { !existing.contains($0.id) }?.id
    }
}
