import AppKit
import Foundation

// MARK: - Проверки предпросмотра

/// Прогон интерфейса в сборке-предпросмотре: разделы, вёрстка, контраст.
@MainActor
extension DeveloperPreview {
    static func smokeTest(bundle: Bundle, sectionIDs: [Int]) -> Bool {
        let expected = Set(NoraWindowController.screenMakers.indices)
        guard bundle.object(forInfoDictionaryKey: "NoraDeveloperPreview") as? Bool == true,
              bundle.bundleIdentifier == "ru.nora.desktop.developer-preview",
              bundle.object(forInfoDictionaryKey: "NoraUpdateKey") == nil,
              Set(sectionIDs) == expected, sectionIDs.count == expected.count else {
            print("FAIL: preview bundle or missing navigation section")
            return false
        }

        var history = SectionHistory()
        history.visit(.init(screen: 9, settingsTab: nil))
        history.visit(.init(screen: 1, settingsTab: nil))
        guard history.goBack()?.screen == 9, !history.canGoBack else {
            print("FAIL: navigation history")
            return false
        }

        let widgets = [(value: "focus", span: 3), (value: "weather", span: 1),
                       (value: "notes", span: 2), (value: "system", span: 1)]
        for width in [CGFloat(740), 1240] {
            let columns = WorkspaceLayout.widgetColumns(for: width)
            let rows = WorkspaceLayout.packWidgets(widgets, columns: columns)
            guard rows.flatMap({ $0.map(\.value) }) == widgets.map(\.value),
                  rows.allSatisfy({ $0.reduce(0, { $0 + $1.span }) <= columns }),
                  rows.first?.first?.span == columns else {
                print("FAIL: widget packing at \(width) pt")
                return false
            }
        }

        guard WorkspaceLayout.widgetOrigin(desired: -240, widgetWidth: 920, gridWidth: 920) == 0,
              WorkspaceLayout.widgetOrigin(desired: 700, widgetWidth: 350, gridWidth: 920) == 570 else {
            print("FAIL: widget resize would leave the grid")
            return false
        }

        do {
            let scene = try AvatarCode.parse(AvatarCode.example)
            guard AvatarCode.render(scene) != nil else {
                print("FAIL: avatar render")
                return false
            }
        } catch {
            print("FAIL: avatar scene")
            return false
        }
        guard chatArchiveBackupRecoveryCheck() else {
            print("FAIL: chat archive compatibility or backup recovery")
            return false
        }
        print("PASS: existing and legacy chat archives, backup recovery")
        print("PASS: isolated preview bundle, navigation, Back history, wide/compact widget packing, avatar rendering")
        return true
    }

    static func instrumentAccessibilityTest() -> Bool {
        let checkbox = InstrumentCheck(title: "Проверка отметки")
        checkbox.frame = NSRect(x: 0, y: 0, width: DesignSystem.minimumTarget, height: DesignSystem.minimumTarget)
        var toggles = 0
        checkbox.onTap = { toggles += 1 }
        let link = InstrumentLink("×")
        link.toolTip = "Удалить"
        var activations = 0
        link.onTap = { activations += 1 }
        let toggle = InstrumentToggle(on: true, title: "Повторять каждый день")
        var toggledValue: Bool?
        toggle.onToggle = { toggledValue = $0 }
        guard toggle.acceptsFirstResponder, toggle.accessibilityRole() == .checkBox,
              toggle.accessibilityLabel() == "Повторять каждый день",
              (toggle.accessibilityValue() as? NSNumber)?.boolValue == true,
              toggle.accessibilityPerformPress(), toggledValue == false,
              (toggle.accessibilityValue() as? NSNumber)?.boolValue == false,
              checkbox.isAccessibilityElement(), checkbox.accessibilityRole() == .checkBox,
              checkbox.accessibilityLabel() == "Проверка отметки",
              (checkbox.accessibilityValue() as? NSNumber)?.boolValue == false,
              checkbox.acceptsFirstResponder, checkbox.accessibilityPerformPress(), toggles == 1,
              (checkbox.accessibilityValue() as? NSNumber)?.boolValue == true,
              link.isAccessibilityElement(), link.accessibilityRole() == .button,
              link.accessibilityLabel() == "Удалить",
              link.acceptsFirstResponder, link.accessibilityPerformPress(), activations == 1 else {
            return false
        }
        print("PASS: list and alarm controls expose named AppKit actions and checked state")
        return true
    }

    static func iconAuditTest() -> Bool {
        let symbols = Set(WorkspaceNavigation.sections.map(\.symbol) + SidebarStyle.symbols + ["app.badge.plus"])
        guard symbols.allSatisfy({ symbol in
            SymbolCompat.resolve(symbol) != "circle.dashed" && NSImage(compatSymbol: symbol, accessibilityDescription: nil) != nil
        }) else { return false }
        for key in ["cobalt", "raspberry", "jade", "violet"] {
            let palette = AppIcons.palette(key)
            let contrast = (Theme.luminance(palette.mark) + 0.05) / (Theme.luminance(palette.background) + 0.05)
            guard palette.key == key, contrast >= 3 else { return false }
        }
        return true
    }

    @MainActor
    static func contentSearchTest() -> Bool {
        _ = NSApplication.shared
        guard NotesScreen.contentSearchCheck() else { print("FAIL: note search"); return false }
        guard AssistantScreen.contentSearchCheck() else { print("FAIL: chat search"); return false }
        print("PASS: search in notes and archived chat, excludes trash, opens exact note or message")
        return paletteSearchTest() && telegramWindowRequestCheck() && updaterCheck() && computerWindowFocusCheck()
    }

    static func avatarNightGazeCheck() -> Bool {
        let sleeps = PetWindowController.usesSleepingPose
        guard !sleeps(true, false, 0), !sleeps(true, false, 7.99), sleeps(true, false, 8),
              !sleeps(false, false, 60), !sleeps(true, true, 60) else {
            print("FAIL: cursor movement must wake the avatar at night")
            return false
        }
        print("PASS: cursor movement wakes the avatar at night and idle sleep resumes")
        return true
    }

    private static func computerWindowFocusCheck() -> Bool {
        let target = CGRect(x: 100, y: 120, width: 680, height: 480)
        func canType(_ focused: CGRect, role: String = "AXTextField", subrole: String? = nil,
                     fieldInWindow: Bool = true, matches: Int = 1) -> Bool {
            ComputerUseSession.canType(role: role, subrole: subrole, focusedBounds: focused, targetBounds: target,
                                       fieldInFocusedWindow: fieldInWindow, matchingWindows: matches)
        }
        let otherWindow = target.offsetBy(dx: 72, dy: 28)
        guard canType(target.offsetBy(dx: 1, dy: 0)), !canType(otherWindow),
              !canType(target, fieldInWindow: false), !canType(target, matches: 2),
              !canType(target, role: "AXButton"), !canType(target, subrole: "AXSecureTextField") else {
            print("FAIL: Computer Use keyboard focus must belong to the selected window")
            return false
        }
        print("PASS: Computer Use rejects keyboard focus in another or ambiguous window and secure fields")
        return true
    }

    static func updaterCheck() -> Bool {
        func manifest(_ version: String, _ file: String) -> Data {
            (try? JSONSerialization.data(withJSONObject: [
                "version": version, "file": file, "size": 1, "signature": "test"
            ])) ?? Data()
        }
        guard Updater.decodeManifest(manifest("0.8.8", "Nora Desktop 0.8.8.dmg")) != nil,
              Updater.decodeManifest(manifest("0.8.8", "../Nora Desktop 0.8.8.dmg")) == nil,
              Updater.decodeManifest(manifest("0.8.latest", "Nora Desktop 0.8.latest.dmg")) == nil else { return false }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nora-updater-test-" + UUID().uuidString)
        let target = directory.appendingPathComponent("Nora Desktop $(draft).app", isDirectory: true)
        let staging = directory.appendingPathComponent("candidate", isDirectory: true)
        let incoming = staging.appendingPathComponent("new.app", isDirectory: true)
        let work = directory.appendingPathComponent("work", isDirectory: true)
        let script = directory.appendingPathComponent("install.sh")
        let marker = target.appendingPathComponent("version.txt")
        let done = URL(fileURLWithPath: work.path + ".done")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: directory) }
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            try "old".write(to: marker, atomically: true, encoding: .utf8)
            try Updater.installScript.write(to: script, atomically: true, encoding: .utf8)

            func install() throws -> Int32 {
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [script.path, "2147483647", staging.path, target.path, work.path, "test"]
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            }

            guard try install() != 0, try String(contentsOf: marker, encoding: .utf8) == "old",
                  !fm.fileExists(atPath: done.path) else { return false }
            try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
            try "new".write(to: incoming.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
            guard try install() == 0, try String(contentsOf: marker, encoding: .utf8) == "new",
                  fm.fileExists(atPath: done.path), !fm.fileExists(atPath: staging.path) else { return false }
            print("PASS: updater validates manifest and keeps the installed app if staged copy is absent")
            return true
        } catch {
            print("FAIL: updater fixture: \(error)")
            return false
        }
    }

    private static func telegramWindowRequestCheck() -> Bool {
        defer { QuickNora.cancelTelegramWindowRequest() }
        var paired = true
        guard let request = TelegramWindowRequest("Покажи окно"),
              QuickNora.queueTelegramWindowRequest(request, isPaired: { paired }),
              QuickNora.telegramWindowRequest?.id == request.id,
              !QuickNora.queueTelegramWindowRequest(request, isPaired: { true }),
              !QuickNora.consumeTelegramWindowRequest(UUID()) else { return false }
        paired = false
        guard QuickNora.telegramWindowRequest == nil,
              QuickNora.queueTelegramWindowRequest(request, isPaired: { true }),
              QuickNora.consumeTelegramWindowRequest(request.id),
              !QuickNora.consumeTelegramWindowRequest(request.id) else { return false }
        print("PASS: Telegram window requests require a current pairing and are consumed once")
        return true
    }

    @MainActor
    private static func paletteSearchTest() -> Bool {
        guard let timer = SearchHit.quickPhrase("таймер 10 минут", scope: .all),
              let reminder = SearchHit.quickPhrase("напомни завтра в 9", scope: .commands),
              SearchHit.quickPhrase("таймер 10 минут", scope: .files) == nil,
              SearchHit.quickPhrase("таймер 10 минут", scope: .applications) == nil,
              reminder.symbol == "bell", timer.symbol == "timer" else { return false }
        let panel = SearchResultsPanel()
        var picked: String?
        panel.onPick = { picked = $0.identity }
        for item in [timer, reminder] {
            panel.show([item], query: item.title, scope: .all, searchingFiles: false)
            panel.pickSelected()
            guard picked == item.identity else { return false }
        }
        print("PASS: quick phrase panel, selection and search scopes")
        guard HomeConnection.validate("http://127.0.0.1:8100") != nil,
              HomeConnection.validate("http://nora.local") == nil,
              HomeLight.valid("light.desk"), !HomeLight.valid("lock.front") else { return false }
        guard HomeScreen.check() else { return false }
        print("PASS: mini_Nora endpoint, light scope and home panel state")
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent("nora-palette-" + UUID().uuidString, isDirectory: true)
        let files = home.appendingPathComponent("Documents/Пробы")
        defer { try? manager.removeItem(at: home) }
        do {
            try manager.createDirectory(at: files, withIntermediateDirectories: true)
            try manager.createDirectory(at: home.appendingPathComponent("Library"), withIntermediateDirectories: true)
            for path in ["Documents/Пробы/Смета [1].pdf", "Documents/Смета.xlsx", "Documents/.Смета",
                         "Library/Смета.txt", "DesktopTarget"] {
                try Data().write(to: home.appendingPathComponent(path))
            }
            try manager.createSymbolicLink(at: home.appendingPathComponent("Desktop"),
                                           withDestinationURL: home.appendingPathComponent("Library"))
        } catch {
            print("FAIL: palette search fixture: \(error)")
            return false
        }

        let hits = PaletteSearch.files(matching: "смета", in: home) { false }
        guard hits.count == 2, Set(hits.map(\.title)) == ["Смета [1].pdf", "Смета.xlsx"],
              PaletteSearch.files(matching: "[1]", in: home, cancelled: { false }).count == 1,
              PaletteSearch.files(matching: "смета", in: home, cancelled: { true }).isEmpty,
              PaletteSearchScope.all.advanced(by: -1) == .commands,
              PaletteSearchScope.commands.advanced(by: 1) == .all,
              !PaletteSearchScope.files.includes(.applications),
              PaletteSearch.applications(matching: "finder").contains(where: { $0.title == "Finder" }) else {
            print("FAIL: palette search results, privacy exclusions or scope order")
            return false
        }

        guard SearchHit.queryText("  Команды    МУЗЫКИ  ") == "команды музыки",
              SearchHit.rank(of: "Ещё", query: "еще") == -1,
              SearchHit.rank(of: "Музыкальный плеер", query: "музыка") == 0,
              SearchHit.rank(of: "Telegram", query: "телеграм") == -1,
              SettingsWindow.searchRouteCheck() else {
            print("FAIL: settings section anchors or search matching")
            return false
        }

        panel.show(hits, query: "смета", scope: .files, searchingFiles: false)
        panel.show(Array(hits.reversed()), query: "смета", scope: .files, searchingFiles: false)
        guard panel.selected == 0 else { return false }
        panel.show(hits, query: "смета", scope: .files, searchingFiles: false)
        panel.move(1)
        panel.show(Array(hits.reversed()), query: "смета", scope: .files, searchingFiles: false)
        panel.pickSelected()
        guard picked == hits[1].identity else { print("FAIL: palette selection after update"); return false }
        panel.show(hits, query: "смета", scope: .all, searchingFiles: false)
        guard panel.selected == 0 else { print("FAIL: palette selection after changing scope"); return false }
        print("PASS: application and nested filename search, filters, cancellation and keyboard selection model")
        return true
    }

    static func speechInterruptionTest() -> Bool {
        _ = NSApplication.shared
        let monitor = Monitor.shared
        let assistant = AssistantScreen()
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }

        let views = descendants(assistant)
        let stopTitle = Localizer.shared.translate("Остановить озвучку")
        guard let stop = views.compactMap({ $0 as? NSButton }).first(where: { $0.accessibilityLabel() == stopTitle }),
              let input = views.compactMap({ $0 as? GrowingTextInput }).first,
              stop.isHidden, !monitor.interruptSpeech() else { return false }

        var started = false
        monitor.speak("   ") { started = true }
        guard started, !monitor.canInterruptSpeech else { return false }

        monitor.previewVoice("system")
        assistant.refresh(monitor)
        guard monitor.canInterruptSpeech, !stop.isHidden else { return false }
        stop.performClick(nil)
        guard !monitor.canInterruptSpeech, stop.isHidden else { return false }

        monitor.previewVoice("system")
        guard input.textView(input.editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))),
              !monitor.canInterruptSpeech,
              !input.textView(input.editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) else { return false }
        print("PASS: speech interruption by button and composer Escape, with a subsequent request")
        return true
    }

    static func glassLayoutTest() -> Bool {
        let previous = ProcessInfo.processInfo.environment["NORA_SOLID_GLASS"]
        defer {
            if let previous { setenv("NORA_SOLID_GLASS", previous, 1) }
            else { unsetenv("NORA_SOLID_GLASS") }
        }
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 710, height: 48))
            host.appearance = NSAppearance(named: theme)
            let content = NSView()
            let control = NSView()
            content.addSubview(control)
            unsetenv("NORA_SOLID_GLASS")
            let material = DesignSystem.glassPanel(radius: DesignSystem.Radius.toolbar, interactive: true, content: content)
            host.addSubview(material)
            material.translatesAutoresizingMaskIntoConstraints = false
            material.pin(to: host)
            for solid in [false, true, false] {
                if solid { setenv("NORA_SOLID_GLASS", "1", 1) }
                else { unsetenv("NORA_SOLID_GLASS") }
                material.refreshAppearance()
                host.layoutSubtreeIfNeeded()
                guard content.isDescendant(of: material), control.isDescendant(of: content),
                      abs(content.bounds.width - 710) < 1, abs(content.bounds.height - 48) < 1 else {
                    return false
                }
            }
        }
        print("PASS: AppKit glass and opaque layout preserve the hosted view in both themes")
        return true
    }
}

@MainActor
extension DeveloperPreview {
    static func pistachioCheck() -> Bool {
        guard Monitor.isDemo, InterfaceLayout.active == .pistachio else { return false }
        let area = CGRect(x: 0, y: 0, width: 360, height: 360)
        var shapes: [CGRect] = []
        for state in NoraFlowState.allCases {
            let frames = (0...32).map { frame in
                NoraMark.shape(in: area, state: state, phase: CGFloat(frame) / 32, energy: 1).boundingBoxOfPath
            }
            guard frames.allSatisfy({ area.contains($0) && $0.width > 0 && $0.height > 0 }),
                  frames[0] != frames[8], !shapes.contains(frames[8]),
                  abs(frames[0].minX - frames[32].minX) < 0.001,
                  abs(frames[0].maxY - frames[32].maxY) < 0.001 else {
                print("FAIL: voice logo bounds or cycle for \(state)")
                return false
            }
            shapes.append(frames[8])
        }
        let detail = NSView()
        let root = PistachioWorkspace(detail: detail, search: NSSearchField(), compact: false)
        root.side.rebuild(WorkspaceNavigation.displaySections(for: .pistachio, enabled: { _ in true }))
        root.select(14)
        root.layoutSubtreeIfNeeded()
        guard root.side.bounds.width == 224, Set(root.side.order).count == 26, root.toggleCompact() else {
            print("FAIL: expanded sidebar or route list")
            return false
        }
        root.layoutSubtreeIfNeeded()
        guard root.side.bounds.width == 104, !root.toggleCompact() else { print("FAIL: compact sidebar"); return false }
        root.showSearch(true)
        guard !root.search.isHidden else { return false }
        root.showSearch(false)
        let oldData = Data(#"{"id":"previous","text":"Старая задача","done":true,"priority":1}"#.utf8)
        guard let old = try? JSONDecoder().decode(Monitor.TodoItem.self, from: oldData), old.done,
              old.completedAt == nil, root.search.isHidden else { print("FAIL: existing task storage or search palette"); return false }
        let monitor = Monitor.shared
        let tasks = PistachioTasks(frame: CGRect(x: 0, y: 0, width: 850, height: 600))
        monitor.addTodo("Проверить сборку", due: nil, priority: 1)
        guard let id = monitor.todos.first(where: { $0.text == "Проверить сборку" })?.id else { return false }
        monitor.editTodo(id, text: "  Проверить обновление  ", due: .distantFuture, priority: 3)
        tasks.refresh(monitor)
        guard let row = tasks.reveal(id) as? PistachioTaskRow, row.item.priority == 2,
              row.item.text == "Проверить обновление", row.sendAction(row.action, to: row.target),
              let updated = tasks.reveal(id) as? PistachioTaskRow, updated.item.done, updated.item.completedAt != nil,
              updated.sendAction(updated.action, to: updated.target),
              monitor.todos.first(where: { $0.id == id })?.done == false else {
            print("FAIL: task editing, search reveal or checkbox")
            return false
        }
        guard NotesScreen.pistachioPreviewCheck() else { print("FAIL: notes RTFD, checklist or trash"); return false }
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent("nora-finder-\(UUID().uuidString)", isDirectory: true)
        let documents = home.appendingPathComponent("Documents/Дизайн", isDirectory: true)
        let recent = documents.appendingPathComponent("Макет 2.txt")
        let older = home.appendingPathComponent("Макет 1.txt")
        defer { try? manager.removeItem(at: home) }
        do {
            try manager.createDirectory(at: documents, withIntermediateDirectories: true)
            try Data().write(to: older)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: older.path)
            try Data().write(to: recent)
            try Data().write(to: home.appendingPathComponent(".Макет 3.txt"))
            try manager.createSymbolicLink(at: home.appendingPathComponent("Макет 4.txt"), withDestinationURL: recent)
            let design = documents.appendingPathComponent("Nora Desktop.fig")
            try Data().write(to: design)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: design.path)
            let hits = PistachioFileSearch.results(for: "последний макет", in: home)
            guard hits.map({ $0.url.lastPathComponent }) == [recent.lastPathComponent, older.lastPathComponent, design.lastPathComponent],
                  PistachioFileSearch.results(for: "Макет 1", in: home).count == 1 else {
                print("FAIL: ordered local file results, hidden files or symbolic links")
                return false
            }
            guard AssistantScreen.pistachioPreviewCheck(file: recent) else {
                print("FAIL: dashboard prompt, Finder intent, chat draft, attachment or timer")
                return false
            }
        } catch { print("FAIL: file fixtures \(error)"); return false }
        print("PASS: voice cycles, 26 routes, tasks, note formatting and recovery, local files, chat drafts and timer")
        return true
    }
}
