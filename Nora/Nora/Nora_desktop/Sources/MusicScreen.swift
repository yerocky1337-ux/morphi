import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Музыка

/// Экран «Музыка» в раскладке музыкального сервиса: медиатека слева,
/// открытый плейлист справа (шапка с обложкой, кнопки, таблица треков,
/// исполнители) и плеер, закреплённый внизу экрана.
final class PlayerScreen: ScreenView {

    private enum WorkspaceMode: Int, CaseIterable { case library, search, collection, files, moods }
    private struct Location: Equatable {
        let mode: WorkspaceMode
        let playlist: String
        let query: String
    }
    private var activeMode: WorkspaceMode = .collection
    private var musicDesk: MusicWorkspace!
    private var pane: MusicLyricsPane?
    private var lyricMode: MusicLyricsPane.Mode?
    private var backStack = [Location]()
    private var forwardStack = [Location]()
    private var lastSearch = ""
    private var moviePreparation: Task<Void,Never>?
    private var explicitLookup: Task<Void,Never>?
    private var explicitID = UUID()
    private var sidebarRevision: UInt64?
    private var location: Location {
        Location(mode: activeMode, playlist: selectedID, query: lastSearch)
    }

    private static let workspaceModeKey = "nora_music_workspace_mode"
    private static let selectedPlaylistKey = "nora_music_selected"

    /// Открытый плейлист — по id, чтобы закрепление и сортировка его не сбивали.
    private var selectedID = ProcessInfo.processInfo.environment["NORA_MUSIC_SELECT"]
        ?? (Monitor.isDemo ? nil : UserDefaults.standard.string(forKey: PlayerScreen.selectedPlaylistKey))
        ?? "nora-likes" {
        didSet {
            if !Monitor.isDemo, oldValue != selectedID {
                UserDefaults.standard.set(selectedID, forKey: Self.selectedPlaylistKey)
            }
        }
    }
    private let subscriptions = NotificationSubscriptions()
    private lazy var discovery: MusicSearchView = {
        let view = MusicSearchView(frame: .zero)
        view.activePlaylistID = { [weak self] in self?.selectedID }
        view.suggest = { [weak self] in self?.searchMusic($0) }
        return view
    }()
    private lazy var fileBrowser: MusicSearchView = {
        let view = MusicSearchView(frame:.zero)
        view.activePlaylistID = { [weak self] in self?.selectedID }
        view.configureFiles { [weak self] in self?.openFile() }
        return view
    }()
    private let moodContent = NSStackView.vertical(spacing: NoraUI.Space.control, alignment: .leading)
    private lazy var moodWorkspace = makeCollectionWorkspace(moodContent)
    private var revisionWork: DispatchWorkItem?
    private var pendingRevision: UInt64?
    private var artistIndex = MusicImportPlan.ArtistIndex()
    private let artistGrid = MusicViewport(pitch:200,grid:true)
    private var artistHeading: NSTextField?
    private var likesCard: MusicCard?
    private var likesCount = 0
    private let albumGrid = MusicViewport(pitch:200,grid:true)
    private var pageTrail = [(Monitor.PlaylistTrack,Bool)]()
    private weak var detailPage:NSView?
    private func closePage() {
        pageTrail.removeAll()
        musicDesk.previous.isEnabled = !pageTrail.isEmpty || !backStack.isEmpty
        guard let detailPage else { return }
        detailPage.removeFromSuperview()
        workspace.subviews.forEach { $0.isHidden = false }
    }
    private let workspace = NSView()
    private lazy var libraryWorkspace = buildMain()
    private let collectionContent = NSStackView.vertical(spacing: NoraUI.Space.control, alignment: .leading)
    private lazy var collectionWorkspace = makeCollectionWorkspace(collectionContent)
    private var libraryLimit = MusicScreenPaging.libraryPage
    private enum LibraryOrder: Int, CaseIterable {
        case added, recent, name, size
        var title: String {
            switch self {
            case .added: return "Порядок медиатеки"
            case .recent: return "Недавно обновлённые"
            case .name: return "По названию"
            case .size: return "По числу треков"
            }
        }
    }
    private var libraryOrder = Monitor.isDemo ? LibraryOrder.added :
        LibraryOrder(rawValue:UserDefaults.standard.integer(forKey:"music_library_order")) ?? .added
    private var playlistKeys = [String:[String]]()
    private var renderedQuery: String?
    private weak var morePlaylistsButton: NSButton?
    private let playlistRows = NSStackView.vertical(spacing: 2, alignment: .leading)
    private var collectionRevision: UInt64?
    private var libraryQuery = ""
    private var trackQuery = ""
    /// Отпечаток плейлистов: перестраиваем списки только когда они реально менялись.
    private var signature: Int?
    private var playingSignature: Int?
    private var barSignature: Int?
    private var membershipRevision: UInt64?
    private var membershipPath: String?
    private struct TrackMembership: Sendable {
        var playlists = Set<String>()
        var liked = false
        var disliked = false
    }
    private var membership = TrackMembership()
    private var membershipTask: Task<Void, Never>?


    // Медиатека
    private let librarySearch = CenteredSearchField()
    private let libraryList = NSStackView.vertical(spacing: 2, alignment: .leading)
    private var libraryRows: [(id: String, name: String, row: HoverRowView, title: NSTextField)] = []

    // Открытый плейлист
    private var mainScroll: NSScrollView?
    private var mainDocument: PanelDocumentView?
    private weak var heroPanel: NSView?
    private let heroCover = NSView()
    private static let heroCoverSize: CGFloat = 88
    private let heroTitle = makeLabel("", font: Theme.text(24, .semibold), color: Instrument.ink)
    private let heroKind = makeCapsLabel("Плейлист", color: Instrument.inkFaint, size: 9)
    private var heroSync: NSButton?
    private var importsInFlight = Set<String>()
    private var heroAdd: NSButton?
    private let heroMeta = makeLabel("", font: Theme.text(13), color: Instrument.inkFaint)
    /// Описание плейлиста — под строкой «N треков».
    private let heroNote = makeNote()
    private var heroPlay: NSButton?
    private var heroShuffle: NSButton?
    private var heroPin: NSButton?
    private var heroRemove: NSButton?
    private let trackSearch = CenteredSearchField()
    private let tableHeader = NSStackView.horizontal(spacing: 12)
    private let tableDivider = makeDivider()
    private let trackList = NSStackView.vertical(spacing: 2, alignment: .leading)
    private let rowWindow = MusicTrackWindow()
    private var trackRows: Dictionary<Int, MusicTrackRow>.Values { rowWindow.rows.values }
    private var selectedTrackNumber: Int?
    /// Сколько треков плейлиста показано: строки строятся порциями — плейлист на тысячи треков
    /// иначе собирал десятки тысяч видов, ~600 МБ, и macOS закрывала Нору из-за памяти.
    private var shownTracks = MusicScreenPaging.firstPage
    /// Треки под текущий поиск — для «Показать ещё».
    private var visibleTracks: [Monitor.PlaylistTrack] = []
    private var filteredIndices: [Int]?
    private var resultCount: Int { filteredIndices?.count ?? visibleTracks.count }
    private var summaryTask: Task<Void, Never>?
    private var summaryRevision: UInt64?
    private var summaryPlaylistID: String?
    private var summaryCache: PlaylistSummary?
    private var queryTask: Task<Void, Never>?
    private var librarySearchTask: Task<Void, Never>?
    private var libraryHits: [(playlist: Int, track: Int)] = []
    private var librarySearchKey: String?
    private let emptyState = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .centerX)
    private lazy var emptyCard = NSHostingView(rootView: EmptyState(title: "", message: "", symbol: "music.note.list"))
    private let artistsBlock = NSStackView.vertical(spacing: 12, alignment: .leading)

    // Плеер внизу
    private let barCover = NSButton()
    private let fallbackArtwork = NSImage(compatSymbol: "music.note", accessibilityDescription: nil)
    private weak var nowPlayingBar: NSView?
    private let barTitle = makeLabel("Не играет", font: Theme.text(13, .semibold), color: Instrument.ink)
    private let barArtist = makeLabel("", font: Theme.text(12), color: Instrument.inkFaint)
    private var barLike: NSButton?
    private var barDislike: NSButton?
    private var barLyrics: NSButton?
    private var barShownTitle = ""
    private var barShownPlaying = false
    private var barPlay: NSButton?
    private var barShuffle: NSButton?
    private var barRepeat: NSButton?
    private var barSleep: NSButton?
    private var barEqualizer: NSButton?
    private var barRooms: NSButton?
    private var soundPopover: NSPopover?
    private weak var roomAudio: RoomAudioView?
    private var barOverflow: NSButton?
    private var barHasTrack = false
    /// Полоса перемотки: ведётся мышью, реально двигает позицию.
    private let progress = NSSlider()
    /// Громкость встроенных источников Норы.
    private let volume = NSSlider()
    private weak var musicMuteButton: NSButton?
    private weak var macMuteButton: NSButton?
    private var lastMacVolume = 0.5
    private let timeLabel = makeLabel("0:00", font: Theme.digits(10.5), color: Instrument.inkFaint, align: .right)
    private let durationLabel = makeLabel("0:00", font: Theme.digits(10.5), color: Instrument.inkFaint)

    // Эквалайзер
    private var eqPanel: NSPanel?
    private var eqSliders: [NSSlider] = []
    private var eqLabels: [NSTextField] = []

    /// Плейлист, которому сейчас подбирают цвет обложки.
    private var pickingArtID = ""

    // «Мой топ» — статистика прослушивания вместо плейлиста.
    private static let statsID = "nora-stats"
    private var isStats: Bool { selectedID == Self.statsID }
    private var statsScroll: NSScrollView?
    private var statsDocument: PanelDocumentView?
    private let statsContent = NSStackView.vertical(spacing: 0, alignment: .leading)
    private var statsSubLabel: NSTextField?
    private var period = ListeningPeriod(rawValue: UserDefaults.standard.integer(forKey: "nora_music_period")) ?? .week
    private var shownRevision = -1
    private var lastStatsBuild = Date.distantPast
    private static var statsTint: NSColor { Theme.accent }

    init() {
        super.init(title: "Музыка",
                   subtitle: "Плейлисты, коллекция и поиск треков",
                   symbol: "music.note.list", useScaffold: true)
        stack.arrangedSubviews.prefix(2).forEach { $0.removeFromSuperview() }
        wantsLayer = true
        layer?.backgroundColor = MusicStyle.background.cgColor
        configureScaffoldAction(title: "Добавить треки", symbol: "plus") { [weak self] in
            self?.addTracks()
        }
        // Эквалайзер открывают из «Настройки → Музыка».
        subscriptions.observe(.noraOpenEqualizer) { [weak self] in
            self?.openEqualizer()
        }

        workspace.translatesAutoresizingMaskIntoConstraints = false
        let savedMode = Monitor.isDemo ? nil : UserDefaults.standard.object(forKey: Self.workspaceModeKey) as? Int
        activeMode = savedMode.flatMap(WorkspaceMode.init(rawValue:)) ?? .collection
        let bar = buildNowPlayingBar()
        nowPlayingBar = bar
        let desk = MusicWorkspace(sidebar: buildLibrary(), browser: workspace, bar: bar)
        musicDesk = desk
        NotificationCenter.default.addObserver(self,selector:#selector(pageRequest(_:)),name:MusicPage.open,object:nil)
        for label in [barArtist,barTitle] {
            label.addGestureRecognizer(NSClickGestureRecognizer(target:self,action:#selector(currentPage(_:))))
        }
        desk.previous.run = { [weak self] _ in self?.travel(forward: false) }
        desk.next.run = { [weak self] _ in self?.travel(forward: true) }
        desk.home.run = { [weak self] _ in self?.selectWorkspaceMode(.collection) }
        desk.add.run = { [weak self] source in self?.showAddMenu(source) }
        desk.transfer.run = { [weak self] _ in self?.showImport() }
        desk.lyrics.run = { [weak self] _ in self?.showLyrics() }
        subscriptions.observe(MusicMatchJob.changed) { [weak self] in self?.updateImportStatus() }
        subscriptions.observe(.init("noraWillLock")) { [weak self] in self?.soundPopover?.close() }
        updateImportStatus()
        desk.onPreview = { [weak self] term in
            guard let self, self.discovery.localSearch else { return }
            self.searchMusic(term, preview: true)
        }
        desk.onSearch = { [weak self] term in self?.searchMusic(term, play: true) }
        desk.onNarrowLibrary = { [weak self] in self?.showLibraryMenu() }
        desk.onNarrowChange = { [weak self] compact in
            if !compact { self?.refreshSidebar(Monitor.shared) }
        }
        desk.onVisible = { [weak self] in self?.pane?.resumeClock() }
        desk.onHidden = { [weak self] in self?.pane?.stopClock(); self?.soundPopover?.close() }
        fillsWindowHeight = true
        fitsViewportHeight = true
        addRow(desk)
        workspaceModeChanged()
        // Служебно (только в демо): NORA_YANDEX_IMPORT=<ссылка любого сервиса> — импорт при запуске, для снимка.
        if Monitor.isDemo, let link = ProcessInfo.processInfo.environment["NORA_YANDEX_IMPORT"] {
            runImport(link)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    static func playbackLayoutCheck() -> Bool {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 823, height: 620))
        let document = FlippedContainerView()
        let viewport = ScreenViewport(document: document)
        let screen = PlayerScreen()
        host.addSubview(viewport)
        viewport.pin(to: host)
        host.layoutSubtreeIfNeeded()
        viewport.syncDocumentWidth()
        document.addSubview(screen)
        screen.pin(to: document)
        guard let bar = screen.nowPlayingBar, screen.trackRows.isEmpty,
              screen.libraryRows.count <= MusicScreenPaging.libraryPage + 2, screen.activeMode == .collection else {
            print("FAIL: music opening exceeded sidebar page or built hidden track rows")
            return false
        }

        for size in [NSSize(width: 550, height: 530), NSSize(width: 720, height: 440), NSSize(width: 823, height: 620),
                     NSSize(width: 1163, height: 830)] {
            host.setFrameSize(size)
            for mode in WorkspaceMode.allCases {
                screen.selectWorkspaceMode(mode)
                host.layoutSubtreeIfNeeded()
                viewport.syncDocumentWidth()
                host.layoutSubtreeIfNeeded()
                let frame = bar.convert(bar.bounds, to: host)
                for element in [screen.progress, screen.timeLabel, screen.durationLabel] as [NSView] {
                    let elementFrame = element.convert(element.bounds, to: bar)
                    guard bar.bounds.insetBy(dx: -0.5, dy: 8).contains(elementFrame) else {
                        print("FAIL: player progress clipped at \(size), \(mode), \(elementFrame), bar \(bar.bounds)")
                        return false
                    }
                }
                for button in AppDelegate.allViews(in: bar).compactMap({ $0 as? NSButton })
                    where !button.isHiddenOrHasHiddenAncestor && button.window == bar.window {
                    guard bar.bounds.insetBy(dx: -1, dy: -1).contains(button.convert(button.bounds, to: bar)) else {
                        print("FAIL: player button \(button.toolTip ?? "") clipped at \(size)")
                        return false
                    }
                }
                guard screen.barTitle.bounds.width + 1 >= screen.barTitle.intrinsicContentSize.width else {
                    print("FAIL: player title clipped at \(size) \(screen.barTitle.bounds.width)")
                    return false
                }
                guard abs(frame.minY - 16) < 1, host.bounds.insetBy(dx: -1, dy: -1).contains(frame),
                      abs(document.bounds.height - viewport.contentSize.height) < 1,
                      screen.workspace.subviews.count == 1 else {
                    print("FAIL: player position at \(size), \(mode) — \(frame), document \(document.bounds.height)")
                    return false
                }
            }
        }
        guard screen.checkMusicScenes(host, viewport) else { return false }
        let cover = screen.barCover
        guard cover.target === screen, cover.action == #selector(expandPlayer),
              screen.barLyrics?.action == #selector(showLyrics) else { return false }
        let expanded = NowPlayingExpanded()
        guard AppDelegate.allViews(in: expanded).compactMap({ $0 as? NSButton }).contains(where: {
            $0.target === expanded && $0.accessibilityLabel() == "Текст песни" && $0.action != nil
        }) else { return false }
        print("PASS: fixed player at four window sizes in each music tab, cover and lyric controls")
        return true
    }

    /// Runs only in the demo diagnostics, without a network request or real playback.
    private func checkMusicScenes(_ host: NSView, _ viewport: ScreenViewport) -> Bool {
        guard Monitor.isDemo else { return false }
        let sample = TimedLyrics("""
        [00:01.00]Город на ладони
        [00:05.00]Звёзды за стеклом
        [00:08.00]Ветер носит письма
        [00:12.00]Там, где берег переходит в небо
        [00:17.00]Капли на стекле
        [00:20.00]<00:20.00>Ночь <00:20.45>зажигает <00:21.45>фонари <00:22.45>на <00:23.00>пустом <00:23.65>мосту<00:24.50>
        [00:24.50]И в отражении ночного неба
        [00:28.00]Слышно лето
        [00:32.00]По воде расходятся круги
        [00:36.00]
        [00:40.00]И фонари погаснут на рассвете
        """, duration: 129)
        let shots = ProcessInfo.processInfo.environment["NORA_MUSIC_SHOTS"]
        let image = MusicStreamBanner.artwork()
        func settle() {
            host.layoutSubtreeIfNeeded()
            viewport.syncDocumentWidth()
            host.layoutSubtreeIfNeeded()
        }
        func shot(_ name: String) -> Bool {
            settle()
            guard let shots else { return true }
            let directory = URL(fileURLWithPath: shots, isDirectory: true)
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return false }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(name + ".png"))
            } catch { print(error); return false }
            return true
        }
        barHasTrack = true
        barTitle.stringValue = "Между огнями"
        barArtist.stringValue = "Нора"
        barArtist.isHidden = false
        barCover.image = image
        barCover.contentTintColor = nil
        barLike?.image = NSImage(compatSymbol: "heart.fill", accessibilityDescription: nil)
        barLike?.contentTintColor = MusicStyle.rose
        barPlay?.image = NSImage(compatSymbol: "pause.fill", accessibilityDescription: nil)
        progress.maxValue = 129
        progress.doubleValue = 22.72
        timeLabel.stringValue = "0:22"
        durationLabel.stringValue = "2:09"
        host.setFrameSize(NSSize(width: 1440, height: 900))
        selectWorkspaceMode(.collection)
        guard shot("home") else { return false }
        select("nora-likes")
        guard shot("playlist"), musicDesk.previous.isEnabled else { return false }
        travel(forward: false)
        guard activeMode == .collection, musicDesk.next.isEnabled else { return false }
        travel(forward: true)
        guard activeMode == .library else { return false }
        for (width, height) in [(1440,900), (1100,740), (823,620), (720,440), (550,530)] {
            host.setFrameSize(NSSize(width: width, height: height))
            settle()
            for mode in [MusicLyricsPane.Mode.side, .wide, .full] {
                presentLyrics(mode)
                guard let pane else { return false }
                pane.fixture(sample, time: 22.72, artwork: image)
                settle()
                guard musicDesk.bounds.insetBy(dx: -1, dy: -1).contains(pane.frame),
                      let bar = nowPlayingBar, !bar.isHiddenOrHasHiddenAncestor,
                      pane.frame.maxY <= bar.convert(bar.bounds, to: musicDesk).minY,
                      let canvas = pane.subviews.compactMap({$0 as? MusicLyricCanvas}).first,
                      canvas.index == 5, canvas.bounds.width >= 160, canvas.bounds.height >= 80 else {
                    print("FAIL: lyrics pane \(mode) at \(width) \(pane.frame)")
                    return false
                }
                for button in AppDelegate.allViews(in: musicDesk).compactMap({$0 as? NSButton})
                    where !button.isHiddenOrHasHiddenAncestor && (button.superview === pane || button.isDescendant(of: bar)) {
                    guard musicDesk.bounds.insetBy(dx: -1, dy: -1).contains(button.convert(button.bounds, to: musicDesk)) else {
                        print("FAIL: control \(button.toolTip ?? "") clipped in lyrics at \(width)")
                        return false
                    }
                }
                if mode != .side || width == 1440 {
                    guard shot("\(mode)-\(width)") else { return false }
                }
            }
            guard let movie = MusicMovie(sample,offset:0,title:"Между огнями",artist:"Нора",duration:129,audio:nil) else { return false }
            musicDesk.edit(movie,at:22.72)
            guard let editor = musicDesk.editor, shot("movie-\(width)") else { return false }
            for view in editor.subviews where !view.isHidden {
                guard editor.bounds.insetBy(dx:-1,dy:-1).contains(view.frame) else {
                    print("FAIL: movie frame \(view.frame) outside \(editor.bounds) for \(type(of:view))")
                    return false
                }
            }
            editor.discard()
            settle()
            guard musicDesk.editor == nil, pane?.isHidden == false, nowPlayingBar?.isHiddenOrHasHiddenAncestor == false else { return false }
            presentLyrics(nil)
            settle()
            guard !workspace.isHiddenOrHasHiddenAncestor, pane == nil else { return false }
        }
        print("PASS: browser history, inline lyrics, wide and full lyrics, playback bar at five widths")
        return true
    }

    // MARK: Сборка

    private func presentLyrics(_ requested: MusicLyricsPane.Mode?) {
        var mode = requested
        if mode == .side, !musicDesk.fitsLyricsSidebar {
            mode = lyricMode == .wide ? nil : .wide
        }
        if mode != nil, pane == nil {
            let view = MusicLyricsPane(frame: .zero)
            view.onMode = { [weak self] in self?.presentLyrics($0) }
            view.onMovie = { [weak self,weak view] value, offset, title, artist, audio in
                guard let self, self.moviePreparation == nil, self.musicDesk.editor == nil else { return }
                let m = Monitor.shared
                let length = m.trackDuration > 1 ? m.trackDuration : value.duration ?? 0
                let original = m.currentTrackPath, pos = m.lyricsPlaybackPosition
                self.moviePreparation = Task { [weak self,weak view] in
                    defer { if !Task.isCancelled { self?.moviePreparation = nil } }
                    let data = await Task.detached(priority:.userInitiated) {
                        MusicMovie(value,offset:offset,title:title,artist:artist,duration:length,audio:audio)
                    }.value
                    guard !Task.isCancelled, let self, let view, view.window != nil, self.pane === view,
                          m.currentTrackPath == original, m.trackTitle == title, !AppLock.shared.isLocked else { return }
                    guard let data else { m.toast("Для видео нужен трек до двух часов и текст с таймкодами."); return }
                    self.musicDesk.edit(data,at:pos)
                }
            }
            pane = view
        }
        lyricMode = mode
        musicDesk.show(mode == nil ? nil : pane, as: mode)
        barLyrics?.contentTintColor = mode == nil ? MusicStyle.secondary : .white
        barLyrics?.layer?.backgroundColor = mode == nil ? NSColor.clear.cgColor : MusicStyle.rose.cgColor
        barLyrics?.layer?.cornerCurve = .circular
        barLyrics?.setAccessibilityLabel(mode == nil ? "Текст песни" : "Закрыть текст песни")
        if mode == nil {
            moviePreparation?.cancel()
            moviePreparation = nil
            pane = nil
        }
    }

    @objc private func cancelMusicLookup() { MusicMatchJob.shared.cancel() }

    @objc private func chooseMusicPalette(_ item: NSMenuItem) {
        UserDefaults.standard.set(item.tag, forKey:"nora_music_palette")
        layer?.backgroundColor = MusicStyle.background.cgColor
        musicDesk.applyPalette()
    }

    @objc private func toggleMusicLite() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey:"nora_music_lite"), forKey:"nora_music_lite")
        needsDisplay = true
        subviews.forEach { $0.needsDisplay = true }
    }

    private func showAddMenu(_ source: NSButton) {
        let menu = NSMenu()
        if MusicMatchJob.shared.label != nil {
            menu.addItem(menuItem("Остановить поиск версий Explicit", "stop.circle", #selector(cancelMusicLookup), nil))
            menu.addItem(.separator())
        }
        menu.addItem(menuItem("Новый плейлист…", "plus", #selector(createPlaylist), nil))
        let colors = NSMenu()
        for (i, title) in MusicStyle.palettes.enumerated() {
            let item = menuItem(title, "paintpalette", #selector(chooseMusicPalette(_:)), nil)
            item.tag = i
            item.state = i == MusicStyle.paletteIndex ? .on : .off
            colors.addItem(item)
        }
        menu.addItem(withTitle:"Цвет фона",action:nil,keyEquivalent:"").submenu = colors
        let lite = menuItem("Всегда меньше движения", "speedometer", #selector(toggleMusicLite), nil)
        lite.state = UserDefaults.standard.bool(forKey:"nora_music_lite") ? .on : .off
        menu.addItem(lite)
        menu.addItem(menuItem("Импорт ссылки или списка…", "link", #selector(showImport), nil))
        menu.addItem(menuItem("Открыть файл…", "folder", #selector(openFile), nil))
        if !isStats, let current = selectedPlaylist {
            menu.addItem(menuItem("Добавить файлы в «\(current.name)»…", "music.note", #selector(addTracks), nil))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: source.bounds.minY), in: source)
    }

    private func showLibraryMenu() {
        let menu = NSMenu()
        menu.addItem(menuItem("Найти трек…", "magnifyingglass", #selector(openTrackDiscovery), nil))
        menu.addItem(menuItem("Мои файлы", "folder", #selector(openFiles), nil))
        let mood = menuItem("Под настроение", "waveform", #selector(chooseMood(_:)), nil)
        mood.submenu = moodMenu()
        menu.addItem(mood)
        menu.addItem(menuItem("Мой топ", "chart.bar.fill", #selector(openPlaylistMenu(_:)), Self.statsID))
        menu.addItem(.separator())
        for playlist in Monitor.shared.playlists {
            let icon = playlist.id == "nora-likes" ? "heart.fill" : "music.note.list"
            let item = menuItem(playlist.name, icon, #selector(openPlaylistMenu(_:)), playlist.id)
            item.state = activeMode == .library && playlist.id == selectedID ? .on : .off
            menu.addItem(item)
        }
        let source = musicDesk.library
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: source.bounds.minY), in: source)
    }

    private func moodMenu() -> NSMenu {
        let menu = NSMenu()
        for mood in DailyPlan.Mood.allCases {
            menu.addItem(menuItem(mood.rawValue, "music.note", #selector(chooseMood(_:)), mood.rawValue))
        }
        return menu
    }

    @objc private func chooseMood(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let mood = DailyPlan.Mood(rawValue: value) else { return }
        Monitor.shared.playMood(mood)
    }

    @objc private func openPlaylistMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { select(id) }
    }

    private func remember() {
        if backStack.last != location { backStack.append(location) }
        if backStack.count > 40 { backStack.removeFirst() }
        forwardStack.removeAll()
    }

    private func travel(forward: Bool) {
        if !forward, detailPage != nil { pageBack(); return }
        guard let entry = forward ? forwardStack.popLast() : backStack.popLast() else { return }
        if forward { backStack.append(location) } else { forwardStack.append(location) }
        if lyricMode != nil { presentLyrics(nil) }
        if entry.playlist != selectedID {
            selectedID = entry.playlist
            shownTracks = MusicScreenPaging.firstPage
            trackQuery = ""
            trackSearch.stringValue = ""
        }
        activeMode = entry.mode
        lastSearch = entry.query
        workspaceModeChanged()
        if entry.mode == .search { discovery.run(lastSearch) }
    }

    private func searchMusic(_ term: String, preview: Bool = false, play: Bool = false) {
        if MusicImport.service(for: term) != nil {
            musicDesk.search.stringValue = activeMode == .search ? lastSearch : ""
            importDialog(prefill: term)
            return
        }
        if !preview, activeMode == .search, term != lastSearch { remember() }
        lastSearch = term
        selectWorkspaceMode(.search)
        if !preview { musicDesk.search.stringValue = term }
        musicDesk.previous.isEnabled = !pageTrail.isEmpty || !backStack.isEmpty
        musicDesk.next.isEnabled = !forwardStack.isEmpty
        discovery.run(term, play: play)
    }

    private func makeCollectionWorkspace(_ collectionContent: NSStackView) -> NSView {
        let collection = makePanel(radius: 14, fill: MusicStyle.surface)
        let inset = NoraUI.Space.control
        let (collectionScroll, _) = makePanelScroll(collectionContent,
                                                    insets: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        collection.addSubview(collectionScroll)
        collectionScroll.pin(to: collection)
        return collection
    }

    @objc private func openTrackDiscovery() {
        selectWorkspaceMode(.search)
        window?.makeFirstResponder(musicDesk.search)
    }

    private func selectWorkspaceMode(_ mode: WorkspaceMode) {
        closePage()
        if lyricMode != nil { presentLyrics(nil) }
        guard activeMode != mode else { return }
        remember()
        activeMode = mode
        workspaceModeChanged()
    }

    private func workspaceModeChanged() {
        closePage()
        let mode = activeMode
        musicDesk.home.selected = mode == .collection
        musicDesk.previous.isEnabled = !pageTrail.isEmpty || !backStack.isEmpty
        musicDesk.next.isEnabled = !forwardStack.isEmpty
        musicDesk.search.stringValue = mode == .search ? lastSearch : ""
        for item in libraryRows { item.row.isSelected = mode == .library && item.id == selectedID }
        if mode != .library {
            if queryTask != nil || summaryTask != nil { signature = nil }
            queryTask?.cancel()
            queryTask = nil
            summaryTask?.cancel()
            summaryTask = nil
        }
        if !Monitor.isDemo { UserDefaults.standard.set(mode.rawValue, forKey: Self.workspaceModeKey) }
        let panel: NSView?
        switch mode {
        case .library: panel = libraryWorkspace
        case .search: panel = discovery
        case .files: panel = fileBrowser
        case .collection: panel = collectionWorkspace
        case .moods: panel = moodWorkspace
        }
        if let panel, panel.superview !== workspace {
            workspace.subviews.first?.removeFromSuperview()
            workspace.addSubview(panel)
            panel.pin(to: workspace)
        }
        refreshWorkspace(Monitor.shared)
    }

    private func refreshSidebar(_ monitor: Monitor) {
        guard musicDesk.showsLibrary, sidebarRevision != monitor.playlistRevision else { return }
        rebuildLibrary()
    }

    private func refreshWorkspace(_ monitor: Monitor) {
        refreshSidebar(monitor)
        switch activeMode {
        case .library:
            if signature != makeSignature(monitor) { rebuild() }
        case .files: fileBrowser.refreshLibraryIfNeeded()
        case .collection, .moods: rebuildCollectionIfNeeded()
        case .search: discovery.refreshLibraryIfNeeded()
        }
    }

    @objc private func openFiles() { selectWorkspaceMode(.files) }

    private func shortcut(_ mode: WorkspaceMode) -> MusicCard {
        switch mode {
        case .moods:
            return MusicCard(.shortcut,"Под настроение","6 подборок",symbol:"sparkles",
                colors:[MusicStyle.rgb(0x413CBA),MusicStyle.rgb(0xF9AA70),MusicStyle.rgb(0xDB2A55)]) { [weak self] in self?.selectWorkspaceMode(.moods) }
        case .files:
            return MusicCard(.shortcut,"Мои файлы","На этом Mac",symbol:"tray.and.arrow.down.fill",
                colors:[MusicStyle.rgb(0x61CBFF),MusicStyle.rgb(0x017ADD)]) { [weak self] in self?.openFiles() }
        default:
            let likes = Monitor.shared.playlists.first { $0.id == "nora-likes" }
            return MusicCard(.shortcut, "Нравится", trackCount(likes?.tracks.count ?? 0), symbol:"heart.fill",
                colors:[MusicStyle.rose,MusicStyle.rgb(0xD6A8ED)]) { [weak self] in self?.select("nora-likes") }
        }
    }

    private func rebuildCollectionIfNeeded() {
        let monitor = Monitor.shared
        let collectionContent = activeMode == .moods ? moodContent : self.collectionContent
        if activeMode == .moods {
            guard moodContent.arrangedSubviews.isEmpty else { return }
        } else {
            guard activeMode == .collection, collectionRevision != monitor.playlistRevision else { return }
            collectionRevision = monitor.playlistRevision
        }

        func add(_ view: NSView) {
            collectionContent.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: collectionContent.widthAnchor).isActive = true
        }
        func heading(_ title: String) -> NSTextField {
            makeLabel(title,font:.systemFont(ofSize: 20,weight:.bold), color:MusicStyle.ink)
        }
        if activeMode == .moods {
            add(heading("Под настроение"))
            let shelf = MusicShelf()
            for mood in DailyPlan.Mood.allCases {
                let info: (Int,Int,String,String)
                switch mood {
                case .energy: info = (0xFC6045,0xF31B73,"bolt.fill","Танцы и драйв")
                case .calm: info = (0x6675D9,0x46BAAF,"leaf.fill","Тихий вечер")
                case .study: info = (0x3634B0,0x894EBA,"headphones","Фокус и учёба")
                case .party: info = (0xD80547,0xFA7C80,"hifispeaker.2.fill","Клуб и диско")
                case .night: info = (0x2F4868,0x6E4597,"moon.stars.fill","Трэп и фонк")
                case .heart: info = (0xD47A92,0xAA0355,"heart.fill","О любви")
                }
                shelf.add(MusicCard(.album,mood.rawValue,info.3,symbol:info.2,
                    colors:[MusicStyle.rgb(info.0),MusicStyle.rgb(info.1)]) { Monitor.shared.playMood(mood) })
            }
            add(shelf)
            return
        }
        let count = monitor.playlists.first { $0.id == "nora-likes" }?.tracks.count ?? 0
        if albumGrid.superview == nil {
            let quick = MusicShelf(compact:true,columns:3)
            let likes = shortcut(.library)
            likesCard = likes
            quick.add(likes)
            quick.add(shortcut(.files))
            quick.add(shortcut(.moods))
            add(quick)
            let stream = MusicStreamBanner(target: self, action: #selector(startStream))
            add(stream)
            stream.heightAnchor.constraint(equalToConstant: 204).isActive = true
            let header = NSStackView.horizontal(spacing: 10)
            header.alignment = .centerY
            header.addArrangedSubview(heading("Плейлисты"))
            header.addArrangedSubview(NSView())
            let create = MusicButton("plus", "Создать плейлист", .flat, caption:"Новый")
            create.translatesAutoresizingMaskIntoConstraints = false
            create.widthAnchor.constraint(equalToConstant:99).isActive = true
            create.heightAnchor.constraint(equalToConstant:44).isActive = true
            create.run = { [weak self] _ in self?.createPlaylist() }
            header.addArrangedSubview(create)
            add(header)

            add(albumGrid)
        } else if count != likesCount {
            likesCard?.reuse(.shortcut,title:"Нравится",subtitle:trackCount(count),symbol:"heart.fill",
                             colors:[MusicStyle.rose,MusicStyle.rgb(0xD6A8ED)]) { [weak self] in self?.select("nora-likes") }
        }
        likesCount = count
        let lists = monitor.playlists
        albumGrid.update(lists.count+1,key:{ i in
            guard i < lists.count else { return ["create"] }
            let list = lists[i]
            return [list.id,list.name,list.artHex,String(list.tracks.count),list.artImage ?? ""] + list.coverLinks
        }, bind: { [weak self] view,i in
            guard let self, let card = view as? MusicCard else { return }
            guard i < lists.count else {
                card.reuse(.create,title:"Новый плейлист",subtitle:"Собрать свой",symbol:"plus",colors:[.clear,.clear]) { [weak self] in self?.createPlaylist() }
                card.artwork(local:nil,links:[])
                return
            }
            let playlist = lists[i], id = playlist.id
            let base = self.color(of:playlist)
            let likes = self.usesBrandCover(playlist)
            let tint = likes ? [MusicStyle.rose,MusicStyle.rgb(0xCE9EDC)] : [base.highlighted,base.shaded]
            card.reuse(.album,title:playlist.name,subtitle:self.trackCount(playlist.tracks.count),
                       symbol:likes ? "heart.fill" : "music.note.list",colors:tint) { [weak self] in self?.select(id) }
            card.artwork(local:playlist.artImage,links:likes ? [] : playlist.coverLinks)
        }) { _ in MusicCard(.album,"","",symbol:"",colors:[.clear,.clear]) {} }
        guard artistIndex.update(lists) else { return }
        let seeds = artistIndex.seeds
        if seeds.isEmpty {
            artistHeading?.removeFromSuperview()
            artistHeading = nil
            artistGrid.removeFromSuperview()
        } else if artistHeading == nil {
            let label = heading("Исполнители и радио")
            artistHeading = label
            add(label)
            add(artistGrid)
        }
        artistGrid.update(seeds.count,key:{ i in
            let t = seeds[i]
            return [t.path,t.artist ?? "",t.displayName,t.album ?? "",t.coverURL ?? ""]
        }, bind:{ [weak self] view,i in
            guard let self, let card = view as? MusicCard else { return }
            let track = seeds[i], artist = track.artist ?? track.displayName
            let base = self.artistColor(artist)
            card.reuse(.station,title:artist,subtitle:track.displayName,symbol:"waveform",
                       colors:[base.highlighted,base.shaded]) { MusicPage.show(track) }
            card.artwork(local:nil,links:[track.coverURL].compactMap { $0 })
        }) { _ in MusicCard(.station,"","",symbol:"",colors:[.clear,.clear]) {} }
    }

    @objc private func startStream() {
        Monitor.shared.startStream()
    }

    private func buildLibrary() -> NSView {
        let panel = makePanel(radius: 14, fill: MusicStyle.surface)

        let column = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 14, left: 10, bottom: 10, right: 10))

        let head = NSStackView.horizontal(spacing: ButtonSize.scale > 1.05 ? 4 : 8)
        head.alignment = .centerY
        head.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 0)
        head.addArrangedSubview(makeSymbol("books.vertical.fill", size: 16, color: MusicStyle.ink))
        let libraryTitle = makeLabel("Медиатека", font: Theme.text(15, .bold), color: MusicStyle.ink)
        libraryTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        head.addArrangedSubview(libraryTitle)
        head.addArrangedSubview(NSView())
        head.addArrangedSubview(makeCircleButton("plus", diameter: 28, title: "Создать плейлист",
                                                 tint: MusicStyle.ink, style: .ghost,
                                                 target: self, action: #selector(createPlaylist)))
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        configureSearch(librarySearch, placeholder: "Поиск",
                        action: #selector(librarySearchChanged(_:)))
        let findRow = NSStackView.horizontal(spacing:4)
        findRow.alignment = .centerY
        librarySearch.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        findRow.addArrangedSubview(librarySearch)
        let sort = MusicButton("arrow.up.arrow.down","Порядок плейлистов",.flat)
        sort.translatesAutoresizingMaskIntoConstraints = false
        sort.run = { [weak self] sender in self?.showOrder(sender) }
        findRow.addArrangedSubview(sort)
        column.addArrangedSubview(findRow)
        NSLayoutConstraint.activate([
            findRow.widthAnchor.constraint(equalTo:column.widthAnchor),
            sort.widthAnchor.constraint(equalToConstant:44),
            sort.heightAnchor.constraint(equalToConstant:44)
        ])

        let (scroll, _) = makeInnerScroll(libraryList, insets: NSEdgeInsetsZero, backdrop: false)
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let preferredHeight = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        preferredHeight.priority = NSLayoutConstraint.Priority(400)
        preferredHeight.isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        return panel
    }

    private func buildMain() -> NSView {
        let panel = MusicDropPanel()
        panel.styleAsCard(radius: 14, fill: MusicStyle.surface)
        panel.onDrop = { [weak self] urls in self?.addFiles(urls) }
        panel.onDropImage = { [weak self] url in self?.setCover(from: url) }
        panel.onDropLink = { [weak self] link in self?.importDialog(prefill:link) }

        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, document) = makeInnerScroll(content,
                                                 insets: NSEdgeInsets(top: 26, left: 24, bottom: 26, right: 24),
                                                 backdrop: true)
        mainScroll = scroll
        mainDocument = document
        rowWindow.bind(to: scroll.contentView) { [weak self] in self?.makeTrackRow($0) }
        trackList.addArrangedSubview(rowWindow)
        rowWindow.widthAnchor.constraint(equalTo: trackList.widthAnchor).isActive = true
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        let (stats, statsDoc) = makeInnerScroll(statsContent,
                                                insets: NSEdgeInsets(top: 26, left: 24, bottom: 26, right: 24),
                                                backdrop: true)
        statsScroll = stats
        statsDocument = statsDoc
        statsDoc.backdropColor = nil
        stats.isHidden = true
        panel.addSubview(stats)
        stats.pin(to: panel)

        // ─── Шапка: обложка, тип, название, сводка ───
        heroCover.translatesAutoresizingMaskIntoConstraints = false
        heroCover.wantsLayer = true
        heroCover.toolTip = "Сменить обложку"
        heroCover.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(coverClicked)))
        NSLayoutConstraint.activate([
            heroCover.widthAnchor.constraint(equalToConstant: Self.heroCoverSize),
            heroCover.heightAnchor.constraint(equalToConstant: Self.heroCoverSize),
        ])
        heroTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heroMeta.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let heroText = NSStackView.vertical(spacing: 6, alignment: .leading)
        heroText.addArrangedSubview(heroKind)
        heroText.addArrangedSubview(heroTitle)
        heroText.addArrangedSubview(heroMeta)
        heroText.addArrangedSubview(heroNote)
        heroNote.maximumNumberOfLines = 2
        heroNote.font = Theme.text(12.5)
        heroNote.isHidden = true
        // Описание меняется щелчком; пустое — «Добавить описание».
        heroNote.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(heroNoteClicked)))
        heroNote.toolTip = "Изменить описание"
        heroText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        heroText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heroText.setClippingResistancePriority(.defaultLow, for: .horizontal)
        heroTitle.maximumNumberOfLines = 2
        heroTitle.lineBreakMode = .byWordWrapping
        for label in [heroTitle, heroMeta, heroNote] {
            label.widthAnchor.constraint(equalTo: heroText.widthAnchor).isActive = true
        }
        let hero = NSStackView.horizontal(spacing: 22)
        hero.alignment = .centerY
        hero.addArrangedSubview(heroCover)
        hero.addArrangedSubview(heroText)
        let heroSurface = makePanel(radius: 13, fill: MusicStyle.chrome)
        heroPanel = heroSurface
        let heroContent = NSStackView.vertical(spacing: 10, alignment: .leading)
        heroSurface.addSubview(heroContent)
        heroContent.pin(to: heroSurface, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        heroContent.addArrangedSubview(hero)
        hero.widthAnchor.constraint(equalTo: heroContent.widthAnchor).isActive = true

        // ─── Кнопки плейлиста ───
        let play = makeCircleButton("play.fill", diameter: 40, title: "Слушать", tint: .white,
                                    style: .accent, target: self, action: #selector(playSelected))
        heroPlay = play
        play.layer?.backgroundColor = MusicStyle.rose.cgColor
        let shuffle = makeCircleButton("shuffle", diameter: 36, title: "Перемешивание",
                                       tint: Theme.textMuted, style: .ghost,
                                       target: self, action: #selector(toggleShuffle))
        heroShuffle = shuffle
        let add = makeCircleButton("plus.circle", diameter: 36, title: "Добавить треки",
                                   tint: Theme.textDim, style: .ghost,
                                   target: self, action: #selector(addTracks))
        let paint = makeCircleButton("photo", diameter: 36, title: "Обложка: картинка или цвет",
                                     tint: Theme.textDim, style: .ghost,
                                     target: self, action: #selector(coverClicked))
        let pin = makeCircleButton("pin", diameter: 36, title: "Закрепить",
                                   tint: Theme.textDim, style: .ghost,
                                   target: self, action: #selector(togglePinSelected))
        heroPin = pin
        let remove = makeCircleButton("trash", diameter: 36, title: "Удалить плейлист",
                                      tint: Theme.textDim, style: .ghost,
                                      target: self, action: #selector(removeSelected))
        heroRemove = remove
        configureSearch(trackSearch, placeholder: "Искать в плейлисте",
                        action: #selector(trackSearchChanged(_:)))
        trackSearch.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let actions = NSStackView.horizontal(spacing: 6)
        actions.alignment = .centerY
        let sync = makeCircleButton("arrow.triangle.2.circlepath", diameter: 36, title: "Обновить из Яндекс Музыки",
                                    tint: Theme.textDim, style: .ghost, target: self, action: #selector(syncImported))
        heroSync = sync
        heroAdd = add
        for view in [play, shuffle, sync, add, paint, pin, remove] { actions.addArrangedSubview(view) }
        actions.setCustomSpacing(16, after: play)
        actions.addArrangedSubview(NSView())
        heroContent.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: heroContent.widthAnchor).isActive = true
        content.addArrangedSubview(heroSurface)
        heroSurface.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(18, after: heroSurface)
        content.addArrangedSubview(trackSearch)
        trackSearch.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(18, after: trackSearch)

        // ─── Шапка таблицы: те же колонки, что у строк ───
        tableHeader.alignment = .centerY
        tableHeader.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        let hash = Instrument.capsLabel("#", color: Instrument.inkFaint, size: 9)
        hash.alignment = .center
        hash.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let nameHeader = Instrument.capsLabel("название", color: Instrument.inkFaint, size: 9)
        nameHeader.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let clock = makeSymbol("clock", size: 9, color: Instrument.inkFaint)
        let clockCell = NSView()
        clockCell.translatesAutoresizingMaskIntoConstraints = false
        clockCell.addSubview(clock)
        NSLayoutConstraint.activate([
            clockCell.widthAnchor.constraint(equalToConstant: 46),
            clockCell.heightAnchor.constraint(equalToConstant: 16),
            clock.trailingAnchor.constraint(equalTo: clockCell.trailingAnchor),
            clock.centerYAnchor.constraint(equalTo: clockCell.centerYAnchor),
        ])
        tableHeader.addArrangedSubview(hash)
        tableHeader.addArrangedSubview(nameHeader)
        tableHeader.addArrangedSubview(makeFixedSpacer(26))
        tableHeader.addArrangedSubview(clockCell)
        tableHeader.addArrangedSubview(makeFixedSpacer(26))
        content.addArrangedSubview(tableHeader)
        tableHeader.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: tableHeader)
        content.addArrangedSubview(tableDivider)
        tableDivider.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: tableDivider)

        content.addArrangedSubview(trackList)
        trackList.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        // ─── Пустой плейлист ───
        emptyCard.translatesAutoresizingMaskIntoConstraints = false
        emptyCard.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        emptyState.addArrangedSubview(emptyCard)
        emptyCard.widthAnchor.constraint(equalTo: emptyState.widthAnchor).isActive = true
        emptyState.addArrangedSubview(makePillButton("Поиск треков", symbol: "magnifyingglass", height: 30,
                                                    target: self, action: #selector(openTrackDiscovery)))
        content.addArrangedSubview(emptyState)
        emptyState.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        content.setCustomSpacing(30, after: trackList)
        content.setCustomSpacing(30, after: emptyState)
        content.addArrangedSubview(artistsBlock)
        artistsBlock.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return panel
    }

    private func buildNowPlayingBar() -> NSView {
        // Плеер — плоская пластина внизу, как пульт.
        let bar = makePanel(radius: 13, fill: MusicStyle.dock)
        // The large transport controls and the scrubber need their own vertical space.
        let minBarHeight: CGFloat = 88
        bar.heightAnchor.constraint(equalToConstant: max(minBarHeight, (76 * ButtonSize.base).rounded())).isActive = true
        // Крупнее только кнопки транспорта (перемешать, назад, дальше, повтор); «Играть» — прежнего размера.
        // Кнопки справа — обычные: крупные растягивали окно шире экрана.
        defer { ButtonSize.override = nil }

        // Слева: обложка, трек, сердечко.
        barCover.translatesAutoresizingMaskIntoConstraints = false
        barCover.setButtonType(.momentaryPushIn)
        barCover.isBordered = false
        barCover.imagePosition = .imageOnly
        barCover.imageScaling = .scaleProportionallyUpOrDown
        barCover.image = fallbackArtwork
        barCover.contentTintColor = Instrument.inkFaint
        barCover.styleAsCard(radius: Instrument.radius, fill: Instrument.well)
        barCover.target = self
        barCover.action = #selector(expandPlayer)
        barCover.setAccessibilityLabel("Открыть обложку трека")
        barCover.toolTip = "Открыть обложку трека"
        NSLayoutConstraint.activate([
            barCover.widthAnchor.constraint(equalToConstant: 44),
            barCover.heightAnchor.constraint(equalToConstant: 44),
        ])
        barTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        barArtist.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView.vertical(spacing: 3, alignment: .leading)
        text.addArrangedSubview(barTitle)
        text.addArrangedSubview(barArtist)
        barArtist.isHidden = true
        barArtist.textColor = MusicStyle.secondary
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // «Нравится» и «Текст песни» — того же размера, что остальные кнопки плеера.
        ButtonSize.override = ButtonSize.playerScale
        let like = makeCircleButton("heart", diameter: 30, title: "Нравится",
                                    tint: Instrument.inkFaint, style: .ghost,
                                    target: self, action: #selector(likeCurrent))
        barLike = like
        let dislike = makeCircleButton("hand.thumbsdown",diameter:30,title:"Пропускать в подборках",
                                        tint:MusicStyle.secondary,style:.ghost,target:self,action:#selector(dislikeCurrent))
        barDislike = dislike
        dislike.isHidden = true
        let lyrics = makeCircleButton("music.note.list", diameter: 30, title: "Текст песни",
                                      tint: Instrument.inkFaint, style: .ghost,
                                      target: self, action: #selector(showLyrics))
        barLyrics = lyrics
        ButtonSize.override = nil
        // Пока ничего не играет — их нет; покажет updateBar, когда появится трек.
        like.isHidden = true
        lyrics.isHidden = true
        text.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(expandPlayer)))
        let left = NSStackView.horizontal(spacing: 8)
        left.alignment = .centerY
        left.addArrangedSubview(barCover)
        left.addArrangedSubview(text)
        left.addArrangedSubview(dislike)
        left.addArrangedSubview(like)

        // Центр: транспорт и перемотка.
        ButtonSize.override = ButtonSize.playerScale
        let shuffle = makeCircleButton("shuffle", diameter: 30, title: "Перемешивание",
                                       tint: Instrument.inkFaint, style: .ghost,
                                       target: self, action: #selector(toggleShuffle))
        barShuffle = shuffle
        let prev = makeCircleButton("backward.fill", diameter: 30, title: "Назад",
                                    tint: Instrument.inkDim, style: .ghost,
                                    target: self, action: #selector(previous))
        ButtonSize.override = nil
        let play = makeCircleButton("play.fill", diameter: 44, title: "Играть",
                                    tint: .white, style: .plain,
                                    target: self, action: #selector(togglePlay))
        play.layer?.backgroundColor = MusicStyle.rose.cgColor
        play.layer?.cornerRadius = 22
        play.layer?.cornerCurve = .circular
        play.layer?.borderWidth = 0
        barPlay = play
        ButtonSize.override = ButtonSize.playerScale
        let next = makeCircleButton("forward.fill", diameter: 30, title: "Дальше",
                                    tint: Instrument.inkDim, style: .ghost,
                                    target: self, action: #selector(nextTrack))
        let repeatButton = makeCircleButton(Monitor.shared.repeatMode.symbol, diameter: 30,
                                            title: Monitor.shared.repeatMode.title,
                                            tint: Instrument.inkFaint, style: .ghost,
                                            target: self, action: #selector(cycleRepeat))
        barRepeat = repeatButton
        ButtonSize.override = nil
        let transport = NSStackView.horizontal(spacing: 6)
        transport.alignment = .centerY
        for view in [shuffle, prev, play, next, repeatButton] { transport.addArrangedSubview(view) }

        progress.minValue = 0
        progress.maxValue = 1
        progress.isContinuous = true
        progress.controlSize = .small
        progress.setAccessibilityLabel("Позиция в треке")
        progress.target = self
        progress.action = #selector(seekChanged)
        progress.trackFillColor = MusicStyle.accent
        progress.translatesAutoresizingMaskIntoConstraints = false
        for label in [timeLabel, durationLabel] {
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        }
        let progressRow = NSStackView.horizontal(spacing: 8)
        progressRow.alignment = .centerY
        progressRow.addArrangedSubview(timeLabel)
        progressRow.addArrangedSubview(progress)
        progressRow.addArrangedSubview(durationLabel)
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let center = NSStackView.vertical(spacing: 2, alignment: .centerX)
        center.addArrangedSubview(transport)
        center.addArrangedSubview(progressRow)
        progressRow.widthAnchor.constraint(equalTo: center.widthAnchor).isActive = true

        // Быстрый доступ к тексту, очереди, таймеру сна, эквалайзеру и громкости.
        // Кнопки справа — того же размера, что «назад» и «дальше».
        ButtonSize.override = ButtonSize.playerScale
        volume.minValue = 0
        volume.maxValue = 1
        volume.controlSize = .small
        volume.doubleValue = Monitor.shared.musicVolume
        volume.target = self
        volume.action = #selector(volumeChanged)
        volume.trackFillColor = MusicStyle.secondary
        volume.setAccessibilityLabel("Громкость музыки Норы")
        volume.toolTip = "Громкость музыки Норы"
        volume.translatesAutoresizingMaskIntoConstraints = false
        // Ползунок громкости сжимается на узком окне, а не раздвигает его.
        volume.widthAnchor.constraint(lessThanOrEqualToConstant: 100).isActive = true
        volume.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let preferred = volume.widthAnchor.constraint(equalToConstant: 100)
        preferred.priority = NSLayoutConstraint.Priority(200)
        preferred.isActive = true
        let right = NSStackView.horizontal(spacing: 5)
        right.alignment = .centerY
        right.addArrangedSubview(NSView())
        right.addArrangedSubview(lyrics)
        let equalizer = makeCircleButton("slider.vertical.3", diameter: 30, title: "Эквалайзер",
                                         tint: MusicStyle.ink, style: .ghost, target: self, action: #selector(openEqualizer))
        barEqualizer = equalizer
        let queue = makeCircleButton("list.bullet", diameter: 30, title: "Очередь",
                                     tint: Instrument.inkFaint, style: .ghost,
                                     target: self, action: #selector(showQueue(_:)))
        let sleep = makeCircleButton("moon.zzz", diameter: 30, title: "Таймер сна",
                                     tint: Instrument.inkFaint, style: .ghost,
                                     target: self, action: #selector(showSleepTimer(_:)))
        barSleep = sleep
        ButtonSize.override = nil

        right.addArrangedSubview(queue)
        right.addArrangedSubview(sleep)
        right.addArrangedSubview(equalizer)
        let rooms = makeCircleButton("hifispeaker.2", diameter:30, title:"Звук по комнатам",tint:MusicStyle.ink,
                                     style:.ghost,target:self,action:#selector(showRoomAudio(_:)))
        barRooms = rooms
        right.addArrangedSubview(rooms)
        let speaker = makeCircleButton("music.note", diameter: 28, title: "Выключить музыку Норы",
                                       target: self, action: #selector(toggleMusicMute))
        let mac = makeCircleButton("speaker.wave.2", diameter: 28, title: "Выключить звук Mac",
                                   target: self, action: #selector(toggleMacMute))
        musicMuteButton = speaker
        macMuteButton = mac
        right.addArrangedSubview(speaker)
        right.addArrangedSubview(volume)
        right.addArrangedSubview(mac)
        let more = makeCircleButton("ellipsis", diameter: 30, title: "Ещё действия плеера",
                                    tint: Instrument.inkDim, style: .ghost, target: self, action: #selector(playerMore(_:)))
        barOverflow = more
        right.addArrangedSubview(more)
        // Узкое окно: сначала сжимается ползунок громкости, потом громкость прячется целиком —
        // кнопки не вылезают за рамку плеера и окно не растёт.
        right.setClippingResistancePriority(.defaultHigh, for: .horizontal)
        right.detachesHiddenViews = true
        right.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 600), for: volume)
        right.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 700), for: speaker)
        right.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: 700), for: mac)

        let row = NSStackView.horizontal(spacing: 10)
        row.alignment = .centerY
        row.distribution = .fill
        row.addArrangedSubview(left)
        row.addArrangedSubview(center)
        row.addArrangedSubview(right)
        bar.addSubview(row)
        row.pin(to: bar, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        let leftWidth = left.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.31)
        let rightWidth = right.widthAnchor.constraint(equalTo: left.widthAnchor)
        leftWidth.priority = .defaultHigh
        rightWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([leftWidth, rightWidth])
        center.setContentHuggingPriority(.defaultLow, for: .horizontal)
        adaptPlayerBar(width: 500)
        return bar
    }

    override func layout() {
        adaptPlayerBar(width: bounds.width)
        super.layout()
    }

    /// The compact player keeps the scrubber and queue. Lower-priority actions move to the menu.
    private func adaptPlayerBar(width: CGFloat) {
        let compact = width < 680
        let full = width >= 980
        func hide(_ view: NSView?, _ hidden: Bool) {
            if let view, view.isHidden != hidden { view.isHidden = hidden }
        }
        hide(barShuffle, compact)
        hide(barRepeat, compact)
        hide(barSleep, !full)
        hide(barEqualizer, !full)
        hide(barRooms, !full)
        hide(barOverflow, full)
        hide(barLike, !barHasTrack || width < 760)
        hide(barDislike, !barHasTrack || width < 980)
        hide(barLyrics, !barHasTrack || width < 655)
        hide(volume, !full)
        hide(macMuteButton, !full)
        hide(musicMuteButton, !full)
    }

    @objc private func playerMore(_ sender: NSButton) {
        let menu = NSMenu()
        func action(_ title: String, _ symbol: String, _ selector: Selector) {
            menu.addItem(menuItem(title, symbol, selector, nil))
        }
        if barHasTrack {
            if barDislike?.isHidden == true { action(barDislike?.toolTip ?? "Пропускать", "hand.thumbsdown", #selector(dislikeCurrent)) }
            if barLike?.isHidden == true {
                action(barLike?.toolTip ?? "Нравится", "heart", #selector(likeCurrent))
            }
            if barLyrics?.isHidden == true { action("Текст песни", "quote.bubble", #selector(showLyrics)) }
        }
        if barShuffle?.isHidden == true {
            action("Перемешать", "shuffle", #selector(toggleShuffle))
            menu.items.last?.state = Monitor.shared.shuffleEnabled ? .on : .off
            action(Monitor.shared.repeatMode.title, Monitor.shared.repeatMode.symbol, #selector(cycleRepeat))
        }
        if barRooms?.isHidden == true { action("Звук по комнатам…", "hifispeaker.2", #selector(compactRooms)) }
        if barEqualizer?.isHidden == true { action("Эквалайзер…", "slider.vertical.3", #selector(openEqualizer)) }
        action("Таймер сна…", "moon.zzz", #selector(compactSleep))
        menu.addItem(.separator())
        action(musicMuteButton?.toolTip ?? "Звук плеера", "music.note", #selector(toggleMusicMute))
        action(macMuteButton?.toolTip ?? "Звук Mac", "speaker.wave.2", #selector(toggleMacMute))
        let slider = NSSlider(value: Monitor.shared.musicVolume, minValue: 0, maxValue: 1,
                              target: self, action: #selector(compactVolume(_:)))
        slider.setAccessibilityLabel("Громкость музыки Норы")
        slider.frame = NSRect(x: 14, y: 6, width: 184, height: 24)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 212, height: 36))
        container.addSubview(slider)
        let item = NSMenuItem()
        item.view = container
        menu.addItem(item)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func compactRooms() {
        if let more = barOverflow { showRoomAudio(more) }
    }
    @objc private func showRoomAudio(_ button: NSButton) {
        guard !AppLock.shared.isLocked, button.window != nil else { return }
        if soundPopover?.isShown == true { soundPopover?.close(); return }
        let content = RoomAudioView(compact:true)
        let (scroll,_) = makePanelScroll(content,insets:.init(top:18,left:18,bottom:12,right:18))
        let panel = NSPopover()
        let controller = NSViewController()
        let size = NSSize(width:392,height:min(456,max(240,(window?.frame.height ?? 530)-125)))
        let main = NSView(frame:NSRect(origin:.zero,size:size))
        main.addSubview(scroll)
        scroll.pin(to:main)
        controller.view = main
        panel.contentViewController = controller
        panel.contentSize = size
        panel.behavior = .transient
        panel.animates = !MusicStyle.lite
        panel.show(relativeTo:button.bounds,of:button,preferredEdge:.maxY)
        soundPopover = panel
        content.onSetup = { [weak panel] in panel?.close() }
        roomAudio = content
        content.refresh(force:true)
    }

    @objc private func compactSleep() {
        if let button = barOverflow { showSleepTimer(button) }
    }

    @objc private func compactVolume(_ slider: NSSlider) {
        Monitor.shared.setMusicVolume(slider.doubleValue)
    }

    private func makeInnerScroll(_ content: NSView, insets: NSEdgeInsets,
                                 backdrop: Bool) -> (NSScrollView, PanelDocumentView) {
        makePanelScroll(content, insets: insets, backdrop: backdrop)
    }

    private func configureSearch(_ field: NSSearchField, placeholder: String, action: Selector) {
        configurePanelSearch(field, placeholder: placeholder, target: self, action: action)
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: NoraUI.controlHeight).isActive = true
    }

    // MARK: Данные

    private var selectedIndex: Int? {
        let lists = Monitor.shared.playlists
        return lists.firstIndex { $0.id == selectedID } ?? (lists.isEmpty ? nil : 0)
    }

    private var selectedPlaylist: Monitor.Playlist? {
        selectedIndex.map { Monitor.shared.playlists[$0] }
    }

    private func makeSignature(_ monitor: Monitor) -> Int {
        var hasher = Hasher()
        hasher.combine(selectedID)
        hasher.combine(libraryQuery)
        hasher.combine(trackQuery)
        hasher.combine(monitor.playlistRevision)
        return hasher.finalize()
    }

    private func rebuild() {
        guard activeMode == .library else {
            signature = nil
            refreshWorkspace(Monitor.shared)
            return
        }
        playingSignature = nil
        if !isStats, let index = selectedIndex { selectedID = Monitor.shared.playlists[index].id }
        refreshSidebar(Monitor.shared)
        if !isStats { rebuildPlaylist() }
        signature = makeSignature(Monitor.shared)
        updatePlayingState(Monitor.shared)
        applyMode()
    }

    /// Плейлист или «Мой топ»: показываем одну из двух прокруток.
    private func applyMode() {
        mainScroll?.isHidden = isStats
        statsScroll?.isHidden = !isStats
        if isStats { rebuildStats() }
        // Служебно: NORA_MUSIC_SCROLL=<точки> — прокрутить вниз для снимка экрана.
        if let raw = ProcessInfo.processInfo.environment["NORA_MUSIC_SCROLL"], let y = Double(raw),
           let scroll = isStats ? statsScroll : mainScroll {
            DispatchQueue.main.async {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    @objc private func moreLibraryItems() {
        libraryLimit += MusicScreenPaging.libraryPage
        syncPlaylistRows()
        playingSignature = nil
        updatePlayingState(Monitor.shared)
    }

    private func showOrder(_ sender: NSButton) {
        let menu = NSMenu()
        for order in LibraryOrder.allCases {
            let item = menu.addItem(withTitle:order.title,action:#selector(orderLibrary(_:)),keyEquivalent:"")
            item.target = self
            item.tag = order.rawValue
            item.state = order == libraryOrder ? .on : .off
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.maxY),in:sender)
    }
    @objc private func orderLibrary(_ item: NSMenuItem) {
        guard let order = LibraryOrder(rawValue:item.tag) else { return }
        libraryOrder = order
        if !Monitor.isDemo { UserDefaults.standard.set(order.rawValue,forKey:"music_library_order") }
        libraryLimit = MusicScreenPaging.libraryPage
        rebuildLibrary()
        updatePlayingState(Monitor.shared)
    }

    private func ordered(_ lists: [Monitor.Playlist]) -> [Monitor.Playlist] {
        let order = libraryOrder
        guard order != .added else { return lists }
        return lists.sorted { a,b in
            if a.isPinned != b.isPinned { return a.isPinned }
            switch order {
            case .recent: return (a.syncedAt ?? .distantPast) > (b.syncedAt ?? .distantPast)
            case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .size: return a.tracks.count > b.tracks.count
            case .added: return false
            }
        }
    }
    private func syncPlaylistRows() {
        var old = [String:MusicLibraryRow]()
        for item in libraryRows { old[item.id] = item.row as? MusicLibraryRow }
        libraryRows.removeAll { $0.row is MusicLibraryRow }
        var keys = [String:[String]]()
        let all = Monitor.shared.playlists
        let query = libraryQuery
        let playlists = ordered(query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) })
        let end = min(libraryLimit, playlists.count)
        // Сохранённый плейлист показываем сразу, даже если он на следующей странице.
        let selected = playlists.firstIndex { $0.id == selectedID }
        var indices = Array(0..<end)
        if let selected, selected >= end {
            indices.insert(selected, at: 0)
        }
        for index in indices {
            let playlist = playlists[index], id = playlist.id
            guard keys[id] == nil else { continue }
            let key = [playlist.name,playlist.artHex,playlist.artImage ?? "",String(playlist.isPinned),
                       String(playlist.tracks.count),playlist.service?.title ?? ""] + playlist.coverLinks
            let row: MusicLibraryRow
            if playlistKeys[id] == key, let existing = old.removeValue(forKey:id) {
                row = existing
            } else {
                row = MusicLibraryRow(playlist,count:trackCount(playlist.tracks.count),tint:color(of:playlist),
                                          branded:usesBrandCover(playlist))
                row.isSelected = activeMode == .library && playlist.id == selectedID

                row.onTap = { [weak self] in self?.select(id) }
                row.onDoubleTap = { [weak self] in
                    self?.select(id)
                    self?.playSelectedPlaylist(from: 0)
                }
                row.menuProvider = { [weak self] in self?.playlistMenu(id) }
            }
            let position = keys.count
            keys[id] = key
            libraryRows.append((id,playlist.name,row,row.title))
            if playlistRows.arrangedSubviews.indices.contains(position),
               playlistRows.arrangedSubviews[position] === row { continue }
            old.removeValue(forKey:id)?.removeFromSuperview()
            row.removeFromSuperview()
            playlistRows.insertArrangedSubview(row,at:position)
            row.widthAnchor.constraint(equalTo:playlistRows.widthAnchor).isActive = true
        }
        old.values.forEach { $0.removeFromSuperview() }
        playlistKeys = keys
        if end == playlists.count { morePlaylistsButton?.removeFromSuperview() }
        else if morePlaylistsButton?.superview == nil {
            let more = makePillButton("Ещё плейлисты", symbol: "chevron.down", style: .plain, height: 30,
                                      target: self, action: #selector(moreLibraryItems))
            morePlaylistsButton = more
            playlistRows.addArrangedSubview(more)
        }
    }

    private func rebuildLibrary() {
        sidebarRevision = Monitor.shared.playlistRevision
        playingSignature = nil
        if renderedQuery == libraryQuery && libraryQuery.isEmpty {
            syncPlaylistRows()
            return
        }
        renderedQuery = libraryQuery
        libraryList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        libraryRows.removeAll { !($0.row is MusicLibraryRow) }
        if libraryQuery.isEmpty {
            for mode in [WorkspaceMode.files,.moods] {
                let view = shortcut(mode)
                view.translatesAutoresizingMaskIntoConstraints = false
                libraryList.addArrangedSubview(view)
                view.widthAnchor.constraint(equalTo:libraryList.widthAnchor).isActive = true
                view.heightAnchor.constraint(equalToConstant:58).isActive = true
            }
        }
        if libraryQuery.isEmpty
            || "мой топ статистика".localizedCaseInsensitiveContains(libraryQuery) {
            addStatsLibraryRow()
        }
        if !libraryQuery.isEmpty && "моя волна мой поток".localizedCaseInsensitiveContains(libraryQuery) {
            addMyWaveRow()
        }
        libraryList.addArrangedSubview(playlistRows)
        playlistRows.widthAnchor.constraint(equalTo: libraryList.widthAnchor).isActive = true
        syncPlaylistRows()
        // Поиск по всей медиатеке: треки из всех плейлистов сразу, щелчок — играть в своём плейлисте.
        var foundTracks = 0
        if libraryQuery.count >= 2 {
            let monitor = Monitor.shared
            let key = "\(monitor.playlistRevision):\(libraryQuery)"
            if key != librarySearchKey {
                librarySearchTask?.cancel()
                librarySearchTask = nil
                librarySearchKey = key
                libraryHits = []
                let query = libraryQuery, playlists = monitor.playlists, revision = monitor.playlistRevision
                if Self.isLarge(playlists) {
                    librarySearchTask = Task { [weak self] in
                        let result = await Self.searchAsync(query, in: playlists, limit: 40)
                        guard !Task.isCancelled, let self, self.librarySearchKey == key,
                              monitor.playlistRevision == revision, self.libraryQuery == query else { return }
                        self.libraryHits = result
                        self.librarySearchTask = nil
                        self.rebuildLibrary()
                        self.playingSignature = nil
                        self.updatePlayingState(monitor)
                    }
                } else { libraryHits = Self.searchLibrary(query, in: playlists) }
            }
            let found = libraryHits
            if !found.isEmpty {
                let head = Instrument.capsLabel("треки · \(found.count >= 40 ? "40+" : "\(found.count)")",
                                                color: Instrument.inkFaint, size: 9)
                libraryList.addArrangedSubview(head)
                libraryList.setCustomSpacing(6, after: head)
            }
            for hit in found {
                let playlist = Monitor.shared.playlists[hit.playlist], track = playlist.tracks[hit.track]
                let row = HoverRowView()
                let title = makeLabel(track.displayName, font: Theme.text(13, .medium), color: Instrument.inkDim)
                title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let sub = makeLabel([track.artist ?? "", playlist.name].filter { !$0.isEmpty }.joined(separator: " · "),
                                    font: Theme.text(11.5), color: Instrument.inkFaint)
                sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let text = NSStackView.vertical(spacing: 2, alignment: .leading)
                text.addArrangedSubview(title)
                text.addArrangedSubview(sub)
                text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let line = NSStackView.horizontal(spacing: 10)
                line.alignment = .centerY
                line.addArrangedSubview(trackCover(track, size: 34))
                line.addArrangedSubview(text)
                line.addArrangedSubview(NSView())
                row.addSubview(line)
                line.pin(to: row, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
                let id = playlist.id
                row.onTap = {
                    let monitor = Monitor.shared
                    guard let p = monitor.playlists.firstIndex(where: { $0.id == id }),
                          let t = Self.index(of: track.path, hint: hit.track, in: monitor.playlists[p]) else { return }
                    monitor.toast(monitor.playPlaylist(at: p, startingAt: t))
                }
                row.toolTip = "Щелчок включает трек, а за ним плейлист «\(playlist.name)»"
                let path = track.path
                row.menuProvider = { [weak self] in self?.searchTrackMenu(path) }
                libraryList.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: libraryList.widthAnchor).isActive = true
                foundTracks += 1
            }
        }
        if libraryRows.isEmpty && foundTracks == 0 && librarySearchTask == nil {
            let note = makeLabel("Ничего не нашлось", font: DesignSystem.Text.caption.font, color: Theme.textDim)
            libraryList.addArrangedSubview(note)
        }
    }

    nonisolated static func index(of path: String, hint: Int, in playlist: Monitor.Playlist) -> Int? {
        if playlist.tracks.indices.contains(hint), playlist.tracks[hint].path == path { return hint }
        return playlist.tracks.firstIndex { $0.path == path }
    }

    nonisolated static func isLarge(_ playlists: [Monitor.Playlist]) -> Bool {
        var remaining = 500
        for playlist in playlists {
            remaining -= playlist.tracks.count
            if remaining < 0 { return true }
        }
        return false
    }

    nonisolated static func searchAsync(_ query: String, in playlists: [Monitor.Playlist],
                                        limit: Int, filter: Int = 0) async -> [(playlist: Int, track: Int)] {
        let job = Task.detached(priority: .userInitiated) { searchLibrary(query, in: playlists, limit: limit, filter: filter) }
        return await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
    }

    /// Сначала совпадения с начала слова, без повторов по пути.
    nonisolated static func searchLibrary(_ query: String, in playlists: [Monitor.Playlist],
                                          limit: Int = 40, filter: Int = 0) -> [(playlist: Int, track: Int)] {
        guard limit > 0 else { return [] }
        let q = query.lowercased(), word = " " + q
        var seen = Set<String>()
        var hits = Array(repeating: [(playlist: Int, track: Int)](), count: 3)
        for (p, playlist) in playlists.enumerated() {
            for (t, track) in playlist.tracks.enumerated() {
                if t.isMultiple(of: 128), Task.isCancelled { return [] }
                let title = track.displayName.lowercased(), artist = (track.artist ?? "").lowercased()
                let matches: Bool
                switch filter {
                case 1: matches = title.contains(q)
                case 2: matches = artist.contains(q)
                case 3: matches = (track.album ?? "").lowercased().contains(q)
                default: matches = title.contains(q) || artist.contains(q)
                }
                guard matches, seen.insert(track.path).inserted else { continue }
                let rank = title.hasPrefix(q) || artist.hasPrefix(q) ? 0
                    : (title.contains(word) || artist.contains(word) ? 1 : 2)
                if hits[rank].count < limit { hits[rank].append((p, t)) }
                if hits[0].count == limit { return hits[0] }
            }
        }
        return Array(hits.joined().prefix(limit))
    }

    private func searchTrackMenu(_ path: String) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(menuItem("Играть следующим", "text.line.first.and.arrowtriangle.forward", #selector(searchPlayNext(_:)), path))
        menu.addItem(menuItem("В очередь", "text.append", #selector(searchAddToQueue(_:)), path))
        menu.addItem(menuItem("Волна по треку", "water.waves", #selector(searchWave(_:)), path))
        return menu
    }

    @objc private func searchPlayNext(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Monitor.shared.toast(Monitor.shared.playNext(path))
    }

    @objc private func searchAddToQueue(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Monitor.shared.toast(Monitor.shared.addToQueue(path))
    }

    @objc private func searchWave(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Monitor.shared.toast(Monitor.shared.startWave(from: path))
    }

    private func rebuildPlaylist() {
        queryTask?.cancel()
        queryTask = nil
        playingSignature = nil
        filteredIndices = nil
        rowWindow.reload()
        selectedTrackNumber = nil
        trackList.arrangedSubviews.last.flatMap { $0 as? NSButton }?.removeFromSuperview()
        artistsBlock.arrangedSubviews.forEach { $0.removeFromSuperview() }
        heroCover.subviews.forEach { $0.removeFromSuperview() }

        guard let index = selectedIndex else {
            heroPanel?.isHidden = true
            trackSearch.isHidden = true
            trackList.isHidden = true
            tableHeader.isHidden = true
            tableDivider.isHidden = true
            artistsBlock.isHidden = true
            visibleTracks = []
            emptyState.isHidden = false
            emptyCard.rootView = EmptyState(title: "В медиатеке пока нет плейлистов",
                                            message: "Создайте плейлист для своих треков.",
                                            symbol: "square.stack", actionTitle: "Создать плейлист") { [weak self] in
                self?.createPlaylist()
            }
            emptyCard.invalidateIntrinsicContentSize()
            return
        }
        heroPanel?.isHidden = false
        trackSearch.isHidden = false
        let playlist = Monitor.shared.playlists[index]
        let isLikes = playlist.name == Monitor.likesPlaylistName

        let tile = coverTile(for: playlist, size: Self.heroCoverSize, radius: Instrument.radius)
        heroCover.addSubview(tile)
        tile.pin(to: heroCover)
        heroTitle.stringValue = playlist.name
        heroTitle.font = Theme.text(playlist.name.count > 18 ? 20 : 24, .semibold)
        heroTitle.textColor = Instrument.ink
        heroMeta.stringValue = meta(for: playlist, duration: 0)
        let note = (playlist.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        heroNote.stringValue = note.isEmpty ? "＋ Добавить описание" : note
        heroNote.textColor = note.isEmpty ? Instrument.inkFaint : Instrument.inkDim
        heroNote.isHidden = false
        let tint = usesBrandCover(playlist) ? MusicStyle.rose : color(of:playlist)
        mainDocument?.backdropColor = tint
        heroPanel?.layer?.backgroundColor = (MusicStyle.chrome.blended(withFraction:0.19,of:tint) ?? MusicStyle.chrome).cgColor
        heroPin?.image = NSImage(compatSymbol: playlist.isPinned ? "pin.fill" : "pin",
                                 accessibilityDescription: nil)
        heroPin?.contentTintColor = playlist.isPinned ? MusicStyle.accent : MusicStyle.secondary
        heroPin?.toolTip = playlist.isPinned ? "Открепить" : "Закрепить"
        heroRemove?.isHidden = false
        heroKind.stringValue = playlist.service.map { "Плейлист · " + $0.fromTitle } ?? "Плейлист"
        heroSync?.isHidden = !playlist.isImported
        let checking = playlist.source.map { importsInFlight.contains(MusicImport.canonical($0)) } ?? false
        heroSync?.isEnabled = !checking
        heroSync?.toolTip = checking ? "Проверяю обновления…" : "Обновить из сервиса"
        heroAdd?.isHidden = playlist.isImported

        // Без запроса список — снимок массива без копирования треков и индексов.
        visibleTracks = playlist.tracks
        let query = trackQuery, revision = Monitor.shared.playlistRevision
        if !query.isEmpty, visibleTracks.count > 500 {
            filteredIndices = []
            trackList.isHidden = true
            tableHeader.isHidden = true
            tableDivider.isHidden = true
            artistsBlock.isHidden = true
            emptyState.isHidden = true
            queryTask = Task { [weak self] in
                let indices = await Self.matchingTracks(playlist.tracks, query)
                guard !Task.isCancelled, let self, self.selectedID == playlist.id,
                      self.trackQuery == query, Monitor.shared.playlistRevision == revision else { return }
                self.queryTask = nil
                self.filteredIndices = indices
                self.drawTracks(playlist, isLikes: isLikes)
                self.updatePlayingState(Monitor.shared)
            }
        } else {
            if !query.isEmpty { filteredIndices = Self.matching(visibleTracks, query) }
            drawTracks(playlist, isLikes: isLikes)
        }
        artistsBlock.isHidden = true
        // Общую длительность и исполнителей считаем один раз на версию плейлиста.
        if summaryPlaylistID != playlist.id || summaryRevision != revision {
            summaryTask?.cancel()
            summaryTask = nil
            summaryCache = nil
            summaryPlaylistID = playlist.id
            summaryRevision = revision
        }
        if let summaryCache {
            drawSummary(summaryCache, playlist: playlist)
        } else if playlist.tracks.count <= 500 {
            let info = Self.summary(playlist.tracks)
            summaryCache = info
            drawSummary(info, playlist: playlist)
        } else if summaryTask == nil {
            summaryTask = Task { [weak self] in
                let info = await Self.summarize(playlist.tracks)
                guard !Task.isCancelled, let self else { return }
                self.summaryTask = nil
                guard self.selectedID == playlist.id, Monitor.shared.playlistRevision == revision else { return }
                self.summaryCache = info
                self.drawSummary(info, playlist: playlist)
            }
        }
    }

    private func drawTracks(_ playlist: Monitor.Playlist, isLikes: Bool) {
        appendTrackRows(upTo: shownTracks)
        let hasRows = resultCount > 0
        trackList.isHidden = !hasRows
        tableHeader.isHidden = !hasRows
        tableDivider.isHidden = !hasRows
        emptyState.isHidden = hasRows
        if playlist.tracks.isEmpty {
            let message = isLikes
                ? "Отмечайте треки сердечком, и они соберутся здесь."
                : "Перетащите сюда звуковые файлы или нажмите «Добавить треки»."
            emptyCard.rootView = EmptyState(title: "Здесь пока пусто", message: message, symbol: "music.note.list",
                                            actionTitle: "Добавить треки") { [weak self] in
                self?.addTracks()
            }
        } else if !hasRows {
            emptyCard.rootView = EmptyState(title: "Ничего не нашлось",
                                           message: "По запросу «\(trackQuery)» в плейлисте треков нет.",
                                           symbol: "magnifyingglass")
        }
        if !hasRows { emptyCard.invalidateIntrinsicContentSize() }

    }

    nonisolated private static func matching(_ tracks: [Monitor.PlaylistTrack], _ query: String) -> [Int] {
        var indices: [Int] = []
        for (i, track) in tracks.enumerated() {
            if i.isMultiple(of: 128), Task.isCancelled { return [] }
            if track.displayName.localizedCaseInsensitiveContains(query)
                || (track.artist ?? "").localizedCaseInsensitiveContains(query) { indices.append(i) }
        }
        return indices
    }

    nonisolated private static func matchingTracks(_ tracks: [Monitor.PlaylistTrack], _ query: String) async -> [Int] {
        let job = Task.detached(priority: .userInitiated) { matching(tracks, query) }
        return await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
    }

    private struct PlaylistSummary: Sendable {
        var duration = 0.0
        var order: [String] = []
        var counts: [String: Int] = [:]
    }

    nonisolated private static func summary(_ tracks: [Monitor.PlaylistTrack]) -> PlaylistSummary {
        var result = PlaylistSummary()
        for (index, track) in tracks.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { break }
            result.duration += track.duration ?? 0
            guard !track.disliked, let artist = track.artist?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !artist.isEmpty else { continue }
            if result.counts[artist] == nil {
                guard result.order.count < 8 else { continue }
                result.order.append(artist)
            }
            result.counts[artist, default: 0] += 1
        }
        return result
    }

    nonisolated private static func summarize(_ tracks: [Monitor.PlaylistTrack]) async -> PlaylistSummary {
        let job = Task.detached(priority: .utility) { summary(tracks) }
        return await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
    }

    private func drawSummary(_ info: PlaylistSummary, playlist: Monitor.Playlist) {
        heroMeta.stringValue = meta(for: playlist, duration: info.duration)
        let isLikes = playlist.name == Monitor.likesPlaylistName
        let order = info.order, counts = info.counts
        artistsBlock.isHidden = !trackQuery.isEmpty || order.isEmpty
        guard !artistsBlock.isHidden else { return }
        artistsBlock.addArrangedSubview(Instrument.sectionHeader(isLikes ? "любимые исполнители"
                                                                          : "исполнители в плейлисте"))
        // Сколько карточек влезет — столько и видно: ряд из восьми по 124 точки требовал ~1700 точек,
        // и окно растягивалось шире экрана.
        let cards = FittingRow(itemWidth: 124, spacing: 14)
        for artist in order.prefix(8) {
            cards.add(artistCard(artist, count: counts[artist] ?? 0))
        }
        artistsBlock.addArrangedSubview(cards)
        cards.widthAnchor.constraint(equalTo: artistsBlock.widthAnchor).isActive = true
    }

    private func makeTrackRow(_ number: Int) -> MusicTrackRow? {
        guard number >= 0, number < resultCount else { return nil }
        let trackIndex = filteredIndices?[number] ?? number
        let track = visibleTracks[trackIndex]
        let row = MusicTrackRow(number: number + 1, track: track,
                                cover: trackCover(track, size: 40),
                                tag: trackIndex, target: self,
                                play: #selector(playTrackButton(_:)),
                                like: #selector(likeTrackButton(_:)),
                                more: #selector(trackMoreButton(_:)))
        row.onTap = { [weak self, weak row] in
            guard let self, let row else { return }
            if let old = self.selectedTrackNumber { self.rowWindow.rows[old]?.isSelected = false }
            self.selectedTrackNumber = number
            row.isSelected = true
        }
        row.isSelected = number == selectedTrackNumber
        let monitor = Monitor.shared
        row.setCurrent(track.path == monitor.currentTrackPath, playing: monitor.isPlaying)
        row.onDoubleTap = { [weak self] in self?.playSelectedPlaylist(from: trackIndex) }
        row.onPlay = { [weak self] in self?.playSelectedPlaylist(from: trackIndex) }
        row.menuProvider = { [weak self] in self?.trackMenu(trackIndex) }
        return row
    }

    private func appendTrackRows(upTo limit: Int) {
        trackList.arrangedSubviews.last.flatMap { $0 as? NSButton }?.removeFromSuperview()
        let count = min(limit, resultCount)
        rowWindow.show(count)
        let rest = resultCount - count
        guard rest > 0 else { return }
        let more = makePillButton("Показать ещё \(min(rest, MusicScreenPaging.page)) · всего \(trackCount(resultCount))",
                                  symbol: "chevron.down", style: .plain, height: 30,
                                  target: self, action: #selector(showMoreTracks))
        trackList.addArrangedSubview(more)
    }

    @objc private func showMoreTracks() {
        shownTracks = min(resultCount, shownTracks + MusicScreenPaging.page)
        appendTrackRows(upTo: shownTracks)
        playingSignature = nil
        updatePlayingState(Monitor.shared)
    }

    /// Карточка исполнителя: круглый «портрет» с буквой. Нажатие — найти его треки.
    private func artistCard(_ name: String, count: Int) -> NSView {
        let card = HoverRowView()
        let size: CGFloat = 84
        let avatar = GradientTile(radius: Instrument.radius, colors: [Instrument.well])
        avatar.layer?.borderWidth = 1
        avatar.layer?.borderColor = Instrument.ruleSoft.cgColor
        let letter = makeLabel(String(name.prefix(1)).uppercased(), font: Theme.digits(28, .medium),
                               color: Instrument.inkDim, align: .center)
        avatar.addSubview(letter)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: size),
            avatar.heightAnchor.constraint(equalToConstant: size),
            letter.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            letter.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
        ])
        let title = makeLabel(name, font: Theme.text(12, .medium), color: Instrument.ink, align: .center)
        let sub = makeLabel("треков · " + trackCount(count), font: Theme.digits(9),
                            color: Instrument.inkFaint, align: .center)
        for label in [title, sub] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let stack = NSStackView.vertical(spacing: 6, alignment: .centerX)
        stack.addArrangedSubview(avatar)
        stack.setCustomSpacing(10, after: avatar)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(sub)
        card.addSubview(stack)
        stack.pin(to: card, insets: NSEdgeInsets(top: 10, left: 8, bottom: 10, right: 8))
        card.widthAnchor.constraint(equalToConstant: 124).isActive = true
        for label in [title, sub] {
            label.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        }
        card.toolTip = "Показать треки: \(name)"
        card.onTap = { [weak self] in
            guard let self else { return }
            self.trackSearch.stringValue = name
            self.trackQuery = name
            self.rebuild()
        }
        return card
    }

    // MARK: Мой топ

    /// Плитка «Мой топ»: зелёный градиент со столбиками.
    private func statsTile(size: CGFloat, radius: CGFloat) -> NSView {
        let tint = Self.statsTint
        let tile = GradientTile(radius: radius, colors: [tint.highlighted, tint.shaded])
        let mark = makeSymbol("chart.bar.fill", size: size * 0.36, weight: .bold, color: .white)
        tile.addSubview(mark)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: size),
            tile.heightAnchor.constraint(equalToConstant: size),
            mark.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        return tile
    }

    private func addStatsLibraryRow() {
        let row = HoverRowView()
        let title = makeLabel("Мой топ", font: Theme.text(13, .medium), color: Instrument.inkDim)
        let sub = makeLabel("", font: Theme.text(11.5), color: Instrument.inkFaint)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statsSubLabel = sub
        updateStatsSubtitle()
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        text.addArrangedSubview(title)
        text.addArrangedSubview(sub)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView.horizontal(spacing: 12)
        line.alignment = .centerY
        line.addArrangedSubview(statsTile(size: 38, radius: Instrument.radius))
        line.addArrangedSubview(text)
        line.addArrangedSubview(NSView())
        row.addSubview(line)
        line.pin(to: row, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
        row.isSelected = activeMode == .library && isStats
        row.toolTip = "Сколько и кого вы слушали за неделю, месяц, год и всё время"
        row.onTap = { [weak self] in self?.select(Self.statsID) }
        libraryList.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: libraryList.widthAnchor).isActive = true
        libraryRows.append((Self.statsID, "Мой топ", row, title))
    }

    /// «Моя волна» — бесконечная подборка по вашим трекам; щелчок — сразу играет.
    private func addMyWaveRow() {
        let row = HoverRowView()
        let title = makeLabel("Моя волна", font: Theme.text(13, .medium), color: Instrument.inkDim)
        let playing = Monitor.shared.playlistName == "Моя волна"
        let sub = makeLabel(playing ? "играет сейчас" : "по вашим трекам",
                            font: Theme.text(11.5), color: playing ? Instrument.amber : Instrument.inkFaint)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        text.addArrangedSubview(title)
        text.addArrangedSubview(sub)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let tile = NSView()
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.wantsLayer = true
        tile.layer?.cornerRadius = Instrument.radius
        tile.layer?.backgroundColor = Instrument.well.cgColor
        let mark = makeSymbol("water.waves", size: 17, weight: .semibold, color: Instrument.amber)
        tile.addSubview(mark)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 38), tile.heightAnchor.constraint(equalToConstant: 38),
            mark.centerXAnchor.constraint(equalTo: tile.centerXAnchor), mark.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        let line = NSStackView.horizontal(spacing: 12)
        line.alignment = .centerY
        line.addArrangedSubview(tile)
        line.addArrangedSubview(text)
        line.addArrangedSubview(NSView())
        row.addSubview(line)
        line.pin(to: row, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
        row.toolTip = "Подборка по вашим любимым исполнителям и трекам, играет без конца"
        row.onTap = { [weak self] in
            Monitor.shared.startStream()
            self?.rebuild()
        }
        libraryList.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: libraryList.widthAnchor).isActive = true
    }

    private func updateStatsSubtitle() {
        let week = ListeningStats.top(Monitor.shared.listeningLog, period: .week)
            .reduce(0) { $0 + $1.seconds }
        statsSubLabel?.stringValue = week < 60 ? "Статистика прослушивания"
            : ListeningStats.duration(week) + " за неделю"
    }

    private func rebuildStats() {
        let monitor = Monitor.shared
        shownRevision = monitor.listeningRevision
        lastStatsBuild = Date()
        statsContent.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let log = monitor.listeningLog
        let top = ListeningStats.top(log, period: period)
        let total = top.reduce(0) { $0 + $1.seconds }

        func add(_ view: NSView, spacing: CGFloat) {
            statsContent.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: statsContent.widthAnchor).isActive = true
            statsContent.setCustomSpacing(spacing, after: view)
        }

        // ─── Шапка ───
        let tile = statsTile(size: 168, radius: 10)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.45)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        if !MusicStyle.lite { tile.shadow = shadow }
        let title = makeLabel("Мой топ", font: Theme.rounded(42, .bold))
        var metaParts = [period.caption.prefix(1).uppercased() + period.caption.dropFirst()]
        if total >= 60 {
            metaParts.append(ListeningStats.duration(total))
            metaParts.append(ListeningStats.artistCount(top.count))
        }
        let meta = makeLabel(metaParts.joined(separator: " · "), font: Theme.text(12.5, .medium),
                             color: Theme.textDim)
        for label in [title, meta] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let heroText = NSStackView.vertical(spacing: 6, alignment: .leading)
        heroText.addArrangedSubview(makeCapsLabel("Статистика прослушивания", color: Theme.textDim, size: 11))
        heroText.addArrangedSubview(title)
        heroText.addArrangedSubview(meta)
        heroText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let hero = NSStackView.horizontal(spacing: 22)
        hero.alignment = .centerY
        hero.addArrangedSubview(tile)
        hero.addArrangedSubview(heroText)
        add(hero, spacing: 24)

        // ─── Период ───
        let switcher = NSStackView.horizontal(spacing: 6)
        switcher.alignment = .centerY
        for item in ListeningPeriod.allCases {
            let button = makePillButton(item.title, style: .plain, height: 30,
                                        target: self, action: #selector(periodPicked(_:)))
            button.tag = item.rawValue
            setPillSelected(button, item == period)
            switcher.addArrangedSubview(button)
        }
        switcher.addArrangedSubview(NSView())
        add(switcher, spacing: 22)

        guard total >= 60 else {
            let empty = NSStackView.vertical(spacing: 10, alignment: .centerX)
            empty.edgeInsets = NSEdgeInsets(top: 30, left: 0, bottom: 10, right: 0)
            empty.addArrangedSubview(makeSymbol("headphones", size: 30, weight: .regular, color: Theme.textMuted))
            empty.addArrangedSubview(makeLabel("Пока нечего считать", font: Theme.text(16, .semibold), align: .center))
            let note = makeLabel("Включите музыку в Норе, Music или Spotify, и Нора начнёт считать время по исполнителям.",
                                 font: Theme.text(12), color: Theme.textMuted, align: .center)
            note.lineBreakMode = .byWordWrapping
            note.maximumNumberOfLines = 2
            note.preferredMaxLayoutWidth = 380
            empty.addArrangedSubview(note)
            add(empty, spacing: 0)
            return
        }

        // ─── Итоги ───
        let days = max(1, ListeningStats.activeDays(log, period: period))
        let tiles = NSStackView.horizontal(spacing: 10)
        tiles.distribution = .fillEqually
        tiles.alignment = .top
        tiles.addArrangedSubview(statTile("Послушано", ListeningStats.duration(total), "clock.fill", Theme.accent))
        tiles.addArrangedSubview(statTile("Исполнителей", "\(top.count)", "person.2.fill", Theme.accentAlt))
        tiles.addArrangedSubview(statTile("В день с музыкой", ListeningStats.duration(total / Double(days)),
                                          "calendar", Self.statsTint))
        tiles.addArrangedSubview(statTile("Любимый", top[0].artist, "crown.fill", Theme.warn))
        add(tiles, spacing: 28)

        // ─── График ───
        let bars = ListeningStats.series(log, period: period)
        let byYears = period == .all && bars.first.map { $0.label.count == 4 && Int($0.label) != nil } == true
        let chartTitle = period == .week || period == .month ? "По дням" : (byYears ? "По годам" : "По месяцам")
        add(makeLabel(chartTitle, font: Theme.text(17, .bold)), spacing: 12)
        let chart = ListeningChartView(bars: bars, tint: Self.statsTint)
        chart.heightAnchor.constraint(equalToConstant: 170).isActive = true
        add(chart, spacing: 30)

        // ─── Топ исполнителей ───
        add(makeLabel("Топ исполнителей " + period.caption, font: Theme.text(17, .bold)), spacing: 10)
        let shown = top.prefix(period == .week ? 10 : 20)
        let best = top[0].seconds
        for (rank, entry) in shown.enumerated() {
            add(artistRankRow(rank: rank + 1, entry: entry, best: best, total: total), spacing: 2)
        }
        if top.count > shown.count {
            let more = makeLabel("И ещё " + ListeningStats.artistCount(top.count - shown.count),
                                 font: Theme.text(12), color: Theme.textMuted)
            statsContent.setCustomSpacing(10, after: statsContent.arrangedSubviews.last ?? more)
            add(more, spacing: 0)
        }

        // ─── Топ песен ───
        let songs = ListeningStats.top(monitor.trackListeningLog, period: period)
        guard !songs.isEmpty else { return }
        statsContent.setCustomSpacing(28, after: statsContent.arrangedSubviews.last ?? NSView())
        // Заголовок и «Слушать топ»: песни, что есть в плейлистах Норы, играют по порядку.
        let shownSongs = Array(songs.prefix(period == .week ? 10 : 20))
        topKeys = shownSongs.map(\.artist)
        let songsHead = NSStackView.horizontal(spacing: 10)
        songsHead.alignment = .centerY
        songsHead.addArrangedSubview(makeLabel("Топ песен " + period.caption, font: Theme.text(17, .bold)))
        songsHead.addArrangedSubview(NSView())
        songsHead.addArrangedSubview(makePillButton("Итоги года", symbol: "gift", height: 28,
                                                    target: self, action: #selector(showYearWrap)))
        songsHead.addArrangedSubview(makePillButton("История дня", symbol: "book", height: 28,
                                                    target: self, action: #selector(showDayStory)))
        songsHead.addArrangedSubview(makePillButton("Слушать топ", symbol: "play.fill", style: .accent, height: 28,
                                                    target: self, action: #selector(playWholeTop)))
        add(songsHead, spacing: 10)
        songsHead.widthAnchor.constraint(equalTo: statsContent.widthAnchor).isActive = true
        let songsTotal = songs.reduce(0) { $0 + $1.seconds }
        for (rank, entry) in shownSongs.enumerated() {
            let row = artistRankRow(rank: rank + 1, entry: entry, best: songs[0].seconds, total: songsTotal, song: true)
            // Щелчок по песне — включить её, дальше играет остальной топ.
            (row as? HoverRowView)?.onTap = { [weak self] in
                guard let self else { return }
                Monitor.shared.toast(Monitor.shared.playTop(self.topKeys, startingAt: rank))
                self.refresh(Monitor.shared)
            }
            add(row, spacing: 2)
        }
    }

    private func statTile(_ caption: String, _ value: String, _ symbol: String, _ tint: NSColor) -> NSView {
        let box = NSView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = Theme.veil(0.06).cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.hairline.cgColor
        let valueLabel = makeLabel(value, font: Theme.rounded(19, .bold))
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        valueLabel.toolTip = value
        let captionLabel = makeLabel(caption, font: Theme.text(11.5), color: Theme.textMuted)
        captionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView.vertical(spacing: 4, alignment: .leading)
        stack.addArrangedSubview(makeRoundIcon(symbol, tint: tint, size: 26))
        stack.setCustomSpacing(10, after: stack.arrangedSubviews[0])
        stack.addArrangedSubview(valueLabel)
        stack.addArrangedSubview(captionLabel)
        box.addSubview(stack)
        stack.pin(to: box, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 12))
        for label in [valueLabel, captionLabel] {
            label.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
        }
        return box
    }

    /// Строка топа: место, «портрет», имя, доля времени, полоса и часы.
    /// Строка топа. Для песни (song) запись — «Название — Исполнитель»: крупно название, ниже — исполнитель.
    private func artistRankRow(rank: Int, entry: ListeningEntry, best: Double, total: Double,
                               song: Bool = false) -> NSView {
        let parts = entry.artist.components(separatedBy: " — ")
        let heading = song && parts.count > 1 ? parts.dropLast().joined(separator: " — ") : entry.artist
        let byline = song && parts.count > 1 ? parts.last! + " · " : ""
        let row = HoverRowView()
        let place = makeLabel("\(rank)", font: Theme.rounded(rank <= 3 ? 17 : 14, .bold),
                              color: rank <= 3 ? Self.statsTint : Theme.textMuted, align: .center)
        place.widthAnchor.constraint(equalToConstant: 28).isActive = true

        let size: CGFloat = 42
        let base = artistColor(entry.artist)
        let avatar = GradientTile(radius: size / 2, colors: [base.highlighted, base.shaded])
        let unknown = entry.artist == ListeningStats.unknownArtist
        let letter: NSView = unknown
            ? makeSymbol("questionmark", size: 15, weight: .bold, color: .white)
            : makeLabel(String(heading.prefix(1)).uppercased(), font: Theme.rounded(17, .bold),
                        color: .white, align: .center)
        avatar.addSubview(letter)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: size),
            avatar.heightAnchor.constraint(equalToConstant: size),
            letter.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            letter.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
        ])

        let name = makeLabel(heading, font: Theme.text(13.5, .semibold))
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let share = Int((entry.seconds / max(total, 1) * 100).rounded())
        let sub = makeLabel(byline + (share < 1 ? "меньше 1% времени" : "\(share)% времени"),
                            font: Theme.text(11.5), color: Theme.textMuted)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView.vertical(spacing: 2, alignment: .leading)
        text.addArrangedSubview(name)
        text.addArrangedSubview(sub)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Полоса относительно лидера: у первого места она полная.
        let barWidth: CGFloat = 150
        let track = NSView()
        track.translatesAutoresizingMaskIntoConstraints = false
        track.wantsLayer = true
        track.layer?.cornerRadius = 3
        track.layer?.backgroundColor = Theme.veil(0.08).cgColor
        let fill = NSView()
        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.wantsLayer = true
        fill.layer?.cornerRadius = 3
        fill.layer?.backgroundColor = (rank == 1 ? Self.statsTint : Self.statsTint.withAlphaComponent(0.6)).cgColor
        track.addSubview(fill)
        NSLayoutConstraint.activate([
            track.widthAnchor.constraint(equalToConstant: barWidth),
            track.heightAnchor.constraint(equalToConstant: 6),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalToConstant: max(6, barWidth * CGFloat(entry.seconds / max(best, 1)))),
        ])

        let time = makeLabel(ListeningStats.duration(entry.seconds), font: Theme.digits(12.5, .medium),
                             color: Theme.textDim, align: .right)
        time.widthAnchor.constraint(equalToConstant: 104).isActive = true

        let line = NSStackView.horizontal(spacing: 12)
        line.alignment = .centerY
        line.addArrangedSubview(place)
        line.addArrangedSubview(avatar)
        line.addArrangedSubview(text)
        line.addArrangedSubview(NSView())
        line.addArrangedSubview(track)
        line.addArrangedSubview(time)
        row.addSubview(line)
        line.pin(to: row, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 12))
        row.toolTip = song ? "Щелчок включает · \(ListeningStats.duration(entry.seconds)) \(period.caption)"
            : "\(entry.artist): \(ListeningStats.duration(entry.seconds)) \(period.caption)"
        return row
    }

    /// Песни топа, показанные сейчас, — по порядку («Название — Исполнитель»).
    private var topKeys: [String] = []

    @objc private func showDayStory() { DayStory.show() }
    @objc private func showYearWrap() { YearWrap.show() }

    @objc private func playWholeTop() {
        guard !topKeys.isEmpty else { return }
        Monitor.shared.toast(Monitor.shared.playTop(topKeys, startingAt: 0))
        refresh(Monitor.shared)
    }

    @objc private func periodPicked(_ sender: NSButton) {
        guard let picked = ListeningPeriod(rawValue: sender.tag), picked != period else { return }
        period = picked
        UserDefaults.standard.set(picked.rawValue, forKey: "nora_music_period")
        // Перестраиваем после клика: нажатая кнопка ещё обрабатывает событие.
        DispatchQueue.main.async { [weak self] in self?.rebuildStats() }
    }

    // MARK: Обновление

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if soundPopover?.isShown == true { roomAudio?.refresh() }
        if sidebarRevision != monitor.playlistRevision && musicDesk.showsLibrary {
            if pendingRevision != monitor.playlistRevision {
                revisionWork?.cancel()
                pendingRevision = monitor.playlistRevision
                let work = DispatchWorkItem { [weak self] in
                    self?.pendingRevision = nil
                    self?.refreshWorkspace(Monitor.shared)
                    self?.updatePlayingState(Monitor.shared)
                }
                revisionWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
            }
        } else { refreshWorkspace(monitor) }
        // Статистика растёт каждую секунду звука — перерисовываем не чаще раза в 15 секунд.
        if activeMode == .library, monitor.listeningRevision != shownRevision, Date().timeIntervalSince(lastStatsBuild) > 15 {
            updateStatsSubtitle()
            if isStats { rebuildStats() } else { shownRevision = monitor.listeningRevision }
            lastStatsBuild = Date()
        }
        updateBar(monitor)
        updatePlayingState(monitor)
    }

    /// Подсветка играющего: строка трека, плейлист в медиатеке, кнопка «Слушать».
    private func updatePlayingState(_ monitor: Monitor) {
        var hash = Hasher()
        hash.combine(monitor.currentTrackPath)
        hash.combine(monitor.isPlaying)
        hash.combine(monitor.playlistRevision)
        hash.combine(monitor.playlistName)
        hash.combine(monitor.shuffleEnabled)
        hash.combine(selectedID)
        hash.combine(trackRows.count)
        let key = hash.finalize()
        guard playingSignature != key else { return }
        playingSignature = key
        let path = monitor.currentTrackPath
        for row in trackRows {
            row.setCurrent(path != nil && row.path == path, playing: monitor.isPlaying)
        }
        updatePlayingMembership(monitor)
        for item in libraryRows {
            let playing = path != nil && monitor.playlistName == item.name
                && membership.playlists.contains(item.id)
            item.title.textColor = playing ? MusicStyle.accent : MusicStyle.ink
        }
        guard activeMode == .library else { return }
        let pause = isSelectedPlaying(monitor) && monitor.isPlaying
        heroPlay?.image = NSImage(compatSymbol: pause ? "pause.fill" : "play.fill",
                                  accessibilityDescription: nil)
        heroPlay?.toolTip = pause ? "Пауза" : "Слушать"
        heroPlay?.setAccessibilityLabel(heroPlay?.toolTip)
        heroShuffle?.contentTintColor = monitor.shuffleEnabled ? MusicStyle.accent : MusicStyle.secondary
    }

    nonisolated private static func findMembership(_ path: String, in playlists: [Monitor.Playlist]) -> TrackMembership {
        var result = TrackMembership()
        for playlist in playlists {
            for (index, track) in playlist.tracks.enumerated() {
                if index.isMultiple(of: 128), Task.isCancelled { return TrackMembership() }
                guard track.path == path else { continue }
                result.playlists.insert(playlist.id)
                result.liked = result.liked || track.liked
                result.disliked = result.disliked || track.disliked
            }
        }
        return result
    }

    private func updatePlayingMembership(_ monitor: Monitor) {
        let path = monitor.currentTrackPath
        guard membershipRevision != monitor.playlistRevision || membershipPath != path else { return }
        membershipRevision = monitor.playlistRevision
        membershipPath = path
        membershipTask?.cancel()
        membershipTask = nil
        membership = TrackMembership()
        guard let path else { return }
        let playlists = monitor.playlists, revision = monitor.playlistRevision
        guard Self.isLarge(playlists) else {
            membership = Self.findMembership(path, in: playlists)
            return
        }
        membershipTask = Task { [weak self] in
            let job = Task.detached(priority: .userInitiated) { Self.findMembership(path, in: playlists) }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled, let self else { return }
            self.membershipTask = nil
            guard monitor.currentTrackPath == path, monitor.playlistRevision == revision else {
                self.membershipRevision = nil
                return
            }
            self.membership = result
            self.playingSignature = nil
            self.barSignature = nil
            self.updateBar(monitor)
            self.updatePlayingState(monitor)
        }
    }

    /// Играет ли сейчас трек открытого плейлиста из его же очереди.
    private func isSelectedPlaying(_ monitor: Monitor, immediate: Bool = false) -> Bool {
        guard let playlist = selectedPlaylist, monitor.currentTrackPath != nil,
              monitor.playlistName == playlist.name else { return false }
        updatePlayingMembership(monitor)
        if immediate, membershipTask != nil {
            return playlist.tracks.contains { $0.path == monitor.currentTrackPath }
        }
        return membership.playlists.contains(playlist.id)
    }

    private func updateBar(_ monitor: Monitor) {
        let hasTrack = monitor.nowPlayingSource != nil && !monitor.trackTitle.isEmpty

        // Обновление времени не требует поиска отметок по всей коллекции.
        updatePosition(monitor)
        var hash = Hasher()
        hash.combine(monitor.currentTrackPath)
        hash.combine(monitor.playlistRevision)
        hash.combine(monitor.trackTitle)
        hash.combine(monitor.trackArtist)
        hash.combine(monitor.openedFileName)
        hash.combine(monitor.nowPlayingSource)
        hash.combine(monitor.trackArtwork.map(ObjectIdentifier.init))
        hash.combine(monitor.isMusicMuted)
        hash.combine(monitor.volume <= 0.001)
        hash.combine(monitor.repeatMode.symbol)
        hash.combine(monitor.shuffleEnabled)
        hash.combine(monitor.isPlaying)
        let key = hash.finalize()
        guard barSignature != key else { return }
        barSignature = key

        // Новый трек — обложка и подписи плавно перетекают, а не перескакивают.
        let shown = hasTrack ? monitor.trackTitle : ""
        if shown != barShownTitle, !MusicStyle.lite {
            for view in [barCover, barTitle, barArtist] as [NSView] {
                view.wantsLayer = true
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.20
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                view.layer?.add(fade, forKey: "track")
            }
        }
        barShownTitle = shown
        if hasTrack {
            barTitle.stringValue = monitor.trackTitle
            barTitle.textColor = MusicStyle.ink
            var artist = monitor.trackArtist
            if monitor.openedFileName == nil, let source = monitor.nowPlayingSource { artist += " · \(source)" }
            barArtist.stringValue = artist
        } else {
            barTitle.stringValue = "Не играет"
            barTitle.textColor = Instrument.inkDim
            barArtist.stringValue = ""
        }
        let artwork = hasTrack ? monitor.trackArtwork : nil
        barCover.image = artwork ?? fallbackArtwork
        barCover.contentTintColor = artwork == nil ? Instrument.inkFaint : nil
        barTitle.toolTip = hasTrack ? barTitle.stringValue : nil
        barArtist.toolTip = hasTrack ? barArtist.stringValue : nil
        barArtist.isHidden = barArtist.stringValue.isEmpty

        updatePlayingMembership(monitor)
        let liked = membership.liked
        barLike?.image = NSImage(compatSymbol: liked ? "heart.fill" : "heart",
                                 accessibilityDescription: nil)
        barLike?.contentTintColor = liked ? MusicStyle.accent : MusicStyle.secondary
        barLike?.toolTip = liked ? "Убрать из «\(Monitor.likesPlaylistName)»" : "Нравится"
        barLike?.setAccessibilityLabel(barLike?.toolTip)
        barDislike?.image = NSImage(compatSymbol:membership.disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                                    accessibilityDescription:nil)
        barDislike?.contentTintColor = membership.disliked ? MusicStyle.accent : MusicStyle.secondary
        barDislike?.toolTip = membership.disliked ? "Вернуть в подборки" : "Пропускать в подборках"
        barDislike?.setAccessibilityLabel(barDislike?.toolTip)
        barDislike?.isEnabled = monitor.externalSource == nil
        barHasTrack = hasTrack
        adaptPlayerBar(width: bounds.width)

        musicMuteButton?.contentTintColor = monitor.isMusicMuted ? Theme.accent : Theme.textDim
        let musicAction = monitor.isMusicMuted ? "Включить музыку Норы" : "Выключить музыку Норы"
        musicMuteButton?.toolTip = musicAction
        musicMuteButton?.setAccessibilityLabel(musicAction)
        let macMuted = monitor.volume <= 0.001
        macMuteButton?.image = NSImage(systemSymbolName: macMuted ? "speaker.slash" : "speaker.wave.2", accessibilityDescription: nil)
        let macAction = macMuted ? "Включить звук Mac" : "Выключить звук Mac"
        macMuteButton?.toolTip = macAction
        macMuteButton?.setAccessibilityLabel(macAction)
        let mode = monitor.repeatMode
        barRepeat?.image = NSImage(compatSymbol: mode.symbol, accessibilityDescription: nil)
        barRepeat?.contentTintColor = mode == .off ? Theme.textMuted : Theme.accent
        barRepeat?.toolTip = mode.title
        barShuffle?.contentTintColor = monitor.shuffleEnabled ? Theme.accent : Theme.textMuted

        let playing = monitor.isPlaying && hasTrack
        if barShownPlaying != playing, !MusicStyle.lite, let layer = barPlay?.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.18
            layer.add(fade, forKey: "icon")
        }
        barShownPlaying = playing
        barPlay?.image = NSImage(compatSymbol: playing ? "pause.fill" : "play.fill",
                                 accessibilityDescription: nil)
        barPlay?.setAccessibilityLabel(playing ? "Пауза" : "Играть")
        barPlay?.toolTip = playing ? "Пауза" : "Играть"
    }

    private func updatePosition(_ monitor: Monitor) {
        // Пока человек тянет ползунок — не перебиваем его значение. Полоса едет плавно, а не скачками.
        if NSEvent.pressedMouseButtons == 0 {
            let duration = max(monitor.trackDuration, 1)
            if progress.maxValue != duration { progress.maxValue = duration }
            let step = monitor.trackPosition - progress.doubleValue
            if step > 0, step < 2.5, !MusicStyle.lite {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = step
                    context.timingFunction = CAMediaTimingFunction(name: .linear)
                    progress.animator().doubleValue = monitor.trackPosition
                }
            } else if step != 0 {
                progress.doubleValue = monitor.trackPosition
            }
            if volume.doubleValue != monitor.musicVolume { volume.doubleValue = monitor.musicVolume }
        }
        let elapsed = musicTime(monitor.trackPosition), total = musicTime(monitor.trackDuration)
        if timeLabel.stringValue != elapsed { timeLabel.stringValue = elapsed }
        if durationLabel.stringValue != total { durationLabel.stringValue = total }

        barSleep?.contentTintColor = monitor.sleepTimerActive ? Theme.accent : Theme.textDim
        barSleep?.toolTip = monitor.sleepTimerLeft.map { "Таймер сна: \($0)" } ?? "Таймер сна"
    }

    // MARK: Оформление

    private func color(of playlist: Monitor.Playlist) -> NSColor {
        playlist.artHex.isEmpty ? Theme.accentAlt : (Theme.zoneColor(playlist.artHex) ?? Theme.accentAlt)
    }

    /// Фирменный градиент — только пока у «Мне нравится» стоит цвет по умолчанию.
    /// Выбранный человеком цвет действует на этот плейлист так же, как на остальные.
    private func usesBrandCover(_ playlist: Monitor.Playlist) -> Bool {
        playlist.name == Monitor.likesPlaylistName
            && (playlist.artHex.isEmpty || playlist.artHex == Monitor.likesDefaultArtHex)
    }

    /// Обложка плейлиста: у «Мне нравится» — сердце, у остальных — первая буква;
    /// фон — цвет плейлиста или фирменный градиент.
    private func coverTile(for playlist: Monitor.Playlist, size: CGFloat, radius: CGFloat) -> NSView {
        let isLikes = playlist.name == Monitor.likesPlaylistName
        let base = color(of: playlist)
        let tile = usesBrandCover(playlist)
            ? GradientTile(radius: radius, colors:[MusicStyle.rose, MusicStyle.rgb(0xC98DE3)])
            : GradientTile(radius: radius, colors: [base.highlighted, base.shaded])
        let mark: NSView
        if isLikes {
            mark = makeSymbol("heart.fill", size: size * 0.36, weight: .bold, color: .white)
        } else {
            mark = makeLabel(playlist.name.isEmpty ? "♪" : String(playlist.name.prefix(1)).uppercased(),
                             font: Theme.rounded(size * 0.42, .bold), color: .white, align: .center)
        }
        tile.addSubview(mark)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: size),
            tile.heightAnchor.constraint(equalToConstant: size),
            mark.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        if let name = playlist.artImage {
            MusicArtwork.shared.local(name, directory: Monitor.coversFolder) { [weak tile, weak mark] image in
                guard let image, let tile else { return }
                let artwork = NSImageView()
                artwork.translatesAutoresizingMaskIntoConstraints = false
                artwork.imageScaling = .scaleAxesIndependently
                artwork.image = NSImage(cgImage: image, size: NSSize(width: size, height: size))
                artwork.wantsLayer = true
                artwork.layer?.cornerRadius = radius
                artwork.layer?.cornerCurve = .continuous
                artwork.layer?.masksToBounds = true
                mark?.isHidden = true
                tile.addSubview(artwork)
                artwork.pin(to: tile)
            }
        } else if !usesBrandCover(playlist), !playlist.coverLinks.isEmpty {
            let links = playlist.coverLinks
            let art = MusicArtworkTile()
            art.translatesAutoresizingMaskIntoConstraints = false
            art.radius = radius
            art.isHidden = true
            tile.addSubview(art)
            art.pin(to:tile)
            for (i,link) in links.enumerated() {
                MusicArtwork.shared.remote(link) { [weak art,weak mark] cg in
                    guard let art, let cg else { return }
                    let image = NSImage(cgImage:cg,size:.zero)
                    if art.image == nil { art.image = image }
                    art.tiles[i] = image
                    mark?.isHidden = true
                    art.isHidden = false
                    art.needsDisplay = true
                }
            }
        }
        return tile
    }

    /// Мини-обложка трека. «Не нравится» — серая, с опущенным пальцем.
    private func trackCover(_ track: Monitor.PlaylistTrack, size: CGFloat) -> NSView {
        if let link = track.coverURL {
            let view = RemoteCoverView(radius: 5, fallback: artistColor(track.artist ?? track.displayName))
            NSLayoutConstraint.activate([
                view.widthAnchor.constraint(equalToConstant: size),
                view.heightAnchor.constraint(equalToConstant: size),
            ])
            view.load(link)
            return view
        }
        let base = track.disliked ? Theme.textMuted : artistColor(track.artist ?? track.displayName)
        let tile = GradientTile(radius: 5, colors: [base.highlighted.withAlphaComponent(0.85),
                                                    base.shaded.withAlphaComponent(0.85)])
        let mark = makeSymbol(track.disliked ? "hand.thumbsdown.fill" : "music.note",
                              size: size * 0.36, color: .white)
        tile.addSubview(mark)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: size),
            tile.heightAnchor.constraint(equalToConstant: size),
            mark.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        return tile
    }

    /// Устойчивый цвет по имени: у одного исполнителя он всегда один и тот же.
    private func artistColor(_ name: String) -> NSColor {
        let palette = [Theme.accent, Theme.accentAlt, Theme.good, Theme.warn, Theme.bad,
                       NSColor(srgbRed: 0.20, green: 0.70, blue: 0.80, alpha: 1)]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    private func meta(for playlist: Monitor.Playlist, duration total: Double) -> String {
        var parts = [trackCount(playlist.tracks.count)]
        if total > 0, total.isFinite, total < Double(Int.max) {
            let minutes = Int(total / 60)
            parts.append(minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(max(1, minutes)) мин")
        }
        if playlist.isPinned { parts.append("закреплён") }
        return parts.joined(separator: " · ")
    }

    private func trackCount(_ n: Int) -> String {
        let word = n % 10 == 1 && n % 100 != 11 ? "трек"
            : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "трека" : "треков")
        return "\(n) \(word)"
    }

    // MARK: Медиатека и плейлисты

    private func select(_ id: String) {
        if lyricMode != nil { presentLyrics(nil) }
        guard id != selectedID || activeMode != .library else { return }
        remember()
        selectedID = id
        shownTracks = MusicScreenPaging.firstPage
        trackQuery = ""
        trackSearch.stringValue = ""
        if activeMode != .library {
            activeMode = .library
            workspaceModeChanged()
        } else {
            musicDesk.previous.isEnabled = !pageTrail.isEmpty || !backStack.isEmpty
            musicDesk.next.isEnabled = false
        }
        // Список перестраиваем после клика: строка, по которой щёлкнули, ещё обрабатывает событие.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectedID == id, self.activeMode == .library else { return }
            for item in self.libraryRows { item.row.isSelected = item.id == id }
            if !self.isStats && self.signature != self.makeSignature(Monitor.shared) { self.rebuildPlaylist() }
            self.playingSignature = nil
            self.signature = self.makeSignature(Monitor.shared)
            self.updatePlayingState(Monitor.shared)
            self.applyMode()
            for scroll in [self.mainScroll, self.statsScroll].compactMap({ $0 }) {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    @objc private func librarySearchChanged(_ sender: NSSearchField) {
        let query = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard libraryQuery != query else { return }
        librarySearchTask?.cancel()
        librarySearchTask = nil
        librarySearchKey = nil
        libraryLimit = MusicScreenPaging.libraryPage
        libraryQuery = query
        rebuildLibrary()
        playingSignature = nil
        updatePlayingState(Monitor.shared)
        signature = makeSignature(Monitor.shared)
    }

    @objc private func trackSearchChanged(_ sender: NSSearchField) {
        let query = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trackQuery != query else { return }
        trackQuery = query
        shownTracks = MusicScreenPaging.firstPage
        rebuildPlaylist()
        updatePlayingState(Monitor.shared)
        signature = makeSignature(Monitor.shared)
    }

    /// «Создать плейлист»: спрашиваем название, создаём и сразу открываем.
    @objc private func createPlaylist() {
        let alert = NSAlert()
        alert.messageText = "Новый плейлист"
        alert.informativeText = "Введите название плейлиста:"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Например: Тренировка"
        alert.accessoryView = field
        alert.addButton(withTitle: "Создать")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let before = Set(Monitor.shared.playlists.map { $0.id })
        Monitor.shared.toast(Monitor.shared.addPlaylist(name: field.stringValue))
        if let created = Monitor.shared.playlists.first(where: { !before.contains($0.id) }) {
            select(created.id)
            selectWorkspaceMode(.library)
            return
        }
        rebuild()
    }

    @objc private func playSelected() {
        if isSelectedPlaying(Monitor.shared, immediate: true) {
            togglePlay()
        } else {
            playSelectedPlaylist(from: 0)
        }
    }

    private func playSelectedPlaylist(from track: Int) {
        guard let index = selectedIndex else { return }
        Monitor.shared.toast(Monitor.shared.playPlaylist(at: index, startingAt: track))
        refresh(Monitor.shared)
    }

    @objc private func addTracks() {
        guard !isStats, let playlist = selectedPlaylist else {
            Monitor.shared.toast("Выберите плейлист для добавления треков.")
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio]
        panel.message = "Выберите треки для плейлиста «\(playlist.name)»"
        panel.prompt = "Добавить"
        guard panel.runModal() == .OK, selectedPlaylist?.id == playlist.id else { return }
        addFiles(panel.urls)
    }

    /// Добавляет файлы в открытый плейлист — из окна выбора или перетаскиванием.
    private func addFiles(_ urls: [URL]) {
        guard !isStats, let index = selectedIndex, !urls.isEmpty else { return }
        let existing = Set(Monitor.shared.playlists[index].tracks.map { $0.path })
        let fresh = urls.filter { !existing.contains($0.path) }
        for url in fresh { Monitor.shared.addTrack(url, toPlaylist: index) }
        if fresh.isEmpty {
            Monitor.shared.toast("Эти треки уже в плейлисте.")
        } else {
            Monitor.shared.toast(fresh.count == 1 ? "Добавлен трек: \(fresh[0].deletingPathExtension().lastPathComponent)"
                                                  : "Добавлено: \(trackCount(fresh.count))")
        }
        rebuild()
    }

    @objc private func pickArt() {
        pickingArtID = selectedID
        openColorPanel()
    }

    private func openColorPanel() {
        let panel = NSColorPanel.shared
        /* Палитра открывается на текущем цвете плейлиста. Раньше в ней оставался
           прошлый выбор, и щелчок по тому же цвету не присылал изменения.
           Цвет ставим до цели: иначе сама установка «выбрала» бы его. */
        panel.setTarget(nil)
        panel.setAction(nil)
        if let playlist = Monitor.shared.playlists.first(where: { $0.id == pickingArtID }) {
            panel.color = color(of: playlist)
        }
        panel.setTarget(self)
        panel.setAction(#selector(playlistArtPicked(_:)))
        panel.showsAlpha = false
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func playlistArtPicked(_ sender: NSColorPanel) {
        guard let index = Monitor.shared.playlists.firstIndex(where: { $0.id == pickingArtID }) else { return }
        let c = sender.color.usingColorSpace(.sRGB) ?? sender.color
        let hex = String(format: "%02X%02X%02X",
                         Int(round(c.redComponent * 255)),
                         Int(round(c.greenComponent * 255)),
                         Int(round(c.blueComponent * 255)))
        // Выбранный цвет виден, только если картинки нет, — поэтому картинку убираем.
        if Monitor.shared.playlists[index].artImage != nil { Monitor.shared.clearPlaylistCover(at: index) }
        Monitor.shared.setPlaylistArt(hex, at: index)
        rebuild()
    }

    @objc private func togglePinSelected() {
        guard let index = selectedIndex else { return }
        Monitor.shared.togglePin(at: index)
        rebuild()
    }

    @objc private func removeSelected() {
        guard let playlist = selectedPlaylist else { return }
        removePlaylist(playlist.id)
    }

    private func removePlaylist(_ id: String) {
        let monitor = Monitor.shared
        guard let index = monitor.playlists.firstIndex(where: { $0.id == id }),
              monitor.removePlaylist(at: index, undoable: true) else { return }
        if selectedID == id {
            selectedID = monitor.playlists.first?.id ?? "nora-likes"
        }
        rebuild()
    }

    /// Меню плейлиста по правому щелчку в медиатеке.
    private func playlistMenu(_ id: String) -> NSMenu? {
        guard let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else { return nil }
        let menu = NSMenu()
        menu.addItem(menuItem("Слушать", "play.fill", #selector(menuPlayPlaylist(_:)), id))
        menu.addItem(menuItem(playlist.isPinned ? "Открепить" : "Закрепить", "pin",
                              #selector(menuPinPlaylist(_:)), id))
        if playlist.name != Monitor.likesPlaylistName {
            menu.addItem(menuItem("Название и описание…", "pencil", #selector(menuEditPlaylist(_:)), id))
        }
        menu.addItem(menuItem("Картинка для обложки…", "photo", #selector(menuCoverPlaylist(_:)), id))
        menu.addItem(menuItem("Цвет обложки…", "paintpalette", #selector(menuArtPlaylist(_:)), id))
        if playlist.artImage != nil {
            menu.addItem(menuItem("Убрать картинку", "xmark.square", #selector(menuClearCover(_:)), id))
        }
        if let transfer = transferMenu(playlist) {
            menu.addItem(.separator())
            menu.addItem(transfer)
        }
        // Удалить можно любой плейлист, и «Мне нравится» тоже: свой вернётся с первым лайком.
        menu.addItem(.separator())
        menu.addItem(menuItem("Удалить плейлист", "trash", #selector(menuRemovePlaylist(_:)), id))
        return menu
    }

    private func menuItem(_ title: String, _ symbol: String, _ action: Selector, _ object: Any?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = object
        item.image = NSImage(compatSymbol: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func menuPlayPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let index = Monitor.shared.playlists.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.toast(Monitor.shared.playPlaylist(at: index))
        refresh(Monitor.shared)
    }

    @objc private func menuPinPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let index = Monitor.shared.playlists.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.togglePin(at: index)
        rebuild()
    }

    @objc private func menuArtPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        pickingArtID = id
        openColorPanel()
    }

    @objc private func menuCoverPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        chooseCoverImage(for: id)
    }

    @objc private func menuClearCover(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let index = Monitor.shared.playlists.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.clearPlaylistCover(at: index)
        rebuild()
    }

    // MARK: Импорт и перенос

    @objc private func showImport() { importDialog(prefill: nil) }

    private func importDialog(prefill: String?) {
        let alert = NSAlert()
        alert.messageText = "Ссылка или список из медиатеки"
        alert.informativeText = "Скопируйте ссылку на трек, альбом или открытый плейлист из Яндекс Музыки, VK Музыки, Spotify или SoundCloud. Ссылка на профиль Яндекса добавит открытые плейлисты.\n\nНора сохраняет список и обложки. Полные записи играют через сервис и могут потребовать входа."
        alert.informativeText += "\nДля Apple Music и YouTube вставьте список. По одной строке «Исполнитель — Название». Список сверяется только с медиатекой Норы."
        let controls = NSView(frame:NSRect(x:0,y:0,width:402,height:188))
        let scroll = NSScrollView(frame:NSRect(x:0,y:79,width:402,height:106))
        scroll.hasVerticalScroller = true
        let field = NSTextView(frame:scroll.contentView.bounds)
        field.isRichText = false
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.setAccessibilityLabel("Ссылка или список треков")
        scroll.documentView = field
        if let clip = prefill ?? NSPasteboard.general.string(forType:.string), MusicImport.service(for:clip) != nil {
            field.string = clip.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let explicit = NSButton(checkboxWithTitle:"Для ссылок предпочитать версии Explicit",target:nil,action:nil)
        explicit.frame = NSRect(x:0,y:47,width:402,height:26)
        explicit.state = UserDefaults.standard.object(forKey:"music_prefer_explicit") as? Bool == false ? .off : .on
        let help = NSTextField(wrappingLabelWithString:"Нора отправит названия треков и исполнителей в поиск Яндекс Музыки. Для песен без совпадений останется исходная версия.")
        help.frame = NSRect(x:2,y:0,width:396,height:45)
        help.font = .systemFont(ofSize:12)
        help.textColor = .secondaryLabelColor
        controls.addSubview(scroll)
        controls.addSubview(explicit)
        controls.addSubview(help)
        alert.accessoryView = controls
        alert.addButton(withTitle:"Добавить")
        alert.addButton(withTitle:"Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
        let input = field.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if !input.contains("://"), MusicImport.service(for: input) == nil {
            previewList(input)
            return
        }
        guard MusicImport.service(for: input) != nil else {
            Monitor.shared.toast("Нет доступа к списку по этой ссылке. Вставьте названия треков построчно.")
            return
        }
        let search = explicit.state == .on
        if !Monitor.isDemo { UserDefaults.standard.set(search, forKey:"music_prefer_explicit") }
        runImport(input,preferExplicit:search)
    }

    private func previewList(_ input: String) {
        Task { @MainActor [weak self] in
            let monitor = Monitor.shared
            let revision = monitor.playlistRevision
            let plan = await MusicMatchJob.shared.matchList(input, in: monitor.playlists)
            guard let self, self.window != nil, !AppLock.shared.isLocked else { return }
            let alert = NSAlert()
            alert.messageText = "Найдено уникальных треков: \(plan.tracks.count)"
            alert.informativeText = "Пропущено (нет точного совпадения): \(plan.missing.count)\n" +
                plan.missing.prefix(4).map { String($0.prefix(80)) }.joined(separator:"\n")
            if !plan.tracks.isEmpty { alert.addButton(withTitle:"Создать плейлист") }
            alert.addButton(withTitle:"Закрыть")
            guard alert.runModal() == .alertFirstButtonReturn, !plan.tracks.isEmpty, !AppLock.shared.isLocked else { return }
            guard revision == monitor.playlistRevision else { monitor.toast("Медиатека изменилась. Повторите импорт."); return }
            self.didImport(monitor.importMatched(plan.tracks), note:nil, preferExplicit:false)
        }
    }

    private func updateImportStatus() {
        let job = MusicMatchJob.shared
        if let status = job.label {
            musicDesk.showActivity(status, progress:job.progress, canCancel:true)
        } else {
            musicDesk.showActivity(importsInFlight.isEmpty ? nil : "Загружаю список треков… Уже можно слушать музыку из медиатеки.")
        }
    }

    private func didImport(_ id: String, note: String?, preferExplicit: Bool) {
        guard let list = Monitor.shared.playlists.first(where: { $0.id == id }) else { return }
        Monitor.shared.toast(note ?? "Добавлено · \(trackCount(list.tracks.count))")
        select(id)
        refreshWorkspace(Monitor.shared)
        if preferExplicit, !list.tracks.isEmpty { MusicMatchJob.shared.enqueue(id) }
    }

    private func runImport(_ link: String, preferExplicit: Bool = false, approved:String? = nil) {
        let source = MusicImport.canonical(link)
        guard importsInFlight.insert(source).inserted else { return }
        updateImportStatus()
        if selectedPlaylist?.source.map(MusicImport.canonical) == source { heroSync?.isEnabled = false }
        let service = MusicImport.service(for: link)
        guard let approved else {
            let library = Monitor.shared.playlists
            let revision = Monitor.shared.playlistRevision
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let result = Result { try MusicImportPlan.fetch(link) { _,_ in } }
                let plans = (try? result.get()).map { MusicImportPlan.prepare($0.0,library:library) } ?? []
                let tracks = plans.flatMap { $0.list.tracks }
                let available = tracks.filter { !$0.skipInQueue }
                let known = Set(library.flatMap { $0.tracks.map(\.path) })
                let matches = available.filter { known.contains($0.path) }.count
                let examples = MusicImport.textList(Array(available.prefix(4)))
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.importsInFlight.remove(source)
                    self.updateImportStatus()
                    if self.selectedPlaylist?.source.map(MusicImport.canonical) == source { self.heroSync?.isEnabled = true }
                    guard !AppLock.shared.isLocked else { return }
                    guard case let .success((items,total)) = result else {
                        if service == .vk {
                            VKMusicPanel.show(source) { [weak self] list in
                                guard !AppLock.shared.isLocked else { return }
                                let prompt = NSAlert()
                                prompt.messageText = "Перенести из VK: \(list.tracks.count) треков?"
                                prompt.informativeText = list.tracks.prefix(4).map(\.title).joined(separator:"\n")
                                prompt.addButton(withTitle:"Перенести")
                                prompt.addButton(withTitle:"Отмена")
                                guard prompt.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
                                Monitor.shared.importVK(list,from:source) { id in
                                    if let id { self?.didImport(id,note:nil,preferExplicit:preferExplicit) }
                                }
                            }
                        } else { Monitor.shared.toast("Список недоступен. Проверьте ссылку и доступ или вставьте названия построчно.") }
                        return
                    }
                    let alert = NSAlert()
                    alert.messageText = "Плейлисты: \(items.count) из \(total) · треков: \(tracks.count)"
                    alert.informativeText = "Доступно: \(available.count), из них уже в медиатеке по ссылке: \(matches). Пропущено при воспроизведении: \(tracks.count-available.count).\n" + examples
                    alert.addButton(withTitle:"Перенести")
                    alert.addButton(withTitle:"Отмена")
                    guard alert.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
                    guard revision == Monitor.shared.playlistRevision else { Monitor.shared.toast("Медиатека изменилась. Повторите перенос."); return }
                    self.runImport(link,preferExplicit:preferExplicit,approved:MusicImportPlan.stage(items,total:total))
                }
            }
            return
        }
        Monitor.shared.importMusic(approved,progress:{ [weak self] done,total in
            guard let self, self.importsInFlight.contains(source), MusicMatchJob.shared.label == nil else { return }
            self.musicDesk.showActivity("Читаю плейлисты · \(done) из \(total)",progress:Double(done)/Double(total))
        }) { [weak self] result in
            guard let self else { return }
            self.importsInFlight.remove(source)
            self.updateImportStatus()
            if self.selectedPlaylist?.source.map(MusicImport.canonical) == source { self.heroSync?.isEnabled = true }
            guard !AppLock.shared.isLocked else { return }
            switch result {
            case .success(let imported):
                self.didImport(imported.id,note:imported.note,preferExplicit:preferExplicit)
                if preferExplicit {
                    for id in imported.ids.dropFirst() { MusicMatchJob.shared.enqueue(id) }
                }
            case .failure(let error):
                guard service == .vk, let issue = error as? VKMusic.Issue,
                      issue == .unavailable || issue == .incomplete || issue == .size else {
                    Monitor.shared.toast(error.localizedDescription)
                    return
                }
                VKMusicPanel.show(source) { [weak self] list in
                    Monitor.shared.importVK(list,from:source) { [weak self] id in
                        guard let id, !AppLock.shared.isLocked else { return }
                        self?.didImport(id,note:nil,preferExplicit:preferExplicit)
                    }
                }
            }
        }
    }

    /// Перечитать плейлист из сервиса: тот же импорт по его ссылке — он обновит плейлист на месте.
    @objc private func syncImported() {
        guard let source = selectedPlaylist?.source else { return }
        runImport(source)
    }

    /// Перенос плейлиста в другой сервис. В Яндекс Музыку — её «Импортом» по списку треков;
    /// в Spotify и SoundCloud список копируется, а треки открываются поиском по одному.
    private func transferMenu(_ playlist: Monitor.Playlist) -> NSMenuItem? {
        guard !playlist.tracks.isEmpty else { return nil }
        let item = NSMenuItem(title: "Перенести в…", action: nil, keyEquivalent: "")
        item.image = NSImage(compatSymbol: "arrow.left.arrow.right", accessibilityDescription: nil)
        let sub = NSMenu()
        let own = playlist.service
        for service in MusicService.allCases where service != own {
            sub.addItem(menuItem(service.title, "music.note", #selector(menuTransfer(_:)), [playlist.id, service.rawValue]))
        }
        sub.addItem(.separator())
        sub.addItem(menuItem("Скопировать список треков", "doc.on.doc", #selector(menuCopyTrackList(_:)), playlist.id))
        item.submenu = sub
        return item
    }

    private func copyTrackList(_ playlist: Monitor.Playlist) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MusicImport.textList(playlist.tracks), forType: .string)
    }

    /// Название и описание: два поля в одном окошке.
    @objc private func menuEditPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        editPlaylistDialog(id, focusNote: false)
    }

    /// Щелчок по описанию под названием (или по «Добавить описание»).
    @objc private func heroNoteClicked() {
        guard !isStats else { return }
        editPlaylistDialog(selectedID, focusNote: true)
    }

    private func editPlaylistDialog(_ id: String, focusNote: Bool) {
        guard let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Плейлист"
        alert.informativeText = "Название и короткое описание. Описание видно под названием."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 92))
        let name = NSTextField(frame: NSRect(x: 0, y: 64, width: 320, height: 24))
        name.stringValue = playlist.name
        name.placeholderString = "Название"
        let note = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 56))
        note.stringValue = playlist.note ?? ""
        note.placeholderString = "Описание (необязательно)"
        note.cell?.wraps = true
        note.cell?.isScrollable = false
        box.addSubview(name)
        box.addSubview(note)
        alert.accessoryView = box
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = focusNote ? note : name
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Monitor.shared.editPlaylist(id, name: name.stringValue, note: note.stringValue)
        rebuild()
    }

    @objc private func menuCopyTrackList(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else { return }
        copyTrackList(playlist)
        Monitor.shared.toast("Список скопирован: \(trackCount(playlist.tracks.count))")
    }

    @objc private func menuTransfer(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let playlist = Monitor.shared.playlists.first(where: { $0.id == pair[0] }),
              let service = MusicService(rawValue: pair[1]) else { return }
        copyTrackList(playlist)
        let alert = NSAlert()
        alert.messageText = "Перенос «\(playlist.name)» в \(service.title)"
        if service.importPage != nil {
            alert.informativeText = "Список из \(trackCount(playlist.tracks.count)) уже скопирован. "
                + "Откроется «Импорт» \(service.fromTitle): вставьте список (⌘V), и она найдёт треки и соберёт плейлист."
            alert.addButton(withTitle: "Открыть импорт")
        } else {
            alert.informativeText = "Список из \(trackCount(playlist.tracks.count)) скопирован. \(service.title) "
                + "не принимает списки со стороны, поэтому Нора откроет поиск каждого трека по очереди, "
                + "добавляйте найденное в свой плейлист. Сразу открою первые 10."
            alert.addButton(withTitle: "Открыть поиск")
        }
        alert.addButton(withTitle: "Только скопировать")
        guard alert.runModal() == .alertFirstButtonReturn else {
            Monitor.shared.toast("Список скопирован")
            return
        }
        if let page = service.importPage {
            NSWorkspace.shared.open(page)
            return
        }
        for track in playlist.tracks.prefix(10) {
            if let url = service.searchURL(searchText(track)) { NSWorkspace.shared.open(url) }
        }
        if playlist.tracks.count > 10 {
            Monitor.shared.toast("Остальные ищите в меню трека «Найти в \(service.title)»")
        }
    }

    private func searchText(_ track: Monitor.PlaylistTrack) -> String {
        [track.artist ?? "", track.displayName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    @objc private func menuFindTrack(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let index = pair.first as? Int,
              let raw = pair.last as? String, let service = MusicService(rawValue: raw),
              let track = selectedTrack(index), let url = service.searchURL(searchText(track)) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Своя обложка

    /// Нажатие на обложку или кнопку «Обложка»: картинка, цвет или убрать картинку.
    @objc private func coverClicked() {
        guard !isStats, let playlist = selectedPlaylist else { return }
        let menu = NSMenu()
        menu.addItem(menuItem("Выбрать картинку…", "photo", #selector(menuCoverPlaylist(_:)), playlist.id))
        menu.addItem(menuItem("Цвет обложки…", "paintpalette", #selector(menuArtPlaylist(_:)), playlist.id))
        if playlist.artImage != nil {
            menu.addItem(.separator())
            menu.addItem(menuItem("Убрать картинку", "xmark.square", #selector(menuClearCover(_:)), playlist.id))
        }
        if let event = NSApp.currentEvent {
            NSMenu.popUpContextMenu(menu, with: event, for: heroCover)
        } else {
            menu.popUp(positioning: nil, at: .zero, in: heroCover)
        }
    }

    private func chooseCoverImage(for id: String) {
        guard let playlist = Monitor.shared.playlists.first(where: { $0.id == id }) else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.message = "Картинка для обложки «\(playlist.name)». Подойдёт любая, Нора обрежет её до квадрата"
        panel.prompt = "Поставить"
        guard panel.runModal() == .OK, let url = panel.url,
              let index = Monitor.shared.playlists.firstIndex(where: { $0.id == id }) else { return }
        Monitor.shared.toast(Monitor.shared.setPlaylistCover(imageAt: url, at: index))
        rebuild()
    }

    /// Картинку перетащили на плейлист — она становится обложкой.
    private func setCover(from url: URL) {
        guard !isStats, let index = selectedIndex else { return }
        Monitor.shared.toast(Monitor.shared.setPlaylistCover(imageAt: url, at: index))
        rebuild()
    }

    @objc private func menuRemovePlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        removePlaylist(id)
    }

    // MARK: Треки

    private func selectedTrack(_ index: Int) -> Monitor.PlaylistTrack? {
        guard let playlist = selectedPlaylist, playlist.tracks.indices.contains(index) else { return nil }
        return playlist.tracks[index]
    }

    @objc private func playTrackButton(_ sender: NSButton) {
        playSelectedPlaylist(from: sender.tag)
    }

    @objc private func likeTrackButton(_ sender: NSButton) {
        guard let track = selectedTrack(sender.tag) else { return }
        Monitor.shared.toast(Monitor.shared.setTrackLiked(path: track.path, !track.liked))
        rebuild()
    }

    @objc private func trackMoreButton(_ sender: NSButton) {
        guard let menu = trackMenu(sender.tag) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// Меню трека: кнопка «…» в строке и правый щелчок.
    private func trackMenu(_ index: Int) -> NSMenu? {
        guard let playlist = selectedPlaylist, playlist.tracks.indices.contains(index) else { return nil }
        let track = playlist.tracks[index]
        let menu = NSMenu()
        menu.addItem(menuItem("Играть", "play.fill", #selector(menuPlayTrack(_:)), index))
        menu.addItem(menuItem("Исполнитель","person.crop.circle",#selector(menuArtist(_:)),track))
        menu.addItem(menuItem("Альбом","opticaldisc",#selector(menuAlbum(_:)),track))
        menu.addItem(menuItem("Играть следующим", "text.line.first.and.arrowtriangle.forward",
                              #selector(menuPlayNext(_:)), index))
        menu.addItem(menuItem("В очередь", "text.append", #selector(menuAddToQueue(_:)), index))
        menu.addItem(menuItem("Волна по треку", "water.waves", #selector(menuWave(_:)), index))
        menu.addItem(.separator())
        menu.addItem(menuItem(track.liked ? "Убрать из «\(Monitor.likesPlaylistName)»" : "Нравится",
                              track.liked ? "heart.slash" : "heart",
                              #selector(menuLikeTrack(_:)), index))
        menu.addItem(menuItem(track.disliked ? "Снять «не нравится»" : "Не нравится",
                              "hand.thumbsdown", #selector(menuDislikeTrack(_:)), index))

        let others = Monitor.shared.playlists.enumerated().filter {
            $0.element.id != selectedID && $0.element.name != Monitor.likesPlaylistName
        }
        if !others.isEmpty {
            let addItem = NSMenuItem(title: "Добавить в плейлист", action: nil, keyEquivalent: "")
            addItem.image = NSImage(compatSymbol: "text.badge.plus", accessibilityDescription: nil)
            let sub = NSMenu()
            for other in others {
                let item = NSMenuItem(title: other.element.name,
                                      action: #selector(menuAddToPlaylist(_:)), keyEquivalent: "")
                item.target = self
                item.tag = other.offset
                item.representedObject = track.path
                sub.addItem(item)
            }
            addItem.submenu = sub
            menu.addItem(addItem)
        }
        if track.isRemote {
            if track.explicit == true {
                menu.addItem(NSMenuItem(title:"Explicit · отмечено сервисом",action:nil,keyEquivalent:""))
            } else if let other = track.alternate, other.matches(track.versionQuery) {
                let name = other.source == .apple ? "Открыть Explicit в Apple Music" :
                    track.preferOriginal == true ? "Выбрать версию Explicit" : "Вернуть исходную запись"
                menu.addItem(menuItem(name, "music.note", #selector(chooseEdition(_:)), track.path))
            } else {
                menu.addItem(menuItem("Найти версию Explicit…","magnifyingglass",#selector(findEdition(_:)),track.path))
            }
        }
        if track.isRemote, MusicImport.service(for:track.path) != .vk {
            menu.addItem(menuItem("Дата выхода", "calendar", #selector(menuReleaseDate(_:)), index))
        }
        let find = NSMenuItem(title: "Найти в…", action: nil, keyEquivalent: "")
        find.image = NSImage(compatSymbol: "magnifyingglass", accessibilityDescription: nil)
        let services = NSMenu()
        let own = MusicImport.service(for: track.path)
        for service in MusicService.allCases where service != own {
            services.addItem(menuItem(service.title, "magnifyingglass", #selector(menuFindTrack(_:)),
                                      [index, service.rawValue] as [Any]))
        }
        find.submenu = services
        menu.addItem(find)
        if !track.isRemote {
            menu.addItem(menuItem("Показать в Finder", "folder", #selector(menuRevealTrack(_:)), index))
        } else if let own {
            menu.addItem(menuItem("Открыть в \(own.inTitle)", "arrow.up.forward.app", #selector(openInService(_:)), index))
        }
        menu.addItem(.separator())
        menu.addItem(menuItem("Убрать из плейлиста", "minus.circle", #selector(menuRemoveTrack(_:)),
                              (playlist.id, index, track.path)))
        return menu
    }

    @objc private func chooseEdition(_ item: NSMenuItem) {
        guard let path = item.representedObject as? String, let track = Monitor.shared.track(at:path),
              let other = track.alternate, other.matches(track.versionQuery), let url = other.validatedLink else { return }
        if other.source == .apple { NSWorkspace.shared.open(url); return }
        Monitor.shared.chooseOriginal(path:path,preferred:track.preferOriginal != true)
        Monitor.shared.toast(track.preferOriginal == true ? "При следующем воспроизведении включу Explicit." : "Вернул исходную запись.")
        refreshWorkspace(Monitor.shared)
    }

    @objc private func findEdition(_ item: NSMenuItem) {
        guard let path = item.representedObject as? String, let track = Monitor.shared.track(at:path) else { return }
        let query = track.versionQuery
        guard query.searchable else { Monitor.shared.toast("Для точного сравнения нужны название, исполнитель и длительность."); return }
        let dialog = NSAlert()
        dialog.messageText = "Найти Explicit для «\(track.displayName)»?"
        dialog.informativeText = "Название и исполнитель уйдут в поиск Яндекс Музыки и, если нужно, Apple Music. Совпадение в Яндексе можно отменить через меню трека. Apple Music откроется только по вашему выбору."
        dialog.addButton(withTitle:"Найти")
        dialog.addButton(withTitle:"Отмена")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        explicitLookup?.cancel()
        let id = UUID()
        explicitID = id
        Monitor.shared.toast("Ищу версию Explicit…")
        explicitLookup = Task { [weak self] in
            do {
                let candidate = try await MusicCatalog.shared.resolve(query,apple:true)
                guard !Task.isCancelled, let self, self.explicitID == id, !AppLock.shared.isLocked else { return }
                guard let candidate, Monitor.shared.applyVersions([path:candidate],manually:true) > 0 else {
                    Monitor.shared.toast("Точное совпадение с пометкой Explicit не найдено.")
                    return
                }
                self.refreshWorkspace(Monitor.shared)
                let apple = candidate.source == .apple
                Monitor.shared.toast(apple ? "Ссылка на Explicit в Apple Music добавлена в меню трека." :
                    "Выбрана версия Explicit. Вернуться к исходной записи можно в меню трека.")
            } catch {
                if !Task.isCancelled && !AppLock.shared.isLocked { Monitor.shared.toast("Каталог недоступен. Исходная запись сохранена.") }
            }
        }
    }

    @objc private func menuPlayNext(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        Monitor.shared.toast(Monitor.shared.playNext(track.path))
    }

    @objc private func menuAddToQueue(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        Monitor.shared.toast(Monitor.shared.addToQueue(track.path))
    }

    @objc private func startWave() { Monitor.shared.toast(Monitor.shared.startWave()) }

    @objc private func menuWave(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        Monitor.shared.toast(Monitor.shared.startWave(from: track.path))
    }

    @objc private func showQueue(_ sender: NSButton) { QueuePopover.show(relativeTo: sender) }

    @objc private func showSleepTimer(_ sender: NSButton) { SleepTimerMenu.show(under: sender) }

    @objc private func menuArtist(_ item:NSMenuItem) {
        if let track = item.representedObject as? Monitor.PlaylistTrack { showPage(track,album:false) }
    }
    @objc private func menuAlbum(_ item:NSMenuItem) {
        if let track = item.representedObject as? Monitor.PlaylistTrack { showPage(track,album:true) }
    }
    @objc private func menuPlayTrack(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        playSelectedPlaylist(from: index)
    }

    @objc private func menuLikeTrack(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        Monitor.shared.toast(Monitor.shared.setTrackLiked(path: track.path, !track.liked))
        rebuild()
    }

    @objc private func menuDislikeTrack(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let playlist = selectedIndex else { return }
        Monitor.shared.toggleDisliked(playlist: playlist, track: index)
        rebuild()
    }

    @objc private func menuAddToPlaylist(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Monitor.shared.toast(Monitor.shared.addTrack(URL(fileURLWithPath: path), toPlaylist: sender.tag))
        rebuild()
    }

    @objc private func menuRevealTrack(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        let url = URL(fileURLWithPath: track.path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            Monitor.shared.toast("Файл не найден: \(url.lastPathComponent)")
        }
    }

    @objc private func menuRemoveTrack(_ sender: NSMenuItem) {
        let monitor = Monitor.shared
        guard let (id, index, path) = sender.representedObject as? (String, Int, String),
              let playlist = monitor.playlists.firstIndex(where: { $0.id == id }),
              monitor.playlists[playlist].tracks.indices.contains(index),
              monitor.playlists[playlist].tracks[index].path == path,
              monitor.removeTrack(fromPlaylist: playlist, trackIndex: index, undoable: true) else { return }
        rebuild()
    }

    // MARK: Плеер

    @objc private func togglePlay() {
        Monitor.shared.togglePlay()
        refresh(Monitor.shared)
    }

    @objc private func previous() {
        Monitor.shared.previousTrack()
        refresh(Monitor.shared)
    }

    @objc private func nextTrack() {
        Monitor.shared.nextTrack()
        refresh(Monitor.shared)
    }

    @objc private func seekChanged() {
        Monitor.shared.seek(to: progress.doubleValue)
    }

    @objc private func volumeChanged() {
        Monitor.shared.setMusicVolume(volume.doubleValue)
    }

    @objc private func toggleMusicMute() {
        let monitor = Monitor.shared
        monitor.setMusicMuted(!monitor.isMusicMuted)
        refresh(monitor)
    }

    @objc private func toggleMacMute() {
        let monitor = Monitor.shared
        if monitor.volume > 0.001 {
            lastMacVolume = monitor.volume
            _ = monitor.setVolume(0)
        } else {
            _ = monitor.setVolume(lastMacVolume)
        }
        refresh(monitor)
    }

    @objc private func cycleRepeat() {
        Monitor.shared.toast(Monitor.shared.cycleRepeat())
        refresh(Monitor.shared)
    }

    @objc private func toggleShuffle() {
        Monitor.shared.shuffleEnabled.toggle()
        Monitor.shared.toast(Monitor.shared.shuffleEnabled ? "Перемешивание включено"
                                                           : "Перемешивание выключено")
        refresh(Monitor.shared)
    }

    /// Сердечко в плеере: для файлов Норы — в «Мне нравится» и обратно.
    @objc private func dislikeCurrent() {
        Monitor.shared.toast(Monitor.shared.toggleCurrentDislike())
        refresh(Monitor.shared)
    }

    @objc private func likeCurrent() {
        guard let path = Monitor.shared.currentTrackPath, Monitor.shared.externalSource == nil else {
            Monitor.shared.toast(Monitor.shared.markCurrentLiked())
            return
        }
        Monitor.shared.toast(Monitor.shared.setTrackLiked(path: path, !Monitor.shared.isTrackLiked(path: path)))
        rebuild()
        refresh(Monitor.shared)
    }

    @objc private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            Monitor.shared.toast(Monitor.shared.playFile(at: url))
            self.refresh(Monitor.shared)
        }
    }

    /// Источники музыки — меню у кнопки с колонкой, как выбор устройства в сервисах.
    @objc private func showSources(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(menuItem("Открыть Music", "music.note", #selector(openMusic), nil))
        menu.addItem(menuItem("Открыть Spotify", "dot.radiowaves.left.and.right", #selector(openSpotify), nil))
        menu.addItem(menuItem("Открыть Яндекс Музыку", "music.note.list", #selector(openYandexMusic), nil))
        menu.addItem(.separator())
        // Вход в сервис — внутри Норы: тогда её плеер играет треки целиком, а не отрывком.
        for service in MusicService.allCases {
            menu.addItem(menuItem("Войти в \(service.title), чтобы треки играли целиком", "person.crop.circle",
                                  #selector(loginService(_:)), service.rawValue))
        }
        menu.addItem(.separator())
        menu.addItem(menuItem("Открыть файл…", "folder", #selector(openFile), nil))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func loginService(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let service = MusicService(rawValue: raw) else { return }
        ServicePlayer.shared.showLogin(service)
    }

    /// Дата выхода — у сервиса, откуда трек: показываем окошком (плашки в «Музыке» не всплывают).
    @objc private func menuReleaseDate(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let release = MusicImport.release(of: track.path)
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = track.displayName
                if let release {
                    alert.informativeText = "Вышел \(release.date)" + (release.album.map { "\nАльбом «\($0)»" } ?? "")
                } else {
                    alert.informativeText = "Сервис не сообщает дату выхода этого трека."
                }
                alert.addButton(withTitle: "Готово")
                alert.runModal()
            }
        }
    }

    @objc private func openInService(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, let track = selectedTrack(index) else { return }
        MusicImport.service(for: track.path)?.open(track.path)
    }

    @objc private func expandPlayer() {
        guard let host = window?.contentView else { return }
        NowPlayingExpanded.show(over: host) { [weak self] in self?.presentLyrics(.wide) }
    }

    @objc private func showLyrics() {
        presentLyrics(lyricMode == nil ? .side : nil)
    }

    @objc private func openMusic() {
        NSWorkspace.shared.open(URL(string: "music://")!)
    }

    @objc private func openSpotify() {
        NSWorkspace.shared.open(URL(string: "spotify://")!)
    }

    /// Яндекс Музыка: десктоп-клиент, если он стоит, иначе сайт.
    @objc private func openYandexMusic() {
        if let url = URL(string: "yandexmusic://"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(string: "https://music.yandex.ru/")!)
    }

    // MARK: Эквалайзер

    /// Эквалайзер: пресеты и пять полос. Действует на файлы, которые
    /// Нора проигрывает сама, — у Music и Spotify свои настройки звука.
    @objc private func openEqualizer() {
        if let panel = eqPanel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 330),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "Эквалайзер"
        panel.isReleasedWhenClosed = false
        panel.center()

        let content = NSStackView.vertical(spacing: 12, alignment: .leading)
        content.translatesAutoresizingMaskIntoConstraints = false
        guard let container = panel.contentView else { return }
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
        ])

        let toggle = NSButton(checkboxWithTitle: "Включить эквалайзер",
                              target: self, action: #selector(eqToggled(_:)))
        toggle.state = Monitor.shared.equalizerEnabled ? .on : .off
        content.addArrangedSubview(toggle)

        let presets = NSStackView.horizontal(spacing: 8)
        for (index, preset) in Monitor.equalizerPresets.enumerated() {
            let button = makePillButton(preset.0, symbol: "waveform", height: 24,
                                        target: self, action: #selector(eqPreset(_:)))
            button.tag = index
            presets.addArrangedSubview(button)
        }
        content.addArrangedSubview(presets)

        let gains = Monitor.shared.equalizerGains
        eqSliders.removeAll()
        eqLabels.removeAll()
        for band in 0..<LocalPlayer.bandNames.count {
            let row = NSStackView.horizontal(spacing: 10)
            let name = makeLabel(LocalPlayer.bandNames[band], font: Theme.text(11.5), color: Theme.textMuted)
            name.widthAnchor.constraint(equalToConstant: 70).isActive = true
            let slider = NSSlider(value: Double(gains.indices.contains(band) ? gains[band] : 0),
                                  minValue: -12, maxValue: 12,
                                  target: self, action: #selector(eqBandChanged(_:)))
            slider.tag = band
            slider.isContinuous = true
            let valueLabel = makeLabel("", font: Theme.digits(10.5), color: Theme.textDim)
            valueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
            valueLabel.stringValue = String(format: "%+.0f дБ", slider.doubleValue)
            eqSliders.append(slider)
            eqLabels.append(valueLabel)
            row.addArrangedSubview(name)
            row.addArrangedSubview(slider)
            row.addArrangedSubview(valueLabel)
            content.addArrangedSubview(row)
        }

        let note = makeLabel("Действует на треки, которые Нора играет сама (файлы). "
                             + "Music и Spotify регулируются своими настройками.",
                             font: Theme.text(10.5), color: Theme.textDim)
        note.maximumNumberOfLines = 2
        note.lineBreakMode = .byWordWrapping
        note.preferredMaxLayoutWidth = 320
        content.addArrangedSubview(note)

        eqPanel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func eqToggled(_ sender: NSButton) {
        Monitor.shared.equalizerEnabled = sender.state == .on
    }

    @objc private func eqPreset(_ sender: NSButton) {
        Monitor.shared.applyEqualizerPreset(sender.tag)
        let gains = Monitor.shared.equalizerGains
        for (index, slider) in eqSliders.enumerated() where gains.indices.contains(index) {
            slider.doubleValue = Double(gains[index])
            if eqLabels.indices.contains(index) {
                eqLabels[index].stringValue = String(format: "%+.0f дБ", slider.doubleValue)
            }
        }
    }

    @objc private func eqBandChanged(_ sender: NSSlider) {
        Monitor.shared.setEqualizerGain(band: sender.tag, value: Float(sender.doubleValue))
        if eqLabels.indices.contains(sender.tag) {
            eqLabels[sender.tag].stringValue = String(format: "%+.0f дБ", sender.doubleValue)
        }
    }
}

// MARK: - Детали экрана «Музыка»

/// Ряд карточек одной ширины, который не задаёт ширину экрана: лишние справа прячутся.
private final class FittingRow: NSView {
    private let stack = NSStackView.horizontal(spacing: 0)
    private let itemWidth: CGFloat
    private let spacing: CGFloat

    init(itemWidth: CGFloat, spacing: CGFloat) {
        self.itemWidth = itemWidth
        self.spacing = spacing
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.spacing = spacing
        stack.alignment = .top
        stack.detachesHiddenViews = true
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private var items: [NSView] = []

    func add(_ view: NSView) {
        items.append(view)
        stack.addArrangedSubview(view)
    }

    override func layout() {
        let fits = max(1, Int((bounds.width + spacing) / (itemWidth + spacing)))
        for (index, view) in items.enumerated() where view.isHidden != (index >= fits) {
            view.isHidden = index >= fits
        }
        super.layout()
    }
}

enum MusicScreenPaging {
    static let albumPage = 9
    static let libraryPage = 12
    /// Сколько строк строить при открытии плейлиста: первая порция маленькая,
    /// чтобы раздел «Музыка» открывался сразу, без заминки на больших плейлистах.
    static let firstPage = 12
    /// Сколько строк треков достраивать по кнопке «Показать ещё».
    static let page = 30
}

private func musicTime(_ seconds: Double) -> String {
    let v = max(0, Int(seconds))
    return String(format: "%d:%02d", v / 60, v % 60)
}

/// Создаём только видимые строки и небольшой запас вокруг них.
/// Высота документа и положение кнопки следующей страницы сохраняются.
private final class MusicTrackWindow: NSView {
    private let pitch = max(40, DesignSystem.workspaceTarget, (26 * ButtonSize.scale).rounded()) + 14
    private var count = 0
    private(set) var rows: [Int: MusicTrackRow] = [:]
    private var makeRow: ((Int) -> MusicTrackRow?)?
    private weak var clip: NSClipView?
    private lazy var extent = heightAnchor.constraint(equalToConstant: 0)
    override var isFlipped: Bool { true }

    func bind(to clip: NSClipView, makeRow: @escaping (Int) -> MusicTrackRow?) {
        self.clip = clip
        self.makeRow = makeRow
        translatesAutoresizingMaskIntoConstraints = false
        extent.isActive = true
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll),
                                               name: NSView.boundsDidChangeNotification, object: clip)
    }

    @objc private func didScroll() { needsLayout = true }

    func reload() {
        for row in rows.values { row.removeFromSuperview() }
        rows.removeAll(keepingCapacity: true)
        show(0)
    }

    func show(_ count: Int) {
        self.count = count
        extent.constant = max(0, CGFloat(count) * pitch - 2)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard count > 0, let clip, bounds.width > 0, clip.bounds.height > 0 else { return }
        let viewport = convert(clip.bounds, from: clip)
        let first = min(count, max(0, Int(floor(viewport.minY / pitch)) - 2))
        let end = min(count, max(first, Int(ceil(viewport.maxY / pitch)) + 2))
        let range = first..<end
        for (index, row) in rows where !range.contains(index) {
            row.removeFromSuperview()
            rows.removeValue(forKey: index)
        }
        for index in range {
            let rect = NSRect(x: 0, y: CGFloat(index) * pitch, width: bounds.width, height: pitch - 2)
            if let row = rows[index] {
                if row.frame != rect { row.frame = rect }
            } else if let row = makeRow?(index) {
                row.translatesAutoresizingMaskIntoConstraints = true
                row.frame = rect
                rows[index] = row
                addSubview(row)
            }
        }
    }
}

/// Строка трека: номер (под курсором — кнопка «играть», у играющего — значок
/// звука), обложка, название с исполнителем, сердечко, длительность и «…».
private final class MusicTrackRow: HoverRowView {

    let path: String
    private let liked: Bool
    private let number: NSTextField
    private let playButton: NSButton
    private let nowIcon = makeSymbol("speaker.wave.2.fill", size: 10, color: Instrument.amber)
    private let titleLabel: NSTextField
    private let titleColor: NSColor
    private let likeButton: NSButton
    private let moreButton: NSButton
    private var isCurrent = false
    private var isPlayingNow = false
    /// Щелчок по строке мимо обложки, названия и исполнителя — включить трек.
    var onPlay: (() -> Void)?
    private let coverView: NSView
    private var artistLabel: NSTextField?

    init(number value: Int, track: Monitor.PlaylistTrack, cover: NSView, tag: Int,
         target: AnyObject, play: Selector, like: Selector, more: Selector) {
        path = track.path
        liked = track.liked
        number = makeLabel("\(value)", font: Theme.digits(11.5), color: Instrument.inkFaint, align: .center)
        playButton = makeCircleButton("play.fill", diameter: 26, title: "Играть", tint: Instrument.ink,
                                      style: .ghost, target: target, action: play)
        titleColor = track.disliked ? Instrument.inkFaint : Instrument.ink
        titleLabel = makeLabel(track.displayName, font: Theme.text(14, .medium), color: titleColor)
        likeButton = makeCircleButton(track.liked ? "heart.fill" : "heart", diameter: 26,
                                      title: track.liked ? "Убрать из «\(Monitor.likesPlaylistName)»" : "Нравится",
                                      tint: track.liked ? MusicStyle.accent : MusicStyle.secondary,
                                      style: .ghost, target: target, action: like)
        moreButton = makeCircleButton("ellipsis", diameter: 26, title: "Ещё", tint: Instrument.inkDim,
                                      style: .ghost, target: target, action: more)
        coverView = cover
        super.init()
        playButton.tag = tag
        likeButton.tag = tag
        moreButton.tag = tag

        let indexCell = NSView()
        indexCell.translatesAutoresizingMaskIntoConstraints = false
        for view in [number, playButton, nowIcon] as [NSView] {
            indexCell.addSubview(view)
            view.centerXAnchor.constraint(equalTo: indexCell.centerXAnchor).isActive = true
            view.centerYAnchor.constraint(equalTo: indexCell.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            indexCell.widthAnchor.constraint(equalToConstant: 28),
            indexCell.heightAnchor.constraint(equalToConstant: 28),
            number.widthAnchor.constraint(equalToConstant: 28),
        ])

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let artist = makeLabel(track.artist.flatMap { $0.isEmpty ? nil : $0 } ?? "Неизвестный исполнитель",
                               font: Theme.text(11.5), color: Instrument.inkFaint)
        artist.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artistLabel = artist
        let route = MusicRoute(target:nil,action:nil)
        route.track = track
        route.target = route
        route.action = #selector(MusicRoute.openPage)
        artist.addGestureRecognizer(route)
        let info = NSStackView.vertical(spacing: 2, alignment: .leading)
        info.addArrangedSubview(titleLabel)
        if track.explicit == true || track.explicitPlayback != nil {
            let artistRow = NSStackView.horizontal(spacing:4)
            let badge = makeLabel("E",font:.systemFont(ofSize:9,weight:.heavy),color:MusicStyle.background,align:.center)
            badge.wantsLayer = true
            badge.layer?.backgroundColor = MusicStyle.secondary.cgColor
            badge.layer?.cornerRadius = 2
            badge.widthAnchor.constraint(equalToConstant:13).isActive = true
            badge.heightAnchor.constraint(equalToConstant:13).isActive = true
            badge.toolTip = track.explicit == true ? "Explicit по данным сервиса" : "Выбрана версия Explicit в Яндекс Музыке"
            badge.setAccessibilityLabel(badge.toolTip)
            artistRow.addArrangedSubview(badge)
            artistRow.addArrangedSubview(artist)
            info.addArrangedSubview(artistRow)
        } else { info.addArrangedSubview(artist) }
        info.setContentHuggingPriority(.defaultLow, for: .horizontal)
        info.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let duration = makeLabel(track.duration.map(musicTime) ?? "—", font: Theme.digits(11),
                                 color: Instrument.inkFaint, align: .right)
        duration.widthAnchor.constraint(equalToConstant: 46).isActive = true

        let line = NSStackView.horizontal(spacing: 12)
        line.alignment = .centerY
        for view in [indexCell, cover, info, likeButton, duration, moreButton] {
            line.addArrangedSubview(view)
        }
        addSubview(line)
        line.pin(to: self, insets: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
        if track.disliked {
            cover.alphaValue = 0.5
            info.alphaValue = 0.6
        }
        updateCells()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Обложка, название и исполнитель — выделяют строку (как раньше); всё остальное место — включает трек.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let keep = [coverView, titleLabel, artistLabel].compactMap { $0 }.contains { view in
            view.convert(view.bounds, to: self).insetBy(dx: -2, dy: -2).contains(point)
        }
        if event.clickCount == 1, !keep, let onPlay {
            onPlay()
            return
        }
        super.mouseDown(with: event)
    }

    func setCurrent(_ current: Bool, playing: Bool) {
        guard current != isCurrent || playing != isPlayingNow else { return }
        isCurrent = current
        isPlayingNow = playing
        titleLabel.textColor = current ? Instrument.amber : titleColor
        number.textColor = current ? Instrument.amber : Instrument.inkFaint
        updateCells()
    }

    override func hoverChanged() { updateCells() }

    /// Кнопки показываем через прозрачность: скрытые виды выпадали бы
    /// из строки, и колонки «прыгали» под курсором.
    private func updateCells() {
        let showSpeaker = isCurrent && isPlayingNow && !hovering
        number.isHidden = hovering || showSpeaker
        playButton.isHidden = !hovering
        nowIcon.isHidden = !showSpeaker
        likeButton.alphaValue = (liked || hovering) ? 1 : 0
        moreButton.alphaValue = hovering ? 1 : 0
    }
}

/// Панель плейлиста, в которую можно перетащить звуковые файлы.
private final class MusicDropPanel: NSView {

    var onDrop: (([URL]) -> Void)?
    /// Картинку, брошенную на плейлист, ставим обложкой.
    var onDropImage: ((URL) -> Void)?
    /// Ссылку на плейлист Яндекс Музыки, Spotify или SoundCloud — импортируем.
    var onDropLink: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        registerForDraggedTypes([.fileURL, .URL, .string])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func audioURLs(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audio) ?? false }
    }

    private func imageURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.first { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) ?? false }
    }

    /// Ссылка музыкального сервиса из перетаскивания (из браузера или как текст).
    private func musicLink(_ info: NSDraggingInfo) -> String? {
        let board = info.draggingPasteboard
        let candidates = (board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.absoluteString)
            + [board.string(forType: .string)].compactMap { $0 }
        return candidates.first { MusicImport.service(for: $0) != nil }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = !audioURLs(sender).isEmpty || (onDropImage != nil && imageURL(sender) != nil)
            || (onDropLink != nil && musicLink(sender) != nil)
        setDropHighlight(ok)
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { setDropHighlight(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setDropHighlight(false)
        let urls = audioURLs(sender)
        if urls.isEmpty, let link = musicLink(sender), let onDropLink {
            onDropLink(link)
            return true
        }
        if urls.isEmpty, let image = imageURL(sender), let onDropImage {
            onDropImage(image)
            return true
        }
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func setDropHighlight(_ on: Bool) {
        layer?.borderWidth = on ? 2 : 1
        layer?.borderColor = (on ? Theme.accent : Theme.hairline).cgColor
    }
}

/// Столбчатый график прослушивания: высота — время, текущий день/месяц ярче.
private final class ListeningChartView: NSView, NSViewToolTipOwner {

    private let bars: [ListeningBar]
    private let tint: NSColor

    init(bars: [ListeningBar], tint: NSColor) {
        self.bars = bars
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override var isFlipped: Bool { true }

    private let labelHeight: CGFloat = 16
    private let valueHeight: CGFloat = 16
    private var slot: CGFloat { bounds.width / CGFloat(max(bars.count, 1)) }
    private var chartTop: CGFloat { valueHeight + 4 }
    private var chartBottom: CGFloat { bounds.height - labelHeight - 6 }

    override func layout() {
        super.layout()
        removeAllToolTips()
        for index in bars.indices {
            addToolTip(NSRect(x: slot * CGFloat(index), y: 0, width: slot, height: bounds.height),
                       owner: self, userData: nil)
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
              point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let index = min(bars.count - 1, max(0, Int(point.x / max(slot, 1))))
        guard bars.indices.contains(index) else { return "" }
        let bar = bars[index]
        return bar.label + ": " + (bar.seconds < 60 ? "без музыки" : ListeningStats.duration(bar.seconds))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !bars.isEmpty else { return }
        let peak = max(bars.map { $0.seconds }.max() ?? 0, 60)
        let height = chartBottom - chartTop
        let barWidth = min(slot * 0.62, 34)
        // Подписи у каждого столбика, если их немного; у месяца — через четыре дня.
        let labelEvery = bars.count > 14 ? 5 : 1
        let showValues = bars.count <= 14

        Theme.hairline.setFill()
        NSRect(x: 0, y: chartBottom, width: bounds.width, height: 1).fill()

        let labelStyle = NSMutableParagraphStyle()
        labelStyle.alignment = .center
        for (index, bar) in bars.enumerated() {
            let x = slot * CGFloat(index) + (slot - barWidth) / 2
            if bar.seconds >= 60 {
                let barHeight = max(4, height * CGFloat(bar.seconds / peak))
                let rect = NSRect(x: x, y: chartBottom - barHeight, width: barWidth, height: barHeight)
                (bar.isCurrent ? tint : tint.withAlphaComponent(0.5)).setFill()
                NSBezierPath(roundedRect: rect, xRadius: min(5, barWidth / 2), yRadius: min(5, barWidth / 2)).fill()
                if showValues {
                    let value = ListeningStats.shortDuration(bar.seconds) as NSString
                    value.draw(in: NSRect(x: slot * CGFloat(index), y: rect.minY - valueHeight - 2,
                                          width: slot, height: valueHeight),
                               withAttributes: [.font: Theme.text(10, .medium),
                                                .foregroundColor: Theme.textDim,
                                                .paragraphStyle: labelStyle])
                }
            }
            let fromEnd = bars.count - 1 - index
            guard bar.isCurrent || fromEnd % labelEvery == 0 else { continue }
            (bar.label as NSString).draw(in: NSRect(x: slot * CGFloat(index) - 6, y: chartBottom + 5,
                                                    width: slot + 12, height: labelHeight),
                                         withAttributes: [.font: Theme.text(10.5, bar.isCurrent ? .bold : .regular),
                                                          .foregroundColor: bar.isCurrent ? Theme.text : Theme.textMuted,
                                                          .paragraphStyle: labelStyle])
        }
    }
}

/// Обложка трека из сети: пока грузится — цветная плитка, потом картинка.
private final class RemoteCoverView: NSView {

    private let imageLayer = CALayer()

    init(radius: CGFloat, fallback: NSColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = fallback.withAlphaComponent(0.5).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func load(_ link: String) {
        MusicArtwork.shared.remote(link) { [weak self] image in
            self?.imageLayer.contents = image
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }
}

extension Notification.Name {
    /// Открыть эквалайзер «Музыки» — из настроек.
    static let noraOpenEqualizer = Notification.Name("noraOpenEqualizer")
}

private extension String { var nonEmptyMusic:String? { isEmpty ? nil : self } }

enum MusicPage {
    typealias Track = Monitor.PlaylistTrack
    static let open = Notification.Name("NoraMusicPage")
    static func show(_ track:Track, album:Bool = false) {
        NotificationCenter.default.post(name:open,object:track,userInfo:["album":album])
    }
    static func button(_ track:Track) -> NSButton {
        ClosureButton(symbol:"person.crop.circle",tip:"Исполнитель и альбом") { show(track) }
    }
}

extension PlayerScreen {
    @objc private func pageRequest(_ note:Notification) {
        guard window != nil, !isHiddenOrHasHiddenAncestor, let track = note.object as? Monitor.PlaylistTrack else { return }
        showPage(track,album:note.userInfo?["album"] as? Bool ?? false)
    }
    @objc private func currentPage(_ sender:NSClickGestureRecognizer) {
        let m = Monitor.shared
        guard let path = m.currentTrackPath, let track = m.track(at:path) else { return }
        showPage(track,album:sender.view === barTitle)
    }
    private func pageBack() {
        _ = pageTrail.popLast()
        guard let previous = pageTrail.popLast() else { closePage(); return }
        showPage(previous.0,album:previous.1)
    }
    private func showPage(_ seed:Monitor.PlaylistTrack,album:Bool) {
        pageTrail.append((seed,album))
        if pageTrail.count > 40 { pageTrail.removeFirst() }
        musicDesk.previous.isEnabled = true
        let m = Monitor.shared
        let tracks = MusicImportPlan.page(seed,album:album,library:m.playlists)
        let artist = seed.artist?.trimmingCharacters(in:.whitespacesAndNewlines).nonEmptyMusic ?? "Исполнитель неизвестен"
        let title = album ? (seed.album?.trimmingCharacters(in:.whitespacesAndNewlines).nonEmptyMusic ?? "Альбом не указан") : artist
        detailPage?.removeFromSuperview()
        let content = NSStackView.vertical(spacing:12,alignment:.leading)
        let (scroll,_) = makePanelScroll(content,insets:.init(top:14,left:14,bottom:14,right:14))
        workspace.subviews.forEach { $0.isHidden = true }
        workspace.addSubview(scroll)
        scroll.pin(to:workspace)
        detailPage = scroll
        func action(_ name:String,_ run:@escaping ()->Void) -> InstrumentButton {
            let button = InstrumentButton(name)
            button.onTap = run
            return button
        }
        let crumbs = NSStackView.horizontal(spacing:8)
        let back = action("Назад") { [weak self] in self?.pageBack() }
        back.keyEquivalent = "["
        back.keyEquivalentModifierMask = .command
        back.toolTip = "Назад (⌘[)"
        crumbs.addArrangedSubview(back)
        let crumb = makeLabel(album ? "Музыка  ›  \(artist)  ›  Альбом" : "Музыка  ›  Исполнитель",font:Theme.text(12))
        crumb.lineBreakMode = .byTruncatingTail
        crumbs.addArrangedSubview(crumb)
        content.addArrangedSubview(crumbs)
        let heading = makeLabel(title,font:Theme.text(22,.bold))
        heading.lineBreakMode = .byTruncatingTail
        content.addArrangedSubview(heading)
        for v in [crumbs,heading] as [NSView] { v.widthAnchor.constraint(lessThanOrEqualTo:content.widthAnchor).isActive = true }
        func play(_ items:[Monitor.PlaylistTrack]) {
            guard !AppLock.shared.isLocked else { return }
            m.toast(m.playMusicPage(items,name:title))
        }
        if artist == "Исполнитель неизвестен" || title == "Альбом не указан" {
            content.addArrangedSubview(makeLabel("Нет полных данных. Показана выбранная запись.",font:Theme.text(12)))
        }
        let controls = NSStackView.horizontal(spacing:8)
        controls.addArrangedSubview(action("Играть всё") { play(tracks) })
        if album {
            controls.addArrangedSubview(action("Перемешать") { play(tracks.shuffled()) })
            controls.addArrangedSubview(ClosureButton(symbol:"doc.on.doc",tip:"Копировать список") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(MusicImport.textList(tracks),forType:.string)
                m.toast("Список скопирован")
            })
            controls.addArrangedSubview(ClosureButton(symbol:"plus",tip:"Добавить альбом в плейлист…") { [weak self] in
                guard !AppLock.shared.isLocked else { return }
                let choices = m.playlists.filter { !$0.isImported }
                let picker = NSPopUpButton(frame:NSRect(x:0,y:0,width:280,height:28))
                picker.addItem(withTitle:"Новый плейлист")
                for list in choices { picker.menu?.addItem(withTitle:list.name,action:nil,keyEquivalent:"") }
                let dialog = NSAlert()
                dialog.messageText = "Добавить альбом в плейлист"
                dialog.informativeText = "Повторяющиеся треки будут пропущены."
                dialog.accessoryView = picker
                dialog.addButton(withTitle:"Добавить")
                dialog.addButton(withTitle:"Отмена")
                guard dialog.runModal() == .alertFirstButtonReturn, !AppLock.shared.isLocked else { return }
                let index = picker.indexOfSelectedItem - 1
                if choices.indices.contains(index) {
                    m.toast(m.appendAlbum(tracks,to:choices[index].id))
                } else if index == -1 {
                    self?.didImport(m.importMatched(tracks),note:nil,preferExplicit:false)
                }
            })
        } else {
            controls.addArrangedSubview(action("Радио") { m.toast(m.startWave(from:seed.path)) })
            let paths = Set(tracks.map(\.path))
            let related = m.playlists.filter { $0.tracks.contains { paths.contains($0.path) } }
                .flatMap(\.tracks).first { $0.artist != nil && !paths.contains($0.path) && !$0.disliked }
            controls.addArrangedSubview(action("Похожие") { [weak self] in
                guard let related else { m.toast("В общих плейлистах пока нет других исполнителей"); return }
                self?.showPage(related,album:false)
            })
        }
        content.addArrangedSubview(controls)
        if !album {
            var names = Set<String>()
            for item in tracks where names.insert(item.album ?? "").inserted {
                content.addArrangedSubview(action(item.album ?? "Альбом не указан") { [weak self] in self?.showPage(item,album:true) })
            }
        }
        content.addArrangedSubview(makeLabel("Треки · \(tracks.count)",font:Theme.text(14,.semibold)))
        let rows = MusicViewport(pitch:46)
        content.addArrangedSubview(rows)
        rows.fit(content)
        rows.update(tracks.count,key:{ [tracks[$0].path] }) { i in
            let row = NSStackView.horizontal(spacing:8)
            row.addArrangedSubview(ClosureButton(symbol:"play.fill",tip:"Слушать с этой записи") { play(Array(tracks[i...])) })
            let label = makeLabel(tracks[i].displayName,font:Theme.text(13))
            label.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(label)
            row.addArrangedSubview(NSView())
            return row
        }
    }
}


private final class MusicRoute:NSClickGestureRecognizer {
    var track:Monitor.PlaylistTrack?
    @objc func openPage() { if let track { MusicPage.show(track) } }
}
