import AppKit
import SwiftUI
import AVFoundation
import Speech
import WebKit

// MARK: - Делегат приложения

/// Служебная проверка панели быстрых дел — печатает результат и выходит.
private func runToolsCheck() {
    ClipboardHistory.start()
    let board = NSPasteboard.general
    board.clearContents()
    board.setString("проверка буфера", forType: .string)
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    print("буфер: записей \(ClipboardHistory.entries.count), "
          + "первая: \(ClipboardHistory.entries.first?.text ?? "—")")

    let before = MicMute.isMuted
    _ = MicMute.toggle()
    let muted = MicMute.isMuted
    print("микрофон: было \(before), стало \(muted)")
    _ = MicMute.toggle()
    print("микрофон: вернули \(MicMute.isMuted)")

    KeepAwake.start(minutes: 1)
    print("сон: включено \(KeepAwake.isOn) — \(KeepAwake.statusText)")
    KeepAwake.stop()
    print("сон: выключено \(KeepAwake.isOn)")
    fflush(stdout)
    NSApp.terminate(nil)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// Вернулись в Нору — курсор точно виден. Страницы в Норе (плеер, клип) могут прятать
    /// курсор над видео; если это зацепило всю программу, он пропадал до перезапуска.
    func applicationDidBecomeActive(_ notification: Notification) {
        NSCursor.setHiddenUntilMouseMoves(false)
        NSCursor.unhide()
        NSCursor.arrow.set()
    }

    /// Все вложенные виды — для служебных проверок.
    static func allViews(in view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { allViews(in: $0) }
    }

    private(set) var controller: NoraWindowController?
    /// Питомец на рабочем столе (плавающее окно).
    private var petController: PetWindowController?

    /// Ссылки nora://… — из виджета на рабочем столе.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // Файл темы, открытый двойным щелчком.
            if url.isFileURL, url.pathExtension.lowercased() == "noratheme" { ThemeShare.openFile(url) }
            else if url.scheme?.lowercased() == "nora", url.host?.lowercased() == "intent" {
                guard !AppLock.shared.blocksExternalInput else { continue }
                NoraShortcutRouter.shared.dispatch(url: url)
            } else { WidgetFeed.handle(url) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Автообновление поднимаем до всех проверок — его тоже проверяем.
        Updater.shared.start()
        UnifiedNotificationCenter.shared.configure(quietModeProvider: { Monitor.shared.quietMode })
        // Иконка, выбранная в «Оформлении», — в Доке с первой секунды.
        AppIcons.applyToDock()
        // Язык интерфейса: русский, английский или свой.
        Localizer.shared.start()
        // Вход в аккаунт убран — имя и @username переезжают в профиль.
        // Служебные запуски (NORA_…) настройки человека не трогают.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            Profile.migrateFromAccount()
            // Музыка Норы — в Пункте управления и на медиаклавишах.
            NowPlayingBridge.shared.start()
            // Жесты наушников: двойное нажатие на AirPods — следующий трек, тройное — предыдущий.
            // Музыка из сервисов звучит внутри страницы, и система отдаёт команду ей, а не Норе.
            MediaKeys.shared.canHandle = {
                let monitor = Monitor.shared
                return monitor.externalSource == nil && monitor.currentTrackPath != nil
            }
            MediaKeys.shared.perform = { action in
                let monitor = Monitor.shared
                switch action {
                case .playPause: monitor.togglePlay()
                case .next: monitor.nextTrack()
                case .previous: monitor.previousTrack()
                }
            }
            MediaKeys.shared.start()
            // Нора из любой программы по сочетанию клавиш (⌥ Пробел по умолчанию).
            NSApp.servicesProvider = CapturePanel.shared
            QuickNora.register()
            // Плавающая панель быстрых дел: буфер обмена, «Mac не спит», тишина микрофона.
            ToolsPanel.register()
            // Задачи по расписанию: «каждое утро в 9:00 — сводка в Telegram».
            Schedule.start()
            // Значок в строке меню, свои сочетания клавиш, реакции аватара и отчёт о сбое прошлого запуска.
            MenuBarItem.shared.start()
            Hotkeys.register()
            PetReaction.startWatching()
            CrashReport.checkOnLaunch()
            // Виджет на рабочем столе: что играет и что дальше.
            WidgetFeed.start()
            // Закончился месяц — плейлист из его топа песен; проверяем при запуске и раз в 6 часов.
            Monitor.shared.makeMonthlyTopPlaylists()
            YearWrap.showIfYearEnds()
            Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
                Monitor.shared.makeMonthlyTopPlaylists()
                YearWrap.showIfYearEnds()
            }
            // Сайты, которые Нора уже открывала раньше, — в «Мои команды» (один раз, по журналу).
            CommandsStore.backfill(from: Monitor.shared.commands.map(\.text))
            // Бот Telegram, если подключён: слушаем сообщения от вас.
            TelegramBridge.shared.start()
            // Первый запуск после обновления — плашка «Что нового» по центру экрана.
            let hadSavedSection = UserDefaults.standard.object(forKey: "nora_section") != nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                Changelog.showIfUpdated(hadSavedSection: hadSavedSection)
            }
        }

        // Служебно: NORA_EXPORT_ICONS=<папка> — набор для AppIcon.icns и лист со всеми иконками.
        if let dir = ProcessInfo.processInfo.environment["NORA_EXPORT_ICONS"] {
            AppIcons.export(to: URL(fileURLWithPath: dir))
            print("иконки: выгружены в \(dir)")
            NSApp.terminate(nil)
            return
        }

        /* Служебная проверка обновления: NORA_UPDATE_TEST=<адрес appcast.xml> —
           тихо, без окон, спросить список обновлений и напечатать итог. */
        // Служебно: NORA_UPDATE_INSTALL_TEST=1 (+ NORA_UPDATE_FOLDER/TARGET) — найти и поставить обновление.
        if ProcessInfo.processInfo.environment["NORA_UPDATE_INSTALL_TEST"] != nil {
            Updater.shared.checkNow()
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                print("обновление: состояние — " + Updater.shared.statusText)
                NSApp.terminate(nil)
            }
            return
        }
        if let feed = ProcessInfo.processInfo.environment["NORA_UPDATE_TEST"] {
            Monitor.shared.updatesFeedURL = feed
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            Updater.shared.checkQuietly()
            RunLoop.current.run(until: Date().addingTimeInterval(20))
            let found = Updater.shared.foundUpdate
            print("обновление: итог = " + (found.map { "нашлось новее — \($0)" } ?? "новее нет"))
            print("обновление: проверка завершилась = \(Updater.shared.checkFinished)")
            NSApp.terminate(nil)
            return
        }

        /* Служебная проверка связи: NORA_MQTT_TEST=хост:порт — подключиться к брокеру,
           отправить команду и дождаться ответа Норы. Темы задаются через
           NORA_MQTT_TEST_TOPICS=тема-команд,тема-ответов. Настройки человека
           не портим: что было — вернём на место. */
        if let target = ProcessInfo.processInfo.environment["NORA_MQTT_TEST"] {
            let savedOn = Monitor.shared.mqttEnabled
            let savedHost = Monitor.shared.mqttHost
            let savedPort = Monitor.shared.mqttPort
            let savedCmd = Monitor.shared.mqttTopicCommand
            let savedResp = Monitor.shared.mqttTopicResponse

            let parts = target.split(separator: ":")
            if let host = parts.first { Monitor.shared.mqttHost = String(host) }
            if parts.count > 1, let port = Int(parts[1]) { Monitor.shared.mqttPort = port }
            if let topics = ProcessInfo.processInfo.environment["NORA_MQTT_TEST_TOPICS"] {
                let split = topics.split(separator: ",")
                if split.count == 2 {
                    Monitor.shared.mqttTopicCommand = split[0].trimmingCharacters(in: .whitespaces)
                    Monitor.shared.mqttTopicResponse = split[1].trimmingCharacters(in: .whitespaces)
                }
            }
            Monitor.shared.mqttEnabled = true
            print("связь: брокер \(Monitor.shared.mqttHost):\(Monitor.shared.mqttPort), "
                  + "темы \(Monitor.shared.mqttTopicCommand) → \(Monitor.shared.mqttTopicResponse)")

            Monitor.shared.mqttConnect()
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            print("связь: состояние = \(Monitor.shared.mqttStatus)")
            print("связь: отправка = \(Monitor.shared.mqttSend("проверка связи"))")

            for _ in 0..<25 {
                if !Monitor.shared.mqttReply.isEmpty { break }
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            }
            let reply = Monitor.shared.mqttReply
            print("связь: ответ Норы = " + (reply.isEmpty ? "не пришёл" : reply))

            Monitor.shared.mqttDisconnect()
            Monitor.shared.mqttEnabled = savedOn
            Monitor.shared.mqttHost = savedHost
            Monitor.shared.mqttPort = savedPort
            Monitor.shared.mqttTopicCommand = savedCmd
            Monitor.shared.mqttTopicResponse = savedResp
            NSApp.terminate(nil)
            return
        }

        /* Служебно: NORA_TOOLS_CHECK=1 — проверить быстрые дела без окон:
           история буфера, тишина микрофона и запрет сна. */
        if ProcessInfo.processInfo.environment["NORA_TOOLS_CHECK"] != nil {
            runToolsCheck()
            return
        }

        /* Служебная само-проверка: NORA_SELF_TEST=1 — прогнать операции со
           списками и убедиться, что отмена возвращает удалённое, печатает
           результат и выходит, не открывая окна. */
        if ProcessInfo.processInfo.environment["NORA_SELF_TEST"] != nil {
            // Самотест работает с теми же настройками, что и настоящая Нора: сохраняем их до проверок
            // и возвращаем после — иначе в журнале команд оставались «проверка таймера» и прочее.
            let domain = Bundle.main.bundleIdentifier ?? "ru.nora.desktop"
            let saved = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
            buildMenu()
            runSelfTest()
            // Отложенные записи проверок (таймеры, журнал) успевают уйти — и только потом возвращаем настройки.
            // Выходим сразу, без applicationWillTerminate: он сохранил бы проверочные данные ещё раз.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                UserDefaults.standard.setPersistentDomain(saved, forName: domain)
                UserDefaults.standard.synchronize()
                fflush(stdout)
                exit(0)
            }
            return
        }

        /* Служебно: NORA_SHORTCUTS_CHECK=1 — собрать главное меню и напечатать
           шпаргалку горячих клавиш — то же, что показывает окно «Горячие клавиши». */
        if ProcessInfo.processInfo.environment["NORA_SHORTCUTS_CHECK"] != nil {
            buildMenu()
            let entries = ShortcutCatalog.entries(from: NSApp.mainMenu)
            let sections = Set(entries.map(\.section))
            print("шпаргалка: разделов — \(sections.count), сочетаний — \(entries.count)")
            for entry in entries {
                print("\(entry.section) · \(entry.title) = \(entry.keys)")
            }
            fflush(stdout)
            exit(0)
        }

        /* Служебный режим: NORA_SPEECH_CHECK=<файл> — распознать готовый звук
           тем же движком, что и микрофон. Нужен, чтобы понять, молчит движок
           или запись с микрофона. */
        if let path = ProcessInfo.processInfo.environment["NORA_SPEECH_CHECK"] {
            runSpeechCheck(path: path)
            return
        }

        /* Служебно: NORA_NEWS_CHECK=<ссылка> — найти у издания ленту, напечатать
           заголовки за день и текст первой статьи. Проверка на живых сайтах. */
        if let site = ProcessInfo.processInfo.environment["NORA_NEWS_CHECK"] {
            DispatchQueue.global().async {
                let value = site.hasPrefix("http") ? site : "https://" + site
                let load = NewsReader.loadOutlet(site: value, feed: nil)
                print("издание: \(load.name ?? "—") · лента: \(load.feed ?? "нет") · ошибка: \(load.error ?? "нет")")
                let today = NewsReader.today(load.items)
                print("заголовков всего \(load.items.count), за день \(today.items.count), свежие: \(today.fresh)")
                for item in today.items.prefix(5) {
                    print("  • \(item.date.map { "\($0)" } ?? "без даты") — \(item.title)")
                }
                if let first = today.items.first {
                    let article = NewsReader.loadArticle(first)
                    print("статья: \(article.failed ? "НЕ ДОСТАЛАСЬ" : "ок"), абзацев \(article.paragraphs.count), картинка: \(article.image ?? "нет")")
                    for paragraph in article.paragraphs.prefix(3) { print("  ¶ " + String(paragraph.prefix(160))) }
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_PET_SNAPSHOT=<папка> — снимки живого аватара: каждый образ
           с открытыми и закрытыми глазами, с открытым ртом, днём и ночью. */
        if let dir = ProcessInfo.processInfo.environment["NORA_PET_SNAPSHOT"] {
            // Свои образы — сначала вырезаем фигуру, как это сделает окно Норы.
            for outfit in CustomOutfit.all where outfit.cutout == nil || outfit.faceChecked != true {
                print("вырезка \(outfit.key): " + (CustomOutfit.prepareCutout(outfit) != nil ? "готово" : "не вышло"))
            }
            for option in PetAccessory.shared.options {
                let states: [(String, LivingAvatarView.Expression, CGFloat, Bool, Int)] = [
                    ("open", .normal, 0, false, 13), ("closed", .normal, 0, true, 13),
                    ("talk", .normal, 0.8, false, 19), ("sleepy", .sleepy, 0, false, 23),
                    ("noroom", .normal, 0, false, 13),
                ]
                let talks: [(String, Monitor.Conversation)] = [("listen", .listening), ("think", .thinking)]
                for (name, state) in talks {
                    if let rep = PetWindowController.renderSnapshot(outfit: option.key, expression: .normal, mouth: 0,
                                                                    blink: false, hour: 13, conversation: state) {
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(dir)/\(option.key)-\(name).png"))
                    }
                }
                for (name, expression, mouth, blink, hour) in states {
                    if let rep = PetWindowController.renderSnapshot(outfit: option.key, expression: expression,
                                                                    mouth: mouth, blink: blink, hour: hour) {
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: "\(dir)/\(option.key)-\(name).png"))
                    }
                }
            }
            NSApp.terminate(nil)
            return
        }

        /* Служебно: NORA_PERSON_CHECK=<видео> и NORA_PERSON_OUT=<папка> — разобрать видео как из папки
           «Нора — видео»: напечатать кусочки и секунды речи, сложить кадры и запись голоса в папку
           и удалить всё за собой (список образов не трогается). */
        if let video = ProcessInfo.processInfo.environment["NORA_PERSON_CHECK"] {
            DispatchQueue.global().async {
                let started = Date()
                let out = ProcessInfo.processInfo.environment["NORA_PERSON_OUT"]
                // Фото — поза: печатаем качество и рисуем найденные глаза и рот поверх.
                if PersonVideoProcessor.isPhoto(URL(fileURLWithPath: video)) {
                    do {
                        let clip = try PersonVideoProcessor.processPhoto(URL(fileURLWithPath: video), id: "check")
                        let quality = String(format: "%.2f", clip.quality)
                        print("человек: поза — качество " + quality + ", лицо найдено: \(clip.face.eyes.count == 2)")
                        if let out, let still = PersonProfile.frames(of: clip).first {
                            let size = PersonProfile.canvas
                            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                                    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                            context.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
                            context.fill(CGRect(origin: .zero, size: size))
                            context.draw(still, in: CGRect(origin: .zero, size: size))
                            context.setStrokeColor(NSColor.systemPink.cgColor)
                            context.setLineWidth(2)
                            let face = clip.face
                            for eye in face.eyes {
                                let w = eye.size.width * size.width, h = eye.size.height * size.height
                                context.strokeEllipse(in: CGRect(x: eye.center.x * size.width - w / 2,
                                                                 y: (1 - eye.center.y) * size.height - h / 2, width: w, height: h))
                            }
                            let mw = face.mouthWidth * size.width
                            context.stroke(CGRect(x: face.mouth.x * size.width - mw / 2, y: (1 - face.mouth.y) * size.height - 3,
                                                  width: mw, height: 6))
                            try? NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: out + "/pose.png"))
                        }
                    } catch {
                        print("человек: ошибка — " + error.localizedDescription)
                    }
                    try? FileManager.default.removeItem(at: PersonProfile.root)
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                    return
                }
                do {
                    let result = try PersonVideoProcessor.process(URL(fileURLWithPath: video), id: "check") { step in
                        print("человек: " + step)
                    }
                    for clip in result.clips {
                        print(String(format: "человек: кусочек %@ — кадров %d, качество %.2f", clip.kind.rawValue,
                                     clip.frameCount, clip.quality))
                        let frames = PersonProfile.frames(of: clip)
                        if let out, let middle = frames.dropFirst(frames.count / 2).first {
                            try? NSBitmapImageRep(cgImage: middle).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: out + "/person-\(clip.kind.rawValue).png"))
                        }
                    }
                    print(String(format: "человек: речи %.1f с, всего %.1f с", result.speech, Date().timeIntervalSince(started)))
                    if let out {
                        try? FileManager.default.copyItem(at: PersonProfile.voiceFolder.appendingPathComponent("check.wav"),
                                                          to: URL(fileURLWithPath: out + "/voice/check.wav"))
                    }
                } catch {
                    print("человек: ошибка — " + error.localizedDescription)
                }
                try? FileManager.default.removeItem(at: PersonProfile.root)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_SERVICE_PLAY_CHECK=<ссылка на трек> — включить трек сервиса в Норе, дождаться,
        // пока пойдёт время, сразу поставить на паузу и напечатать, что было.
        // NORA_SERVICE_PLAY_CHECK=monitor — то же через плеер Норы: первый импортированный плейлист с начала.
        if ProcessInfo.processInfo.environment["NORA_SERVICE_PLAY_CHECK"] == "monitor" {
            let monitor = Monitor.shared
            guard let index = monitor.playlists.firstIndex(where: { $0.isImported }) else { print("нет плейлиста"); NSApp.terminate(nil); return }
            print(monitor.playPlaylist(at: index))
            let limit = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_SECONDS"] ?? "") ?? 0
            if limit > 0 {
                // Долгая проверка: дослушать и посмотреть, переключится ли на следующий трек.
                for second in stride(from: 5.0, through: limit, by: 5.0) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                        print("\(Int(second)) с: «\(monitor.trackTitle)», играет \(monitor.isPlaying), \(Int(monitor.trackPosition)) из \(Int(monitor.trackDuration))")
                        fflush(stdout)
                    }
                }
                // Перемотка: на 8-й секунде — к 60-й.
                // NORA_SERVICE_TAIL=<секунды> — перемотать к концу трека, чтобы проверить переход к следующему.
                let tail = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_TAIL"] ?? "")
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    let target = tail.map { monitor.trackDuration - $0 } ?? 60
                    monitor.seek(to: target)
                    print("перемотка к \(Int(target))")
                }
                for second in [6.0, 9.0, 12.0, 16.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                        ServicePlayer.shared.debugState { print("\(Int(second)) с, элемент: \($0)"); fflush(stdout) }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + limit + 1) { NSApp.terminate(nil) }
                return
            }
            for second in stride(from: 2.0, through: 10.0, by: 2.0) {
                DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                    print("\(Int(second)) с: «\(monitor.trackTitle)» — \(monitor.trackArtist), играет \(monitor.isPlaying), "
                          + "\(Int(monitor.trackPosition)) из \(Int(monitor.trackDuration)) с, строка \(monitor.currentTrackPath != nil)")
                    fflush(stdout)
                    if second >= 6, monitor.isPlaying { monitor.togglePlay(); print("пауза: играет \(monitor.isPlaying)") }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { NSApp.terminate(nil) }
            return
        }
        if let link = ProcessInfo.processInfo.environment["NORA_SERVICE_PLAY_CHECK"] {
            let started = Date()
            var paused = false
            ServicePlayer.shared.onState = { playing, position, _ in
                print(String(format: "%.1f с: играет %@, позиция %@", Date().timeIntervalSince(started),
                             playing ? "да" : "нет", position.map { String(format: "%.0f", $0) } ?? "—"))
                fflush(stdout)
                if !paused, playing, (position ?? 0) >= 2 || Date().timeIntervalSince(started) > 12 {
                    paused = true
                    ServicePlayer.shared.pause()
                    print("пауза нажата")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { NSApp.terminate(nil) }
                }
            }
            print("встроенный плеер: \(ServicePlayer.shared.play(link))")
            for delay in [4.0, 9.0, 15.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    ServicePlayer.shared.debugState { print("страница: \($0)"); fflush(stdout) }
                }
            }
            let limit = Double(ProcessInfo.processInfo.environment["NORA_SERVICE_SECONDS"] ?? "") ?? 25
            if limit > 25 { paused = true }  // долгая проверка — не ставим на паузу, смотрим, где остановится
            ServicePlayer.shared.onEnded = { print(String(format: "%.1f с: трек кончился", Date().timeIntervalSince(started))); fflush(stdout) }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { NSApp.terminate(nil) }
            return
        }

        // Служебно: NORA_WHATSNEW_SNAPSHOT=<файл.png> — показать плашку «Что нового» этой версии и снять её.
        if let file = ProcessInfo.processInfo.environment["NORA_WHATSNEW_SNAPSHOT"] {
            if let entry = Changelog.entry(for: Changelog.currentVersion) ?? Changelog.entries().first { Changelog.show(entry) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0.isVisible && $0.level == .floating })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_EXPANDED_SNAPSHOT=<файл.png> — открыть большой плеер поверх окна и снять его.
        // Служебно: NORA_WEATHER_CHECK=1 — загрузить погоду по-настоящему и напечатать, что пришло.
        if ProcessInfo.processInfo.environment["NORA_WEATHER_CHECK"] != nil {
            let monitor = Monitor.shared
            monitor.refreshWeather()
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                let report = monitor.weatherReport
                print("погода: «\(monitor.weatherText)», прогноз \(report.map { "\($0.temp)° \($0.description), дней \($0.days.count), часов \($0.upcomingHours.count)" } ?? "нет")")
                exit(0)
            }
        }

        // Служебно: NORA_SEARCH_CHECK=<запрос> — набрать в поиске и напечатать результаты.
        if let query = ProcessInfo.processInfo.environment["NORA_SEARCH_CHECK"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                for line in self?.controller?.typeInSearch(query) ?? [] { print("поиск: \(line)") }
                fflush(stdout)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { exit(0) }
        }

        // Служебно: NORA_CLIP_CHECK=<ссылка YouTube> — открыть клип внутри Норы и подержать 20 секунд.
        if let link = ProcessInfo.processInfo.environment["NORA_CLIP_CHECK"], let url = URL(string: link) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard let window = NSApp.windows.first(where: { $0.identifier == NoraWindowController.workspaceWindowIdentifier }), let host = window.contentView else { exit(1) }
                ClipViewer.show(video: url, title: "Проверка клипа", artist: "Нора", over: host)
                print("клип: id \(ClipViewer.videoID(url) ?? "нет")")
                fflush(stdout)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 23) { exit(0) }
        }

        if let file = ProcessInfo.processInfo.environment["NORA_EXPANDED_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard let window = NSApp.windows.first(where: { $0.identifier == NoraWindowController.workspaceWindowIdentifier }), let host = window.contentView else { exit(1) }
                NowPlayingExpanded.show(over: host)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    }
                    exit(0)
                }
            }
        }

        // Служебно: NORA_QUICK_SNAPSHOT=<файл.png> — открыть строку быстрого вызова и снять её.
        if let file = ProcessInfo.processInfo.environment["NORA_QUICK_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                QuickNora.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    guard let panel = NSApp.windows.first(where: { $0 is QuickPanel }), let view = panel.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    print("быстрый вызов: окно \(Int(panel.frame.width))×\(Int(panel.frame.height))")
                    exit(0)
                }
            }
        }

        // Служебно: NORA_MONTH_TOP_CHECK=2026-10 — какие треки попадут в плейлист месяца (ничего не сохраняет).
        if let month = ProcessInfo.processInfo.environment["NORA_MONTH_TOP_CHECK"] {
            let monitor = Monitor.shared
            let top = Monitor.monthTop(monitor.trackListeningLog, month: month)
            let found = top.filter { monitor.libraryTrack(forTop: $0.artist) != nil }
            print("\(Monitor.monthTitle(month)): песен в топе \(top.count), есть в плейлистах \(found.count)")
            for entry in top.prefix(8) {
                print("  \(monitor.libraryTrack(forTop: entry.artist) == nil ? "нет" : "ок ") \(Int(entry.seconds / 60)) мин — \(entry.artist)")
            }
            exit(0)
        }

        // Служебно: NORA_AVATAR_SET_CHECK=<картинка> — поставить аватар, проверить файл и сразу убрать.
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_SET_CHECK"] {
            let ok = Profile.setAvatar(from: URL(fileURLWithPath: file))
            print("аватар: поставлен \(ok), файл \(FileManager.default.fileExists(atPath: Profile.avatarURL.path)), "
                  + "картинка \(Profile.avatar?.size ?? .zero)")
            Profile.removeAvatar()
            exit(0)
        }

        // Служебно: NORA_AVATAR_PICK_CHECK=1 — нажать «Аватар…» в настройках и напечатать, что за окно открылось.
        if let mode = ProcessInfo.processInfo.environment["NORA_AVATAR_PICK_CHECK"] {
            // «full» — как в настоящей Норе: сначала всё окно и службы, потом настройки.
            let delay: Double = mode == "full" ? 6 : 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1) { SettingsWindow.shared.show(tab: "Профиль") }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let button = NSApp.windows.flatMap { Self.allViews(in: $0.contentView) }
                    .compactMap { $0 as? NSButton }.first { $0.title.contains("Аватар") }
                print("кнопка: \(button != nil), включена: \(button?.isEnabled ?? false)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    for window in NSApp.windows where window.isVisible || window.isSheet {
                        print("окно: \(type(of: window)) «\(window.title)» видно=\(window.isVisible) лист=\(window.isSheet) "
                              + "рамка=\(window.frame) уровень=\(window.level.rawValue) альфа=\(window.alphaValue)")
                    }
                    print("модальное: \(NSApp.modalWindow.map { String(describing: type(of: $0)) } ?? "нет")")
                    fflush(stdout)
                    exit(0)
                }
                button?.performClick(nil)
            }
            if mode != "full" { return }
        }

        // Служебно: NORA_AVATAR_PICKER_SNAPSHOT=<файл.png> — открыть окно выбора аватара и снять его.
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_PICKER_SNAPSHOT"] {
            AvatarPicker.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let view = NSApp.windows.first(where: { $0.title == "Аватар" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    (Theme.customBackground ?? Theme.auroraBottom).setFill()
                    NSRect(origin: .zero, size: rep.size).fill()
                    NSGraphicsContext.restoreGraphicsState()
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                exit(0)
            }
            return
        }

        // Служебно: NORA_SETTINGS_SNAPSHOT=<файл.png> — открыть «Настройки Норы» и снять окно.
        if let file = ProcessInfo.processInfo.environment["NORA_SETTINGS_SNAPSHOT"] {
            SettingsWindow.shared.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                // Всё окно целиком, с прокручиваемой частью.
                let content = NSApp.windows.first(where: { $0.title == "Настройки Норы" || $0.title == "Nora Settings" })?.contentView
                if let view = content,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    // Фон окна под содержимым: у прокручиваемой части своего фона нет.
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    (Theme.customBackground ?? Theme.auroraBottom).setFill()
                    NSRect(origin: .zero, size: rep.size).fill()
                    NSGraphicsContext.restoreGraphicsState()
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_LYRICS_CHECK=<файл.png> — найти страницу текста для двух песен, открыть окно и снять его.
        if let file = ProcessInfo.processInfo.environment["NORA_LYRICS_CHECK"] {
            Lyrics.find(title: "Песня, которой точно нет 12345", artist: "Никто") { print("нет текста: \($0 == nil)") }
            Lyrics.find(title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda") { page in
                print("страница: \(page?.absoluteString ?? "нет")")
                fflush(stdout)
                guard let page else { NSApp.terminate(nil); return }
                let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1040, height: 660), styleMask: [.titled],
                                      backing: .buffered, defer: false)
                window.title = "Текст песни"
                window.contentView = NSView()
                window.orderFront(nil)
                Lyrics.show(title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda", cover: nil, page: page,
                            over: window.contentView!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    if let view = NSApp.windows.first(where: { $0.title == "Текст песни" })?.contentView,
                       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                    }
                    NSApp.terminate(nil)
                }
            }
            return
        }

        // Служебно: NORA_IMPORT_CHECK=<ссылки через пробел> — скачать плейлисты из сервисов и напечатать, ничего не сохраняя.
        if let links = ProcessInfo.processInfo.environment["NORA_IMPORT_CHECK"] {
            DispatchQueue.global().async {
                for link in links.split(separator: " ").map(String.init) {
                    do {
                        // Тот же путь, что и в импорте: профиль раскрывается в список плейлистов.
                        let expanded = try MusicImport.links(for: link)
                        if expanded.count > 1 {
                            print("профиль: \(expanded.count) плейлистов")
                            continue
                        }
                        let list = try MusicImport.fetch(expanded[0])
                        let first = list.tracks.first.map { "\($0.artists) — \($0.title), \(Int($0.duration)) с, \($0.webURL)" } ?? ""
                        print("\(MusicImport.service(for: link)?.title ?? "?"): «\(list.title)», треков \(list.tracks.count), "
                              + "обложка \(list.coverURL != nil), \(list.note ?? "всё"); первый: \(first)")
                    } catch {
                        print("ошибка \(link): \(error.localizedDescription)")
                    }
                }
                fflush(stdout)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_LIBRARY_CHECK=<ключ образа> — собрать живой аватар из готовых кадров и напечатать, что вышло.
        if let key = ProcessInfo.processInfo.environment["NORA_LIBRARY_CHECK"], let outfit = CustomOutfit.find(key) {
            DispatchQueue.global().async {
                let frames = VideoAvatarMaker.frames(of: outfit)
                let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
                let library = FrameLibrary.make(frames: frames, metrics: FrameMetrics.load(folder: folder, frames: frames))
                print("образ: кадров \(frames.count), поз покоя \(library.rest.count), речи \(library.talk.count)")
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_VIDEO_AVATAR_CHECK=<видео> и NORA_VIDEO_AVATAR_OUT=<папка> — сделать
           аватар из видео, напечатать итог, снять первый и средний кадр и удалить пробный образ. */
        if let video = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_CHECK"] {
            DispatchQueue.global().async {
                let started = Date()
                do {
                    let outfit = try VideoAvatarMaker.make(from: URL(fileURLWithPath: video), title: "Проверка",
                                                           progress: { _ in }, cancelled: { false })
                    let frames = VideoAvatarMaker.frames(of: outfit)
                    print(String(format: "видео-аватар: кадров %d, рот найден на %d, %.1f с",
                                 frames.count, outfit.mouthTrack?.count ?? 0, Date().timeIntervalSince(started)))
                    let folder = CustomOutfit.folder.appendingPathComponent(outfit.key, isDirectory: true)
                    let idle = VideoAvatarMaker.idleFrames(of: outfit)
                    let library = FrameLibrary.make(frames: frames, metrics: FrameMetrics.load(folder: folder, frames: frames),
                                                    idle: idle)
                    print("видео-аватар: живой покой — кадров \(idle.count), после выравнивания \(library.idle.count)")
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"] {
                        for index in [0, library.idle.count / 2, max(0, library.idle.count - 1)] where library.idle.indices.contains(index) {
                            try? NSBitmapImageRep(cgImage: library.idle[index]).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/idle-\(index).png"))
                        }
                    }
                    let opens = library.talk.map(\.open)
                    print(String(format: "видео-аватар: поз покоя %d, кадров речи %d, рот от %.3f до %.3f, моргание %@",
                                 library.rest.count, library.talk.count, opens.first ?? 0, opens.last ?? 0,
                                 library.blink == nil ? "нет" : "есть"))
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"], !library.talk.isEmpty {
                        let picks: [(String, CGImage?)] = [
                            ("rest", library.rest.first), ("talk-low", library.talk.first?.image),
                            ("talk-mid", library.talk[library.talk.count / 2].image), ("talk-high", library.talk.last?.image),
                            ("blink", library.blink),
                        ]
                        for (name, level) in [("view-rest", CGFloat(0)), ("view-talk", CGFloat(0.8))] {
                            DispatchQueue.main.sync {
                                try? PetWindowController.renderFrames(library, mouth: level)?
                                    .representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
                            }
                        }
                        for (name, image) in picks {
                            guard let image else { continue }
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/lib-\(name).png"))
                        }
                    }
                    if let dir = ProcessInfo.processInfo.environment["NORA_VIDEO_AVATAR_OUT"] {
                        for index in [0, frames.count / 2] where frames.indices.contains(index) {
                            let rep = NSBitmapImageRep(cgImage: frames[index])
                            try? rep.representation(using: .png, properties: [:])?
                                .write(to: URL(fileURLWithPath: dir + "/video-frame-\(index).png"))
                        }
                    }
                    CustomOutfit.remove(outfit.key)
                    print("видео-аватар: пробный образ удалён")
                } catch {
                    print("видео-аватар: ошибка — " + error.localizedDescription)
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        // Служебно: NORA_FOLDER_CHECK=<фраза> — посчитать папку, как на вопрос, и напечатать время.
        if let phrase = ProcessInfo.processInfo.environment["NORA_FOLDER_CHECK"] {
            let started = Date()
            if let folder = Monitor.shared.folderSizeQuery(phrase) {
                print("папка: " + Monitor.folderReport(folder.url, title: folder.title))
            } else {
                print("папка: вопрос не про папку")
            }
            print(String(format: "папка: %.1f с", Date().timeIntervalSince(started)))
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_PHRASES_SIM=1 (вместе с NORA_DEMO) — день болтовни: фраза каждые 2 минуты.
        if ProcessInfo.processInfo.environment["NORA_PHRASES_SIM"] != nil {
            var context = Monitor.shared.phraseContext()
            context.idleMinutes = 30  // «отошёл» — ИИ в прогоне не зовём
            PhraseBank.inventWithAI = false
            var lines: [String] = []
            var silent = 0
            // Целый день: реплика раз в 4 минуты, с 9 до 23.
            for step in 0..<210 {
                context.hour = 9 + step * 4 / 60
                if let line = PhraseBank.shared.nextFresh(context, now: Date().addingTimeInterval(Double(step) * 240)) {
                    lines.append(line)
                } else { silent += 1 }
            }
            print("фразы-день: промолчала \(silent) раз")
            let unique = Set(lines).count
            let water = lines.filter { $0.lowercased().contains("вод") }.count
            print("фразы-день: всего \(lines.count), разных \(unique), про воду \(water)")
            print("фразы-день: первые 12 — " + lines.prefix(12).joined(separator: " / "))
            PhraseBank.inventWithAI = true
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_RECORDS_CHECK=1 (+ NORA_DATA_DIR) — поправить и удалить запись Норы в пробных файлах.
        if ProcessInfo.processInfo.environment["NORA_RECORDS_CHECK"] != nil {
            let monitor = Monitor.shared
            monitor.refreshNoraData()
            let before = monitor.noraRecords
            print("записи: было \(before.count): " + before.map(\.text).joined(separator: " | "))
            if let first = before.first { print("записи: правка — \(monitor.updateNoraRecord(first, text: "Купить хлеб и молоко"))") }
            if let reminder = monitor.noraRecords.first(where: \.isReminder) {
                print("записи: удаление — \(monitor.updateNoraRecord(reminder, text: nil))")
            }
            print("записи: стало: " + monitor.noraRecords.map(\.text).joined(separator: " | "))
            NSApp.terminate(nil)
            return
        }

        // Служебно: NORA_CROP_CHECK=<файл> — проверка обрезки на временном образе:
        // обрезать, проверить размер, сбросить, удалить. Чужие образы не трогает.
        if let cropFile = ProcessInfo.processInfo.environment["NORA_CROP_CHECK"] {
            DispatchQueue.global().async {
                func size(_ url: URL) -> String {
                    guard let image = NSImage(contentsOf: url) else { return "нет" }
                    var rect = NSRect(origin: .zero, size: image.size)
                    let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
                    return "\(cg?.width ?? 0)x\(cg?.height ?? 0)"
                }
                guard let added = CustomOutfit.add(from: URL(fileURLWithPath: cropFile)) else {
                    print("обрезка: не удалось открыть изображение"); exit(1)
                }
                let outfit = CustomOutfit.prepareCutout(added) ?? added
                print("обрезка: исходник \(size(outfit.url)), фигура \(size(outfit.displayURL)), лицо \(outfit.leftEye != nil)")
                do {
                    let cut = try CustomOutfit.applyCrop(outfit, crop: CGRect(x: 0.1, y: 0, width: 0.8, height: 0.5))
                    print("обрезка: после \(size(cut.url)), фигура \(size(cut.displayURL)), рамка \(cut.crop.map { "\($0)" } ?? "нет"), лицо \(cut.leftEye != nil)")
                    let back = try CustomOutfit.applyCrop(cut, crop: nil)
                    print("обрезка: сброс \(size(back.url)), фигура \(size(back.displayURL)), рамка \(back.crop == nil ? "нет" : "есть")")
                } catch { print("обрезка: ошибка \(error)") }
                CustomOutfit.remove(outfit.key)
                print("обрезка: временный образ удалён, исходники \(FileManager.default.fileExists(atPath: outfit.originalsFolder.path) ? "остались" : "удалены")")
                exit(0)
            }
            return
        }

        // Служебно: NORA_AVATAR_EDITOR_SNAPSHOT=<файл.png> — редактор первого своего образа
        // с рамкой обрезки посередине (только показ, ничего не сохраняется).
        if let file = ProcessInfo.processInfo.environment["NORA_AVATAR_EDITOR_SNAPSHOT"] {
            if let outfit = CustomOutfit.all.first(where: { !$0.isVideo }) ?? CustomOutfit.all.first {
                AvatarEditorWindow.show(outfit)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let window = NSApp.windows.first(where: { $0.title == "Редактировать образ" }),
                       let canvas = window.contentView?.subviews.compactMap({ $0 as? CropCanvas }).first {
                        canvas.crop = CGRect(x: 0.12, y: 0.06, width: 0.7, height: 0.62)
                        window.contentView?.layoutSubtreeIfNeeded()
                        if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                        }
                    }
                    NSApp.terminate(nil)
                }
            } else {
                print("своих образов нет")
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_TIMER_ISLAND_SNAPSHOT=<файл.png> — капсула идущего таймера.
        if let file = ProcessInfo.processInfo.environment["NORA_TIMER_ISLAND_SNAPSHOT"] {
            Monitor.shared.addTimer(title: "Паста", seconds: 754)
            TimerIsland.shared.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let view = NSApp.windows.first(where: { $0 is NSPanel && $0.level == .statusBar })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_TIMER_ALERT_SNAPSHOT=<файл.png> — снимок плашки сработавшего таймера.
        if let file = ProcessInfo.processInfo.environment["NORA_TIMER_ALERT_SNAPSHOT"] {
            TimerAlert.show(title: "Паста — 10 минут", timerID: "test")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0 is NSPanel && $0.level == .statusBar })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_PHRASES_SNAPSHOT=<файл.png> — снимок окна «Фразы Норы».
        if let file = ProcessInfo.processInfo.environment["NORA_PHRASES_SNAPSHOT"] {
            PhrasesWindow.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = NSApp.windows.first(where: { $0.title == "Фразы Норы" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        if let file = ProcessInfo.processInfo.environment["NORA_MINIAPP_SNAPSHOT"],
           let folder = Bundle.main.resourceURL?.appendingPathComponent("TelegramGateway/miniapp") {
            let web = WKWebView()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 844),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Nora Mini App · демонстрация"
            window.contentView = web
            window.center()
            window.makeKeyAndOrderFront(nil)
            var url = URLComponents(url: folder.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)!
            url.queryItems = [URLQueryItem(name: "demo", value: "1")]
            web.loadFileURL(url.url!, allowingReadAccessTo: folder)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                web.takeSnapshot(with: nil) { picture, _ in
                    if let picture, let tiff = picture.tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: file))
                    }
                    _ = window
                    NSApp.terminate(nil)
                }
            }
            return
        }

        // Служебно: NORA_GESTURES_SNAPSHOT=<файл.png> — снимок окна «Жесты» без камеры.
        if let file = ProcessInfo.processInfo.environment["NORA_GESTURES_SNAPSHOT"] {
            let controller = GesturesWindow()
            controller.showWindow(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let view = controller.window?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        // Служебно: NORA_VOICE_PICKER_SNAPSHOT=<файл.png> — снимок окна выбора голоса.
        if let file = ProcessInfo.processInfo.environment["NORA_VOICE_PICKER_SNAPSHOT"] {
            VoicePickerWindow.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let view = NSApp.keyWindow?.contentView ?? NSApp.windows.first(where: { $0.title == "Голос Норы" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                }
                NSApp.terminate(nil)
            }
            return
        }

        /* Служебно: NORA_VOICE_CHECK=<папка> — синтезировать фразы голосами Silero
           в файлы, без звука, и напечатать время. Проверка движка из приложения. */
        if let dir = ProcessInfo.processInfo.environment["NORA_VOICE_CHECK"] {
            DispatchQueue.global().async {
                print("silero установлен: \(SileroSpeaker.available)")
                for (index, voice) in Monitor.sileroVoices.enumerated() {
                    let started = Date()
                    let done = DispatchSemaphore(value: 0)
                    var ok = false
                    let path = dir + "/silero-\(voice.id).wav"
                    SileroSpeaker.shared.synthesize(
                        "Привет! Я Нора. Сейчас пятнадцать часов, на улице плюс три и лёгкий снег.",
                        speaker: voice.id, rate: "medium", to: path) { result in
                        ok = result
                        done.signal()
                    }
                    done.wait()
                    let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
                    print("\(voice.title): \(ok ? "ок" : "ошибка"), \(size / 1024) КБ, "
                          + String(format: "%.1f с%@", Date().timeIntervalSince(started), index == 0 ? " (с загрузкой модели)" : ""))
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }

        /* Служебно: NORA_VOLUME_CHECK=1 — прочитать громкость системы и записать
           её же обратно (звук не меняется). Проверка ползунка на этом устройстве. */
        if ProcessInfo.processInfo.environment["NORA_VOLUME_CHECK"] != nil {
            let level = nora_audio_volume()
            print("громкость: \(level)")
            if level >= 0 { print("запись той же громкости: \(nora_audio_set_volume(level) == 0 ? "ок" : "ошибка")") }
            NSApp.terminate(nil)
            return
        }

        // NORA_LOCAL_PLAYER_CHECK=<файл> — проверить свой плеер с эквалайзером.
        if let path = ProcessInfo.processInfo.environment["NORA_LOCAL_PLAYER_CHECK"] {
            let url = URL(fileURLWithPath: path)
            let probe = LocalPlayer()
            do {
                try probe.load(url)
                print(String(format: "локальный плеер: длительность %.2f с", probe.duration))
                probe.applyEqualizer(enabled: true, gains: [6, 3, 0, -2, 0])
                probe.volume = 0
                var finished = false
                probe.onFinished = { finished = true }
                probe.play()
                let started = Date()
                while Date().timeIntervalSince(started) < 1.2 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
                print("локальный плеер: сигнал окончания " + (finished ? "пришёл" : "не пришёл"))
                print(String(format: "локальный плеер: позиция %.2f, играет %@",
                             probe.currentTime, probe.isPlaying ? "да" : "нет"))
                probe.pause()
                let pausedAt = probe.currentTime
                print(String(format: "локальный плеер: пауза на %.2f, играет %@",
                             pausedAt, probe.isPlaying ? "да" : "нет"))
                // Пауза не должна считаться концом трека (раньше трек начинался заново).
                finished = false
                let waitStart = Date()
                while Date().timeIntervalSince(waitStart) < 0.6 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
                print("локальный плеер: после паузы сигнал окончания " + (finished ? "ПРИШЁЛ — ошибка" : "не пришёл — верно"))
                probe.play()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                print(String(format: "локальный плеер: продолжил с %.2f (пауза была на %.2f)", probe.currentTime, pausedAt))
                probe.seek(to: 0.5)
                print(String(format: "локальный плеер: после перемотки %.2f", probe.currentTime))
                probe.stop()
            } catch {
                print("локальный плеер: ошибка " + error.localizedDescription)
            }
            NSApp.terminate(nil)
            return
        }

        // NORA_MIC_CHECK=1 — послушать микрофон и напечатать, что слышно.
        if ProcessInfo.processInfo.environment["NORA_MIC_CHECK"] != nil {
            print(micCaptureCheck())
            NSApp.terminate(nil)
            return
        }


        // Служебная проверка темы: NORA_THEME=light или NORA_THEME=dark — только на этот запуск,
        // в настройки человека не записываем.
        if let raw = ProcessInfo.processInfo.environment["NORA_THEME"],
           let mode = Theme.Mode(rawValue: raw) {
            Theme.mode = mode
            Theme.applyAppearance()
        }


        buildMenu()
        let controller = NoraWindowController()
        self.controller = controller
        // Вход по Touch ID или паролю Mac, если включён. Служебные запуски не запираем.
        Monitor.shared.loadMemorySummarySettings()
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }), let window = controller.window {
            AppLock.shared.attach(to: window)
            ClipboardHistoryWatcher.shared.start()
        }

        // Настройки: сказать, что вернули их из копии, и предложить свежие с другого Mac.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if SettingsSync.restoredOnLaunch > 0 {
                    Monitor.shared.toast("Настройки восстановлены из копии: \(SettingsSync.restoredOnLaunch)")
                }
                guard let cloud = SettingsSync.newerCloudBackup else { return }
                let alert = NSAlert()
                alert.messageText = "Настройки с другого Mac"
                alert.informativeText = "В iCloud Drive есть настройки Норы с «\(cloud.host)» от "
                    + "\(friendlyDate(cloud.savedAt).lowercased()). Взять их? Нора перезапустится."
                alert.addButton(withTitle: "Взять")
                alert.addButton(withTitle: "Оставить свои")
                if alert.runModal() == .alertFirstButtonReturn {
                    SettingsSync.apply(cloud)
                    SettingsSync.relaunch()
                } else {
                    SettingsSync.save()
                }
            }
        }

        NotificationCenter.default.addObserver(forName: .noraShowChangelog, object: nil, queue: .main) { [weak self] _ in
            UserDefaults.standard.set("changelog", forKey: "nora_device_section")
            NotificationCenter.default.post(name: .noraDeviceSection, object: "changelog")
            self?.controller?.show(10)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
        }
        NotificationCenter.default.addObserver(forName: .noraOpenScreen, object: nil, queue: .main) { [weak self] note in
            guard let index = note.object as? Int else { return }
            if index == 2, let id = note.userInfo?["noteID"] as? UUID {
                self?.controller?.revealNote(id)
            } else {
                self?.controller?.show(index, settingsTab: note.userInfo?["settingsTab"] as? String)
            }
            if index == 10, let section = note.userInfo?["deviceSection"] as? String {
                NotificationCenter.default.post(name: .noraDeviceSection, object: section)
            }
            self?.controller?.showWindow(nil)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
        }
        // Пункт меню питомца открывает полный экран «Ассистент».
        NotificationCenter.default.addObserver(forName: .noraOpenAssistant, object: nil, queue: .main) { [weak self] _ in
            NSApp.activate(ignoringOtherApps: true)
            self?.controller?.showWindow(nil)
            self?.controller?.window?.makeKeyAndOrderFront(nil)
            self?.controller?.show(9)
        }
        // Смена темы требует пересборки окна: цвета читаются при создании видов.
        // Пересобираем следующим шагом цикла: действие приходит из контрола,
        // который живёт в старом окне, и не должен исчезнуть прямо во время клика.
        Monitor.shared.onThemeChanged = { [weak self] in
            DispatchQueue.main.async { self?.rebuildInterface() }
        }
        // Живая смена своего цвета: перерисовываем аврору и подкраску сайдбара
        // в текущем окне, не пересоздавая его (пересборка на каждый тик
        // палитры ломала выбор). Раньше сайдбар оставался старого цвета.
        Monitor.shared.onBackgroundPainted = { [weak self] in
            DispatchQueue.main.async {
                guard let c = self?.controller else { return }
                c.auroraHost.needsDisplay = true
                c.sidebarMaterialView?.setControlTint(Theme.customSidebar ?? Theme.sidebarTop)
            }
        }
        // Ползунок Liquid Glass: боковая панель перекрашивается сразу.
        NotificationCenter.default.addObserver(forName: .noraGlassChanged, object: nil, queue: .main) { [weak self] _ in
            Monitor.shared.onBackgroundPainted?()
            self?.controller?.sidebarMaterialView?.refreshAppearance()
        }
        controller.showWindow(nil)
        if let content = controller.window?.contentView {
            Motion.reveal(content, rise: 8, duration: 0.28)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Служебно: NORA_LAUNCH_TIMING=1 — сколько от старта до окна и до первого кадра.
        if ProcessInfo.processInfo.environment["NORA_LAUNCH_TIMING"] != nil {
            print(String(format: "запуск: окно через %.0f мс", (CACurrentMediaTime() - launchClock) * 1000))
            DispatchQueue.main.async {
                controller.window?.displayIfNeeded()
                print(String(format: "запуск: первый кадр через %.0f мс", (CACurrentMediaTime() - launchClock) * 1000))
                NSApp.terminate(nil)
            }
        }

        /* Служебно: NORA_PET3D_SNAPSHOT=<папка> — снимки живых 3D-питомцев
           (покой, взгляд, речь, жесты), чтобы глазами проверить модели. */
        if let dir = ProcessInfo.processInfo.environment["NORA_PET3D_SNAPSHOT"] {
            Pet3DSnapshot.captureSet(into: dir) {
                print(Pet3DLog.recent.joined(separator: "\n"))
                NSApp.terminate(nil)
            }
            return
        }

        // Видимость зависит от выбранного образа и переключателя в настройках.
        // Проверке прогулки аватар нужен всегда — даже если он выключен в настройках (их она не меняет).
        let roamCheck = ProcessInfo.processInfo.environment["NORA_PET_ROAM_CHECK"] != nil
        if !PetAccessory.shared.selectedKey.isEmpty,
           roamCheck || (Monitor.shared.petEnabled && PetWindowController.hasVisibleOutfit
                         && ProcessInfo.processInfo.environment["NORA_HIDE_PET"] == nil) {
            // Аватар мог уже появиться из первого опроса (ласка изменилась) — второго не заводим.
            let pet = PetWindowController.live ?? PetWindowController()
            PetWindowController.live = pet
            self.petController = pet
            pet.showPet()
            pet.animate()
            // Служебно: NORA_PET_ROAM_CHECK=1 — невидимая прогулка: кадры экрана, плавность, дошла ли.
            if roamCheck {
                pet.window?.alphaValue = 0.01
                pet.window?.ignoresMouseEvents = true
                pet.runRoamCheck(seconds: 20)
            }
            // Служебно: NORA_PET_REPLY_SNAPSHOT=<файл.png> — реплика Норы с ответами под ней.
            if let file = ProcessInfo.processInfo.environment["NORA_PET_REPLY_SNAPSHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    pet.say("Может, сделаем перерыв на чай?", seconds: 20, replyable: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        if let view = pet.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                        }
                        NSApp.terminate(nil)
                    }
                }
            }
        }

        // Плавное появление окна при запуске. Прозрачность возвращаем принудительно:
        // если окно в этот момент ещё не на экране, анимация не срабатывает и Нора
        // остаётся невидимой, хотя живёт.
        if let window = controller.window {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                window.alphaValue = 1
            } else {
                window.alphaValue = 0
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.20
                    window.animator().alphaValue = 1
                }, completionHandler: {
                    window.alphaValue = 1
                })
            }
        }

        /* Служебная проверка размера окна: NORA_WINDOW_TRACE=1 — пройти по всем экранам
           и напечатать ширину окна на каждом. Нужна, чтобы убедиться, что при переключении
           разделов размер окна не меняется. Работает в обычном запуске, без снимков. */
        if ProcessInfo.processInfo.environment["NORA_WINDOW_TRACE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let controller = self.controller else { return }
                var widths: [Int] = []
                for index in 0..<controller.screenCount {
                    controller.show(index)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                    let frame = controller.window?.frame ?? .zero
                    widths.append(Int(frame.width))
                    print("окно на экране \(index): \(Int(frame.width))x\(Int(frame.height))")
                }
                let unique = Set(widths)
                print(unique.count == 1
                      ? "ИТОГ: размер окна одинаковый на всех экранах — \(widths.first ?? 0)"
                      : "ИТОГ: размер окна разный — \(unique.sorted())")
                NSApp.terminate(nil)
            }
        }

        /* Служебный режим: NORA_SNAPSHOT_DIR=<папка> — снять все экраны в PNG
           и выйти. Нужен, чтобы проверять вид без снятия экрана системой. */
        // Служебно: NORA_REFRESH_TIMING=1 — сколько миллисекунд обновляется каждый экран.
        if ProcessInfo.processInfo.environment["NORA_REFRESH_TIMING"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                controller.timeRefreshes()
                NSApp.terminate(nil)
            }
        }
        if let dir = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_DIR"] {
            print("launch window=\(Int(controller.window?.frame.width ?? 0))x\(Int(controller.window?.frame.height ?? 0))")
            // Служебно: NORA_SNAPSHOT_PLAY=1 — включить первый плейлист из сервиса, чтобы снять плеер во время игры.
            if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_PLAY"] != nil,
               let index = Monitor.shared.playlists.firstIndex(where: { $0.isImported }) {
                print(Monitor.shared.playPlaylist(at: index))
            }
            // Служебно: NORA_SNAPSHOT_WAIT=<секунды> — подождать загрузку из сети перед снимками.
            let wait = Double(ProcessInfo.processInfo.environment["NORA_SNAPSHOT_WAIT"] ?? "") ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 + wait) {
                guard let window = controller.window else { return }
                // Фиксируем кадр: иначе система ужимает окно под экран и снимки «плывут».
                let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
                var width = min(1200, visible.width - 20)
                var height = min(800, visible.height - 20)
                // Служебно: NORA_SNAPSHOT_SIZE=760x700 — снять окно узкого размера.
                if let raw = ProcessInfo.processInfo.environment["NORA_SNAPSHOT_SIZE"] {
                    let parts = raw.lowercased().split(separator: "x").compactMap { Double($0) }
                    if parts.count == 2 { width = parts[0]; height = parts[1] }
                }
                // Снимок должен быть ровно заданного размера: снятое ранее окно
                // запоминается минимальным, и окно не давало себя сузить.
                window.contentMinSize = NSSize(width: 600, height: 400)
                window.setFrame(NSRect(x: visible.minX + 10, y: visible.minY + 10,
                                       width: width, height: height), display: true)
                print("snapshot frame: \(Int(width))x\(Int(height)), экран \(Int(visible.width))x\(Int(visible.height))")

                // Служебно: NORA_SIDEBAR_DRAG=1 — меню в режиме правки с пунктом посреди перетаскивания.
                if ProcessInfo.processInfo.environment["NORA_SIDEBAR_DRAG"] != nil {
                    controller.previewSidebarDrag()
                }
                // Служебно: NORA_SNAPSHOT_VOICE=1 — показать на «Ассистенте»
                // услышанную фразу и ответ Норы (фраза без побочных действий).
                if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_VOICE"] != nil {
                    Monitor.shared.handleTranscript("который час")
                }

                // Служебно: NORA_SNAPSHOT_ONLY=1,9 — снять только эти экраны.
                let only = Set((ProcessInfo.processInfo.environment["NORA_SNAPSHOT_ONLY"] ?? "")
                    .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
                for index in 0..<controller.screenCount where only.isEmpty || only.contains(index) {
                    let target = NSRect(x: visible.minX + 10, y: visible.minY + 10,
                                        width: width, height: height)
                    controller.show(index)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                    window.setFrame(target, display: true)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                    window.setFrame(target, display: true)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let size = window.contentView?.bounds.size ?? .zero
                    controller.dumpSnapshot(to: dir + "/screen-\(index).png")
                    if ProcessInfo.processInfo.environment["NORA_DEBUG_GROW"] != nil, abs(window.frame.height - target.height) > 2
                        || abs(window.frame.width - target.width) > 2 {
                        let axis: NSLayoutConstraint.Orientation = abs(window.frame.height - target.height) > 2 ? .vertical : .horizontal
                        for c in window.contentView?.constraintsAffectingLayout(for: axis) ?? [] { print("  РОСТ: \(c)") }
                        if let screen = controller.currentScreenForDebug {
                            func walk(_ v: NSView, _ depth: Int) {
                                guard depth < 6 else { return }
                                let w = v.fittingSize.width
                                if w > 300 { print("  ШИРЕ: \(String(repeating: " ", count: depth))\(type(of: v)) \(Int(w)) \((v as? NSTextField)?.stringValue.prefix(30) ?? "")") }
                                v.subviews.forEach { walk($0, depth + 1) }
                            }
                            walk(screen, 0)
                        }
                    }
                    print("screen-\(index): content=\(Int(size.width))x\(Int(size.height)) window=\(Int(window.frame.width))x\(Int(window.frame.height))")
                }

                // Проверка полноэкранного режима: раньше именно здесь
                // по краям проступали чёрные полосы.
                if ProcessInfo.processInfo.environment["NORA_SNAPSHOT_FULLSCREEN"] != nil {
                    window.toggleFullScreen(nil)
                    RunLoop.current.run(until: Date().addingTimeInterval(1.8))
                    controller.show(0)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                    window.contentView?.layoutSubtreeIfNeeded()
                    let size = window.contentView?.bounds.size ?? .zero
                    controller.dumpSnapshot(to: dir + "/fullscreen-0.png")
                    let isFull = window.styleMask.contains(.fullScreen)
                    print("fullscreen: content=\(Int(size.width))x\(Int(size.height)) режим=\(isFull ? "полный экран" : "окно")")
                }

                NSApp.terminate(nil)
            }
        }

        /* Служебный прогон: NORA_STRESS=<секунды> — держит приложение открытым
           заданное время, считает опросы ядра и следит за памятью. Нужен, чтобы
           говорить о расходе и утечках числами, а не на словах. */
        if let raw = ProcessInfo.processInfo.environment["NORA_STRESS"],
           let seconds = Double(raw) {
            runStressTest(seconds: seconds)
        }
    }

    /// Сколько памяти занимает процесс, в мегабайтах.
    private func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size
                                           / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / 1_048_576
    }

    private func runStressTest(seconds: Double) {
        let monitor = Monitor.shared
        let inBackground = !NSApp.isActive

        print("прогон \(Int(seconds)) с, окно \(inBackground ? "в фоне" : "активно")")
        let started = Date()
        let samplesStart = monitor.sampleCount
        let queriesStart = monitor.nowPlayingQueries

        /* Память снимаем отрезками: за первую минуту процесс прогревается
           (кэши, шрифты, буферы сети), и рост тут — не утечка. Смотрим,
           что происходит во второй половине прогона. */
        var memory: [(time: Double, mb: Double)] = [(0, residentMemoryMB())]
        var elapsed: Double = 0
        while elapsed < seconds {
            RunLoop.current.run(until: Date().addingTimeInterval(min(10, seconds - elapsed)))
            elapsed = Date().timeIntervalSince(started)
            memory.append((elapsed, residentMemoryMB()))
        }

        let samples = monitor.sampleCount - samplesStart
        let queries = monitor.nowPlayingQueries - queriesStart
        let first = memory.first?.mb ?? 0
        let middle = memory[memory.count / 2].mb
        let last = memory.last?.mb ?? 0

        print("память по отрезкам: " + memory
            .map { String(format: "%.0fс=%.1fМБ", $0.time, $0.mb) }
            .joined(separator: "  "))
        print(String(format: "опросов ядра: %d за %.0f с — %.2f в секунду", samples, elapsed, Double(samples) / elapsed))
        print("обращений к чужому плееру: \(queries)")
        print(String(format: "память: старт %.1f МБ, середина %.1f МБ, конец %.1f МБ", first, middle, last))
        print(String(format: "рост во второй половине: %+.2f МБ", last - middle))
        print(last - middle < 3
              ? "ИТОГ: во второй половине память не росла — утечек не видно"
              : "ИТОГ: во второй половине память росла — стоит присмотреться")
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // Недосохранённые секунды прослушивания не теряем при выходе.
    func applicationWillTerminate(_ notification: Notification) {
        Monitor.shared.playlistWrites.flush()
        controller?.assistantDraft?.flush()
        if !DeveloperPreview.isEnabled { CrashReport.markCleanExit() }
        Monitor.shared.saveListening()
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
            SettingsSync.save()
        }
    }
    /// Смена темы: цвета читаются при создании видов, поэтому окно собирается
    /// заново, а раздел, на котором стоял пользователь, сохраняется.
    private func rebuildInterface() {
        guard let old = controller else { return }
        let index = old.currentIndex
        Monitor.shared.resetObservers()
        old.close()
        let fresh = NoraWindowController(sectionHistory: old.sectionHistory, assistantDraft: old.assistantDraft)
        controller = fresh
        fresh.showWindow(nil)
        fresh.show(index)
    }

    /// Прогон операций со списками и отмены. Печатает «ок»/«ПРОВАЛ» по шагам,
    /// чтобы проверка была видимой, а не на словах.
    /// Служебная проверка распознавания по готовому файлу.
    /// Печатает итог и выходит — окно не открывается.
    private func runSpeechCheck(path: String) {
        guard #available(macOS 26, *) else {
            print("распознавание: нужна macOS 26 или новее")
            NSApp.terminate(nil)
            return
        }
        final class Box { var done = false; var modern = ""; var server = ""; var onDevice = "" }
        let box = Box()
        let url = URL(fileURLWithPath: path)

        // Разрешение спрашиваем и ждём, не блокируя главный поток.
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in }
            let limit = Date().addingTimeInterval(20)
            while SFSpeechRecognizer.authorizationStatus() == .notDetermined && Date() < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
        print("разрешение на распознавание: \(SFSpeechRecognizer.authorizationStatus().rawValue)"
              + " (3 — разрешено)")

        Task {
            let modern = await SpeechTranscriber.supportedLocales
            print("движок SpeechAnalyzer: локалей \(modern.count), русский = "
                  + (modern.contains { $0.identifier.hasPrefix("ru") } ? "есть" : "нет"))
            let legacy = SFSpeechRecognizer.supportedLocales()
            print("SFSpeechRecognizer: локалей \(legacy.count), русский = "
                  + (legacy.contains { $0.identifier.hasPrefix("ru") } ? "есть" : "нет"))

            do {
                box.modern = try await transcribeAudioFile(url)
            } catch {
                box.modern = "ошибка: " + error.localizedDescription
            }
            box.server = await legacyTranscribeFile(url, onDevice: false)
            box.onDevice = await legacyTranscribeFile(url, onDevice: true)
            box.done = true
        }

        let deadline = Date().addingTimeInterval(240)
        while !box.done && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        print("новый движок по файлу: " + (box.modern.isEmpty ? "(пусто)" : box.modern))
        print("старый движок через сервер: " + (box.server.isEmpty ? "(пусто)" : box.server))
        print("старый движок на устройстве: " + (box.onDevice.isEmpty ? "(пусто)" : box.onDevice))
        NSApp.terminate(nil)
    }

    private func runSelfTest() {
        let monitor = Monitor.shared
        var failures = 0

        func check(_ name: String, _ ok: Bool) {
            if !ok { failures += 1 }
            print((ok ? "ок      " : "ПРОВАЛ  ") + name)
        }

        check("история чатов: копия восстанавливает повреждённый файл",
              chatArchiveBackupRecoveryCheck())
        check("голос: локальный движок Whisper собран",
              WhisperSpeech.executableURL.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false)

        if InterfaceLayout.active == .pistachio {
            check("оформление: шесть видов обзора и четыре состояния Норы",
                  PistachioStyle.allCases.count == 6 && NoraFlowState.allCases.count == 4)
            let bundled = MainActor.assumeIsolated {
                Pistachio.landscape != nil && ["CalendarDays", "MessageCircle", "Mic", "FileText", "LayoutGrid"]
                    .allSatisfy { Pistachio.icon($0) != nil }
            }
            check("оформление: фон и значки внутри приложения", bundled)
        }

        // Заметки
        let notesBefore = monitor.notes.count
        monitor.addNote("проверка отмены")
        check("заметка добавилась", monitor.notes.count == notesBefore + 1)
        monitor.removeNote(at: 0)
        check("заметка удалилась", monitor.notes.count == notesBefore)
        monitor.undo()
        check("⌘Z вернул заметку",
              monitor.notes.count == notesBefore + 1 && monitor.notes.first == "проверка отмены")
        monitor.removeNote(at: 0)

        // Покупки
        let shopBefore = monitor.shopping.count
        monitor.addShopItem("проверка покупки")
        check("покупка добавилась", monitor.shopping.count == shopBefore + 1)
        monitor.removeShopItem(shopBefore)
        check("покупка вычеркнута", monitor.shopping.count == shopBefore)
        monitor.undo()
        check("⌘Z вернул покупку",
              monitor.shopping.count == shopBefore + 1
                  && monitor.shopping.last?.name == "проверка покупки")
        monitor.removeShopItem(shopBefore)

        // Дела
        monitor.addTodo("проверка дела", due: Date().addingTimeInterval(3600), priority: 2)
        let todosWithTest = monitor.todos.count
        if let index = monitor.todos.firstIndex(where: { $0.text == "проверка дела" }) {
            monitor.removeTodo(index)
        }
        check("дело удалилось", monitor.todos.count == todosWithTest - 1)
        monitor.undo()
        check("⌘Z вернул дело", monitor.todos.contains { $0.text == "проверка дела" })
        if let index = monitor.todos.firstIndex(where: { $0.text == "проверка дела" }) {
            monitor.removeTodo(index)
        }

        // Таймеры
        let timersBefore = monitor.timers.count
        monitor.addTimer(title: "проверка таймера", seconds: 60)
        check("таймер добавился", monitor.timers.count == timersBefore + 1)
        monitor.removeTimer(timersBefore)
        check("таймер удалился", monitor.timers.count == timersBefore)
        monitor.undo()
        check("⌘Z вернул таймер", monitor.timers.contains { $0.title == "проверка таймера" })
        if let index = monitor.timers.firstIndex(where: { $0.title == "проверка таймера" }) {
            monitor.removeTimer(index)
        }

        // Отмена на пустом месте не должна ломаться.
        // Стек чистим через clearUndo, а не через undo: undo возвращает удалённое
        // и обратно уже не убирает — из-за этого заметки само-проверки оставались.
        monitor.clearUndo()
        check("отмена на пустом стеке безопасна", monitor.undo() == nil)

        // Парсер конвертера
        check("конвертер: 5 км в мили", monitor.convert("5 км в мили").contains("3.10"))
        check("конвертер: понятная подсказка на мусор",
              monitor.convert("привет").contains("Формат"))

        // Поиск по спискам
        let sample = ["купить хлеб", "позвонить маме", "хлеб на завтра"]
        check("поиск находит совпадения",
              Monitor.filterIndices(sample, query: "хлеб") { $0 }.count == 2)
        check("поиск без запроса отдаёт всё",
              Monitor.filterIndices(sample, query: "   ") { $0 }.count == 3)
        check("поиск не зависит от регистра",
              Monitor.filterIndices(sample, query: "ХЛЕБ") { $0 }.count == 2)
        check("поиск сохраняет исходный номер",
              Monitor.filterIndices(sample, query: "маме") { $0 }.first?.0 == 1)
        check("поиск ничего не находит на мусор",
              Monitor.filterIndices(sample, query: "нет-такого") { $0 }.isEmpty)
        check("поиск по пустому списку безопасен",
              Monitor.filterIndices([String](), query: "хлеб") { $0 }.isEmpty)

        // Будильник: подъём громкости не должен трогать систему без нужды
        let volumeBefore = monitor.volume
        check("громкость читается", volumeBefore >= 0 && volumeBefore <= 1)

        // Подсказки при наведении и подписи для VoiceOver
        let probeButton = makePillButton("Проверка", symbol: "checkmark",
                                         target: NSApp, action: #selector(NSApplication.terminate(_:)))
        check("у кнопки есть подсказка", probeButton.toolTip == "Проверка")
        check("у кнопки есть подпись доступности", probeButton.accessibilityLabel() == "Проверка")

        let probeField = InputRow(placeholder: "Проверка поля")
        check("у поля ввода есть подпись", probeField.field.accessibilityLabel() == "Проверка поля")

        let probeCircle = makeCircleButton("play.fill", diameter: 38, title: "Воспроизведение",
                                           target: NSApp, action: #selector(NSApplication.terminate(_:)))
        check("у круглой кнопки есть подсказка", probeCircle.toolTip == "Воспроизведение")

        let probeToggle = ToggleRow(title: "Проверка переключателя", symbol: "checkmark",
                                    isOn: false) { _ in }
        check("у переключателя есть подпись",
              probeToggle.toggle.accessibilityLabel() == "Проверка переключателя")

        let probeSkeleton = SkeletonView(rows: 4, height: 12)
        check("заглушка загрузки собралась", probeSkeleton.subviews.count == 1)

        let probeRow = SettingsRowView(symbol: "gear", title: "Строка", subtitle: "пояснение") {}
        check("у строки настроек есть подсказка",
              probeRow.toolTip == "Строка — пояснение")

        // Светлая и тёмная темы. Выбор человека запоминаем и в конце возвращаем.
        let themeKey = InterfaceLayout.active.appearanceKey("nora_theme")
        let savedTheme = UserDefaults.standard.string(forKey: themeKey)
        let originalMode = Theme.mode
        Theme.setMode(.dark)
        let darkText = Theme.text
        let darkBg = Theme.bg
        Theme.setMode(.light)
        // Задан свой цвет фона — текст и плёнка по его яркости, тема их не меняет (иначе буквы терялись).
        let ownBackground = Theme.customBackgroundIsLight != nil
        check("светлая тема меняет цвет текста", Theme.text != darkText || ownBackground)
        check("светлая тема меняет фон", Theme.bg != darkBg || ownBackground)
        check("свой фон: текст одинаково читается в обеих темах", !ownBackground || Theme.text == darkText)
        check("выбор темы сохраняется",
              UserDefaults.standard.string(forKey: themeKey) == "light")
        // Со своим цветом фона обе темы берут его — сравнивать яркость тогда незачем.
        check("светлая тема светлее тёмной",
              Theme.bg.brightnessComponent > darkBg.brightnessComponent
                  || Theme.background == .custom)
        Theme.setMode(.dark)
        check("тёмная тема возвращает прежний цвет", Theme.text == darkText)
        check("тёмная тема запомнилась",
              UserDefaults.standard.string(forKey: themeKey) == "dark")
        Theme.mode = originalMode
        if let savedTheme { UserDefaults.standard.set(savedTheme, forKey: themeKey) }
        else { UserDefaults.standard.removeObject(forKey: themeKey) }
        Theme.applyAppearance()

        // Уведомления: выключенный переключатель должен молчать
        let savedNotifications = monitor.notificationsEnabled
        monitor.notificationsEnabled = false
        check("уведомления выключаются", monitor.notificationsEnabled == false)
        monitor.notificationsEnabled = true
        check("уведомления включаются", monitor.notificationsEnabled == true)
        monitor.notificationsEnabled = savedNotifications

        // Значок приложения лежит в бандле и объявлен в Info.plist
        let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns")
        check("значок приложения на месте", iconPath != nil)
        check("значок объявлен в Info.plist",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "AppIcon")

        // Данные проекта Норы: факты, заметки и напоминания из папки data
        monitor.reloadProjectData()
        check("папка data проекта найдена", monitor.noraDataPath != nil)
        check("заметки Норы прочитались", !monitor.noraNotes.isEmpty)
        check("факты Норы прочитались", !monitor.memoryFacts.isEmpty)

        // Копия данных: выгружаем в файл и читаем обратно
        let backupURL = URL(fileURLWithPath: NSTemporaryDirectory() + "nora-backup-check.json")
        monitor.addNote("проверка копии")
        let notesWithProbe = monitor.notes.count
        do {
            try monitor.writeBackup(to: backupURL)
            check("копия записалась в файл", FileManager.default.fileExists(atPath: backupURL.path))
            if let index = monitor.notes.firstIndex(of: "проверка копии") {
                monitor.removeNote(at: index)
            }
            check("до импорта заметка удалена", monitor.notes.count == notesWithProbe - 1)
            let restored = try monitor.readBackup(from: backupURL)
            check("импорт прочитал копию", restored.notes.count == notesWithProbe)
            check("заметка вернулась из копии", monitor.notes.contains("проверка копии"))
        } catch {
            check("копия данных: \(error.localizedDescription)", false)
        }
        if let index = monitor.notes.firstIndex(of: "проверка копии") {
            monitor.removeNote(at: index)
        }
        try? FileManager.default.removeItem(at: backupURL)

        // Разбор RSS-ленты
        let feed = """
        <rss><channel>
        <item><title>Первая новость</title><link>https://example.com/1</link></item>
        <item><title><![CDATA[Вторая &amp; важная]]></title><link>https://example.com/2</link></item>
        <item><link>https://example.com/3</link></item>
        </channel></rss>
        """
        let parsed = Monitor.parseFeed(feed)
        check("RSS: заголовки разобраны", parsed.count == 2)
        check("RSS: первый заголовок верный", parsed.first?.title == "Первая новость")
        check("RSS: ссылка верная", parsed.first?.link == "https://example.com/1")
        check("RSS: CDATA и амперсанд раскрыты", parsed.last?.title == "Вторая & важная")
        check("RSS: запись без заголовка пропущена", !parsed.contains { $0.title.isEmpty })
        check("RSS: пустой текст безопасен", Monitor.parseFeed("").isEmpty)
        check("RSS: обычный текст безопасен", Monitor.parseFeed("это не лента").isEmpty)
        check("RSS: ограничение количества работает", Monitor.parseFeed(feed, limit: 1).count == 1)

        // Адрес погоды
        check("погода: русский город даёт адрес", Monitor.weatherURL(city: "Москва") != nil)
        check("погода: город с пробелом даёт адрес",
              Monitor.weatherURL(city: "Нижний Новгород") != nil)
        let weatherAddress = Monitor.weatherURL(city: "Москва")?.absoluteString ?? ""
        check("погода: адрес ведёт на wttr.in", weatherAddress.contains("wttr.in"))
        let meteo = #"{"timezone":"Europe/Moscow","current":{"temperature_2m":0.4,"apparent_temperature":-2.4,"relative_humidity_2m":100,"weather_code":45,"wind_speed_10m":1.35,"wind_direction_10m":42,"pressure_msl":1029.2,"visibility":100.0,"uv_index":0.0},"hourly":{"time":["2026-11-02T00:00","2026-11-02T01:00","2026-11-02T02:00","2026-11-02T03:00"],"temperature_2m":[1,1,0,0],"weather_code":[3,3,45,45],"precipitation_probability":[0,0,5,5]},"daily":{"time":["2026-11-02"],"temperature_2m_min":[-1.2],"temperature_2m_max":[2.6],"weather_code":[45],"sunrise":["2026-11-02T07:37"],"sunset":["2026-11-02T16:31"]}}"#
        let meteoReport = WeatherReport.parseOpenMeteo(Data(meteo.utf8), city: "Москва")
        check("погода: запасной Open-Meteo разбирается",
              meteoReport?.temp == 0 && meteoReport?.description == "Туман" && meteoReport?.windDirection == "СВ"
                  && meteoReport?.pressure == 772 && meteoReport?.days.first?.hours.count == 2
                  && meteoReport?.days.first?.sunrise == "07:37")
        check("погода: в адресе есть формат ответа", weatherAddress.contains("format"))

        // Сведения о программе
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        check("версия приложения известна", !(version ?? "").isEmpty)
        check("имя приложения задано",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String == "Nora")

        // Голос: разбор просьбы (без побочных действий — только ответы)
        check("голос: на приветствие отвечает",
              monitor.answer(for: "привет").lowercased().contains("слушаю"))
        check("голос: на вопрос о времени отвечает",
              monitor.answer(for: "который час").contains("Сейчас"))
        check("Умный дом — плитки и состояние", HomeScreen.check())
        check("Умный дом — адрес сервера",
              HomeConnection.validate("http://127.0.0.1:8100") != nil &&
              HomeConnection.validate("http://nora.local") == nil &&
              !HomeLight.valid("lock.door"))
        check("⌘K — таймер без предлога", QuickPhrase.parse("таймер 10 минут") == .timer(600))
        check("⌘K — напоминание с запросом текста", QuickPhrase.parse("напомни завтра в 9") != nil)
        check("⌘K — нет действий из цитат", QuickPhrase.parse("что значит таймер 10 минут") == nil)
        check("голос: число цифрами понимает",
              LocalRequest.parse("таймер на 15 минут") == .timer(900))
        check("голос: число словом понимает",
              LocalRequest.parse("таймер на десять минут") == .timer(600))
        check("голос: уточняет длительность таймера",
              LocalRequest.parse("поставь таймер") == .clarify(.timer))
        check("голос: непонятную просьбу называет честно",
              monitor.answer(for: "абракадабра").contains("Не поняла"))
        check("голос: русский голос установлен",
              AVSpeechSynthesisVoice(language: "ru-RU") != nil)

        // Копия настроек: пишется в файл и читается обратно без потерь.
        do {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("nora-settings-test.plist")
            let saved = SettingsSync.save(to: file)
            let backup = SettingsSync.read(file)
            check("настройки: копия записывается", saved > 0)
            check("настройки: копия читается со всеми параметрами", backup?.settings.count == saved)
            check("настройки: служебные отметки в копию не попадают",
                  backup?.settings.keys.contains("nora_settings_saved_at") == false)
            check("настройки: чужой файл не принимается за копию",
                  SettingsSync.read(URL(fileURLWithPath: "/etc/hosts")) == nil)
            try? FileManager.default.removeItem(at: file)
            print("настройки: параметров \(saved), iCloud Drive " + (SettingsSync.iCloudFolder == nil ? "не включён" : "есть"))
        }

        // Жесты: искусственные руки — встроенные жесты, обучение и устойчивость.
        do {
            /// Рука: какие пальцы выпрямлены и куда смотрит большой.
            func hand(_ open: [Bool], thumb: CGFloat = 0, jitter: CGFloat = 0) -> Hand {
                let wrist = CGPoint(x: 0.5, y: 0.3)
                func j() -> CGFloat { CGFloat.random(in: -jitter...jitter) }
                var points = [wrist]
                // Большой: thumb > 0 — вверх, < 0 — вниз, 0 — прижат.
                if thumb != 0 {
                    let dir: CGFloat = thumb > 0 ? 1 : -1
                    points += [CGPoint(x: 0.47, y: 0.32 + 0.02 * dir), CGPoint(x: 0.45, y: 0.3 + 0.06 * dir),
                               CGPoint(x: 0.45, y: 0.3 + 0.1 * dir), CGPoint(x: 0.45 + j(), y: 0.3 + 0.15 * dir + j())]
                } else {
                    points += [CGPoint(x: 0.48, y: 0.32), CGPoint(x: 0.49, y: 0.34), CGPoint(x: 0.5, y: 0.35),
                               CGPoint(x: 0.51, y: 0.36)]
                }
                for (index, isOpen) in open.enumerated() {
                    let x = 0.47 + CGFloat(index) * 0.025
                    let lengths: [CGFloat] = isOpen ? [0.1, 0.15, 0.19, 0.23] : [0.1, 0.13, 0.11, 0.09]
                    for length in lengths { points.append(CGPoint(x: x + j(), y: wrist.y + length + j())) }
                }
                return Hand(points: points, isLeft: false)
            }
            check("жесты: 👍 узнаётся", BuiltInGesture.detect(hand([false, false, false, false], thumb: 1)) == .thumbsUp)
            check("жесты: 👎 узнаётся", BuiltInGesture.detect(hand([false, false, false, false], thumb: -1)) == .thumbsDown)
            check("жесты: ладонь — не служебный жест", BuiltInGesture.detect(hand([true, true, true, true])) == nil)

            let palm = (0..<12).map { _ in GestureFeatures.vector([hand([true, true, true, true], jitter: 0.004)]) }
            let fist = (0..<12).map { _ in GestureFeatures.vector([hand([false, false, false, false], jitter: 0.004)]) }
            let book = GestureBook(signs: [])
            book.teach("привет", samples: palm)
            book.teach("а", samples: fist)
            check("жесты: выученная ладонь узнаётся",
                  book.classify(GestureFeatures.vector([hand([true, true, true, true], jitter: 0.004)]))?.sign.phrase == "привет")
            check("жесты: буква дактиля помечена как буква", book.signs.first { $0.phrase == "а" }?.isLetter == true)
            check("жесты: незнакомый жест не угадывается",
                  book.classify(GestureFeatures.vector([hand([true, true, false, false]), hand([true, false, false, false])])) == nil)

            let recognizer = GestureRecognizer(book: book)
            var events: [GestureRecognizer.Event] = []
            var time: TimeInterval = 0
            func show(_ hands: [Hand], frames: Int) {
                for _ in 0..<frames {
                    time += 1.0 / 15
                    if let event = recognizer.feed(hands, time: time).event { events.append(event) }
                }
            }
            show([hand([true, true, true, true])], frames: 20)
            check("жесты: удержанный жест засчитан один раз", events == [.word("привет", letter: false)])
            show([], frames: 6)
            show([hand([true, true, true, true])], frames: 10)
            check("жесты: после паузы тот же жест засчитан снова", events.count == 2)
            show([hand([false, false, false, false], thumb: 1)], frames: 12)
            check("жесты: удержанный 👍 — команда «отправить»", events.last == .control(.thumbsUp))
        }

        // Умная память: разбор фраз — без записи в настоящую память.
        check("память: «запомни, что…»", MemoryParser.intent("Запомни, что я люблю кофе") == .remember("я люблю кофе"))
        check("память: «меня зовут» запоминается само", MemoryParser.intent("меня зовут Аня") == .remember("меня зовут аня"))
        check("память: «что ты обо мне знаешь»", MemoryParser.intent("Что ты обо мне знаешь?") == .recall(nil))
        check("память: «забудь про кофе»", MemoryParser.intent("забудь про кофе") == .forget("кофе"))
        check("память: просьба не считается фактом", MemoryParser.intent("мне нужно купить хлеб") == nil
                  && MemoryParser.intent("открой ютуб") == nil)
        check("память: от первого лица — в запись", MemoryParser.phrase("я люблю кофе") == "Любит кофе"
                  && MemoryParser.phrase("мой день рождения 12 мая") == "День рождения 12 мая")
        check("память: разделы по смыслу", MemoryCategory.guess("я люблю горы") == .likes
                  && MemoryCategory.guess("маму зовут Лена") == .people
                  && MemoryCategory.guess("день рождения 12 мая") == .dates)
        check("память: имя из записи", MemoryParser.name(in: [MemoryItem(id: "1", text: "Зовут аня", category: "person",
                                                                          created: Date(), source: "голос")]) == "Аня")

        // Яндекс Музыка: ссылки и разбор ответа — без сети.
        check("яндекс: ссылка на плейлист пользователя",
              YandexMusic.source(from: "https://music.yandex.ru/users/yamusic-top/playlists/1076")
                  == .userPlaylist(owner: "yamusic-top", kind: "1076"))
        check("яндекс: новая ссылка на плейлист",
              YandexMusic.source(from: "music.yandex.ru/playlists/lk.abc-123?utm_source=x") == .playlist(uuid: "lk.abc-123"))
        check("яндекс: альбом и чужие ссылки", YandexMusic.source(from: "https://music.yandex.ru/album/42") == .album(id: "42")
                  && YandexMusic.source(from: "https://youtube.com/playlist?list=1") == nil)
        let yandexSample = Data(#"{"result":{"title":"Тест","cover":{"uri":"avatars.yandex.net/x/%%"},"tracks":[{"id":"1","track":{"id":"7","title":"Песня","durationMs":150000,"coverUri":"avatars.yandex.net/c/%%","artists":[{"name":"А"},{"name":"Б"}],"albums":[{"id":9}]}}]}}"#.utf8)
        let parsedPlaylist = YandexMusic.parse(yandexSample, album: false)
        check("яндекс: плейлист разобран", parsedPlaylist?.title == "Тест" && parsedPlaylist?.tracks.count == 1
                  && parsedPlaylist?.tracks.first?.artists == "А, Б" && parsedPlaylist?.tracks.first?.duration == 150
                  && parsedPlaylist?.tracks.first?.webURL == "https://music.yandex.ru/album/9/track/7"
                  && parsedPlaylist?.coverURL == "https://avatars.yandex.net/x/1000x1000")

        let incompleteYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":2,"tracks":[{"track":{"id":7,"title":"Песня"}}]}}"#.utf8)
        let yandexError = Data(#"{"result":{"error":"not-found","id":42}}"#.utf8)
        let emptyYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":0,"tracks":[]}}"#.utf8)
        let directYandex = Data(#"{"result":{"title":"Мне нравится","trackCount":1,"tracks":[{"id":7,"title":"Песня"}]}}"#.utf8)
        check("яндекс: ошибка и неполный ответ не считаются плейлистом",
              YandexMusic.parse(incompleteYandex, album: false) == nil
                  && YandexMusic.parse(yandexError, album: true) == nil)
        check("яндекс: настоящий пустой плейлист отличим от ошибки, допустимы прямые треки",
              YandexMusic.parse(emptyYandex, album: false)?.tracks.count == 0
                  && YandexMusic.parse(directYandex, album: false)?.tracks.first?.webURL
                    == "https://music.yandex.ru/track/7")

        // Импорт из трёх сервисов: ссылки узнаются, страницы Spotify и SoundCloud разбираются без сети.
        check("импорт: сервис по ссылке",
              MusicImport.service(for: "https://open.spotify.com/intl-ru/playlist/37i9dQ?si=1") == .spotify
                  && MusicImport.spotifySource("spotify:album:4aaw")?.kind == "album"
                  && MusicImport.service(for: "https://soundcloud.com/forss/sets/soulhack") == .soundcloud
                  && MusicImport.service(for: "on.soundcloud.com/abc") == .soundcloud
                  && MusicImport.service(for: "music.yandex.ru/users/yamusic-top/playlists/1076") == .yandex
                  && MusicImport.yandexProfile("https://music.yandex.ru/users/someone/playlists") == "someone"
                  && MusicImport.yandexProfile("https://music.yandex.ru/users/someone/playlists/3") == nil
                  && MusicImport.service(for: "https://youtube.com/playlist?list=1") == nil)
        let spotifySample = Data(#"<html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"type":"playlist","name":"Хиты","coverArt":{"sources":[{"url":"https://i.scdn.co/image/x"}]},"trackList":[{"uri":"spotify:track:7bx","title":"Loser","subtitle":"Tame\u00a0Impala, Kid","duration":223069,"isPlayable":true}]}}}}}}</script></html>"#.utf8)
        let spotify = MusicImport.parseSpotify(spotifySample)
        check("импорт: Spotify разобран", spotify?.title == "Хиты" && spotify?.tracks.count == 1
                  && spotify?.tracks.first?.webURL == "https://open.spotify.com/track/7bx"
                  && spotify?.tracks.first?.artists == "Tame Impala, Kid" && spotify?.coverURL == "https://i.scdn.co/image/x")
        let cloudSample = Data(#"<script>window.__sc_hydration = [{"hydratable":"playlist","data":{"title":"Soulhack","track_count":3,"artwork_url":"https://i1.sndcdn.com/a-large.jpg","tracks":[{"title":"City Ports","permalink_url":"https://soundcloud.com/forss/city-ports","duration":142000,"user":{"username":"Forss"},"artwork_url":"https://i1.sndcdn.com/t-large.jpg"},{"id":2},{"id":3}]}}];</script>"#.utf8)
        let cloud = MusicImport.parseSoundCloudPage(cloudSample)
        check("импорт: SoundCloud разобран и честно говорит, что не всё", cloud?.title == "Soulhack"
                  && cloud?.tracks.first?.artists == "Forss" && cloud?.tracks.first?.duration == 142
                  && cloud?.coverURL == "https://i1.sndcdn.com/a-t500x500.jpg" && cloud?.note?.contains("1 из 3") == true)
        check("импорт: одна ссылка на один плейлист, как её ни скопировали",
              MusicImport.canonical("https://open.spotify.com/intl-ru/playlist/37i9?si=abc")
                  == MusicImport.canonical("spotify:playlist:37i9")
                  && MusicImport.canonical("m.soundcloud.com/forss/sets/soulhack?utm_source=x")
                      == MusicImport.canonical("https://soundcloud.com/forss/sets/soulhack")
                  && MusicImport.canonical("music.yandex.ru/users/a/playlists/3?utm=1")
                      == "https://music.yandex.ru/users/a/playlists/3")
        check("импорт: трек Яндекса узнаётся, «/» в поиске не ломает адрес",
              MusicImport.service(for: "https://music.yandex.ru/album/9/track/7") == .yandex
                  && MusicService.spotify.searchURL("AC/DC Back")?.absoluteString == "https://open.spotify.com/search/AC%2FDC%20Back")
        check("ключ SoundCloud — отдельно от ключей API",
              KeyPaste.candidates(for: String(repeating: "a", count: 32) + ":" + String(repeating: "b", count: 32))
                  .map(\.title) == ["SoundCloud"]
                  && !ApiKeyStore.templates.contains { $0.title == "SoundCloud" })
        check("плеер сервиса: трек Яндекса играет в Норе через её официальный плеер",
              ServicePlayer.embedURL(for: "https://music.yandex.ru/album/9/track/7")?.absoluteString
                  == "https://music.yandex.ru/iframe/album/9/track/7"
                  && ServicePlayer.embedURL(for: "https://music.yandex.ru/users/a/playlists/3") == nil
                  && ServicePlayer.embedURL(for: "https://open.spotify.com/track/7bx") == nil)
        let geniusSample = Data(#"{"response":{"sections":[{"hits":[{"result":{"title":"101 причина (Romanized)","primary_artist":{"name":"Genius Romanizations"},"url":"https://genius.com/x","lyrics_state":"complete"}},{"result":{"title":"101 причина","primary_artist":{"name":"VILLIAN"},"url":"https://genius.com/Villian-101-lyrics","lyrics_state":"complete","instrumental":false}}]}]}}"#.utf8)
        check("текст песни: страница Genius того же исполнителя, без переводов",
              Lyrics.pick(from: geniusSample, title: "101 причина (prod. by OSA)", artist: "VILLIAN, OG Buda")?.absoluteString
                  == "https://genius.com/Villian-101-lyrics"
                  && Lyrics.pick(from: geniusSample, title: "Другая песня", artist: "Кто-то") == nil)
        check("имя пользователя: правила как в Telegram",
              Profile.usernameProblem("ye_rocky") == nil && Profile.usernameProblem("@Ye_Rocky") == nil
                  && Profile.usernameProblem("abc") != nil && Profile.usernameProblem("1rocky") != nil
                  && Profile.usernameProblem("rocky_") != nil && Profile.usernameProblem("ро_кки_ок") != nil
                  && Profile.usernameProblem("support") != nil
                  && Profile.usernameProblem("r7") != nil && Profile.usernameProblem("abc") != nil)
        check("быстрые ответы: по смыслу вопроса Норы",
              PetReplyBar.quickReplies(for: "Как дела?") == ["Отлично", "Так себе"]
                  && PetReplyBar.quickReplies(for: "Тебе чай или кофе?") == ["Чай", "Кофе"]
                  && PetReplyBar.quickReplies(for: "Включить музыку?") == ["Включи", "Не надо"]
                  && PetReplyBar.quickReplies(for: "Что ты сегодня делал?") == ["Расскажи", "Не знаю"]
                  && PetReplyBar.quickReplies(for: "Ты устал?") == ["Да", "Нет"]
                  && PetReplyBar.quickReplies(for: "Мне скучно…") == ["Поболтаем", "Включи музыку"]
                  && PetReplyBar.quickReplies(for: "Знаешь, у осьминога три сердца") == ["Интересно", "Расскажи ещё"]
                  && !PetReplyBar.quickReplies(for: "Ура, получилось!").contains("♥"))
        check("автоблокировка: по времени без дела, «никогда» не запирает",
              AppLock.idle(since: Date(timeIntervalSinceNow: -21), now: Date(), timeout: 20)
                  && !AppLock.idle(since: Date(timeIntervalSinceNow: -4), now: Date(), timeout: 5)
                  && !AppLock.idle(since: .distantPast, now: Date(), timeout: 0)
                  && AppLock.timeouts.map(\.seconds) == [5, 20, 60, 300, 600, 1200, 3600, 0])
        let notes = Changelog.parse("# Nora\n\nДата: 1 ноября 2026. Предыдущая версия: 0.1.\n\n## Музыка\n\n- Раз\n  и два\n- Три\n\n## Исправления\n\n- Четыре\n", version: "9.9")
        check("что нового: разделы и пункты из заметки",
              notes.date == "1 ноября 2026" && notes.sections.count == 2 && notes.sections[0].items == ["Раз и два", "Три"]
                  && notes.sections[1].title == "Исправления")
        check("что нового: заметки вшиты в сборку", Changelog.entry(for: Changelog.currentVersion) != nil)
        check("фразы: другой день недели не называется",
              !PhraseBank.fitsWeekday("Как твоя суббота проходит?", weekday: 1)
                  && PhraseBank.fitsWeekday("Как твоя суббота проходит?", weekday: 7)
                  && PhraseBank.fitsWeekday("Средний темп — самое то", weekday: 2)
                  && !PhraseBank.fitsWeekday("Уже среда!", weekday: 2))
        check("telegram: «напиши @user привет» и «отправь в телеграм …»",
              TelegramBridge.command("напиши @ye_rocky привет")?.username == "ye_rocky"
                  && TelegramBridge.command("напиши @ye_rocky привет")?.text == "привет"
                  && TelegramBridge.command("отправь в телеграм купить хлеб")?.text == "купить хлеб"
                  && TelegramBridge.command("отправь в телеграм купить хлеб")?.username == nil
                  && TelegramBridge.command("открой ютуб") == nil
                  && TelegramBridge.looksLikeToken("123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw")
                  && !TelegramBridge.looksLikeToken("привет"))
        check("мои команды: сайт из адреса, поиск не считается",
              CommandsStore.siteHost("https://www.habr.com/ru/articles/1") == "habr.com"
                  && CommandsStore.siteHost("youtube.com") == "youtube.com"
                  && CommandsStore.siteHost("https://www.youtube.com/results?search_query=lofi") == nil
                  && CommandsStore.siteHost("https://www.google.com/search?q=блины") == nil
                  && CommandsStore.siteHost("file:///Users") == nil
                  && CommandsCatalog.item("site:example.org")?.url == "https://example.org")
        Monitor.shared.setSleepTimer(minutes: 30)
        let sleepOn = Monitor.shared.sleepTimerLeft
        Monitor.shared.setSleepTimer(minutes: nil)
        check("таймер сна: 30 минут включается и выключается", sleepOn == "30 мин" && !Monitor.shared.sleepTimerActive)
        check("быстрый вызов: сочетания разные, по умолчанию ⌥ Пробел",
              Set(QuickNora.shortcuts.map(\.id)).count == QuickNora.shortcuts.count
                  && QuickNora.shortcuts.first?.title == "⌥ Пробел")
        let widgetJSON = (try? JSONEncoder().encode(WidgetFeed.snapshot(Monitor.shared)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        check("виджет: в файле все поля, которые читает расширение",
              Set(widgetJSON.keys).isSuperset(of: ["title", "artist", "playing", "position", "duration", "upNext",
                                                   "hasCover", "updated"]))
        let clipPage = #"{"videoRenderer":{"videoId":"abcDEF12345","thumbnail":{},"title":{"runs":[{"text":"Artist - Don't Stop (Official Music Video)"}]}}"#
            + #"{"videoRenderer":{"videoId":"zzzzzzzzzzz","thumbnail":{},"title":{"runs":[{"text":"Other Song (Official Video)"}]}}"#
        check("клип: находится официальное видео, чужое не берётся",
              MusicVideoFinder.pick(from: clipPage, title: "Don’t Stop (feat. Someone)")?.absoluteString == "https://www.youtube.com/watch?v=abcDEF12345"
                  && MusicVideoFinder.pick(from: clipPage, title: "Неизвестная песня") == nil)
        check("обложка: большая версия 1000×1000 для плеера",
              YandexMusic.bigCover("https://avatars.yandex.net/get-music-content/1/ab.c/200x200") == "https://avatars.yandex.net/get-music-content/1/ab.c/1000x1000"
                  && YandexMusic.bigCover("https://i1.sndcdn.com/a-t200x200.jpg") == "https://i1.sndcdn.com/a-t500x500.jpg"
                  && YandexMusic.bigCover("https://example.com/a.jpg") == nil)
        check("значки: новый символ на старой macOS заменяется похожим",
              SymbolCompat.resolve("play.fill") == "play.fill" && SymbolCompat.resolve("нет-такого-значка") == "circle.dashed")
        let themeDefaults = UserDefaults(suiteName: "nora.selftest.theme")!
        themeDefaults.removePersistentDomain(forName: "nora.selftest.theme")
        themeDefaults.set("dark", forKey: InterfaceLayout.active.appearanceKey("nora_theme"))
        themeDefaults.set(["1": "sf:star", "2": "file:/x.png"], forKey: InterfaceLayout.active.appearanceKey("nora_sidebar_icons"))
        themeDefaults.set("секрет", forKey: "nora_api_key")
        var requests = 0
        for action in ["click_in_window", "type_in_window"] {
            let allowed = NoraAgent.approval(mode: .risky, remote: false, risky: NoraAgent.requiresWindowApproval(action)) {
                requests += 1
                return false
            }
            check("отказ в управлении окном " + action, !allowed)
        }
        let remoteAllowed = NoraAgent.approval(mode: .never, remote: true, risky: NoraAgent.isRiskyShell("rm file")) {
            requests += 1
            return true
        }
        check("два запроса и запрет удалённого удаления", requests == 2 && !remoteAllowed)
        check("лимит темы до разбора", ThemeShare.decode(String(repeating: " ", count: ImportLimits.theme)
              + ThemeShare.encode(ThemeShare.current(name: "Т", defaults: themeDefaults))) == nil)
        let sharedTheme = ThemeShare.decode("Лови тему: " + ThemeShare.encode(ThemeShare.current(name: "Т", defaults: themeDefaults)))
        let hostile = ThemeShare.decode(#"{"format":"nora-theme","version":1,"name":"x","settings":{"nora_theme":"light","nora_telegram_token":"1"}}"#)
        themeDefaults.removePersistentDomain(forName: "nora.selftest.theme")
        check("темы: в файл идёт только оформление, свои картинки и чужие ключи отбрасываются",
              sharedTheme?.settings["nora_theme"] == "dark" && sharedTheme?.settings["nora_api_key"] == nil
                  && sharedTheme?.settings["nora_sidebar_icons"]?.contains("file:") == false
                  && hostile?.settings.keys.sorted() == ["nora_theme"])
        let storyDay = Date()
        let story = DayStory.make(day: storyDay, artists: ["Автор": 3700], songs: ["Песня — Автор": 1800, "Короткая — Б": 10],
                                  commands: [CommandEntry(date: storyDay, text: "Открыла Safari"),
                                             CommandEntry(date: storyDay, text: "Плеер: пауза")], talks: 2)
        check("история дня: музыка и дела без служебных записей",
              story.sections[0].lines.first == "Музыка играла 1 ч 1 мин" && story.sections[0].lines.count == 3
                  && story.sections[1].lines.first == "Разговоров с Норой: 2, дел через Нору: 1"
                  && !story.plain.contains("Плеер: пауза"))
        let lastEvening = DateComponents(calendar: .current, year: 2026, month: 11, day: 30, hour: 22).date!
        let midMonth = DateComponents(calendar: .current, year: 2026, month: 11, day: 15, hour: 22).date!
        let newYearEve = DateComponents(calendar: .current, year: 2026, month: 12, day: 31, hour: 21, minute: 30).date!
        // Рука из точек: запястье внизу, у каждого пальца 4 точки вдоль направления (dx, dy), длина len.
        func fakeHand(_ out: [Bool], point: CGVector = CGVector(dx: 0, dy: 1)) -> Hand {
            var pts = [CGPoint(x: 0.5, y: 0.3)]
            let bases: [CGPoint] = [CGPoint(x: 0.44, y: 0.33), CGPoint(x: 0.46, y: 0.4), CGPoint(x: 0.5, y: 0.41),
                                    CGPoint(x: 0.54, y: 0.4), CGPoint(x: 0.57, y: 0.38)]
            for finger in 0..<5 {
                let base = bases[finger]
                let dir = finger == 1 ? point : (finger == 0 ? CGVector(dx: -0.7, dy: 0.7) : CGVector(dx: 0, dy: 1))
                for joint in 0..<4 {
                    let t = CGFloat(joint) * 0.03
                    if out[finger] {
                        pts.append(CGPoint(x: base.x + dir.dx * t, y: base.y + dir.dy * t))
                    } else {
                        // Согнут: кончик возвращается к ладони.
                        let bend = joint < 2 ? t : 0.06 - (t - 0.06) * 1.6
                        pts.append(CGPoint(x: base.x + (finger == 0 ? 0.03 : 0), y: base.y + bend * 0.6))
                    }
                }
            }
            return Hand(points: pts, isLeft: false)
        }
        let waveTracks = [Monitor.PlaylistTrack(path: "a", displayName: "Затравка", artist: "Автор"),
                          Monitor.PlaylistTrack(path: "b", displayName: "Ещё", artist: "Автор"),
                          Monitor.PlaylistTrack(path: "c", displayName: "Друг", artist: "Сосед"),
                          Monitor.PlaylistTrack(path: "d", displayName: "Чужой", artist: "Никто"),
                          Monitor.PlaylistTrack(path: "e", displayName: "Плохой", disliked: true, artist: "Автор")]
        let waveOrder = Monitor.waveOrder(seedArtist: "Автор", seedPath: "a", tracks: waveTracks,
                                          artistLog: ["2026-10-01": ["Автор": 600, "Сосед": 500]], songLog: [:], random: false)
        let myWave = Monitor.waveOrder(seedArtist: nil, seedPath: nil, tracks: waveTracks,
                                       artistLog: ["2026-10-01": ["Сосед": 900, "Автор": 100]], songLog: [:], random: false)
        check("моя волна: без затравки — сначала самые слушаемые исполнители", myWave.first == "c")
        check("волна: тот же исполнитель, потом кого слушают вместе, без затравки и «не нравится»",
              waveOrder == ["b", "c", "d"])
        let searchLists = [Monitor.Playlist(id: "1", name: "Один", tracks: [Monitor.PlaylistTrack(path: "x", displayName: "Летний дождь", artist: "Б"),
                                                                             Monitor.PlaylistTrack(path: "y", displayName: "Дождь", artist: "А")]),
                           Monitor.Playlist(id: "2", name: "Два", tracks: [Monitor.PlaylistTrack(path: "y", displayName: "Дождь", artist: "А")])]
        let searchHits = PlayerScreen.searchLibrary("дождь", in: searchLists)
        check("поиск по медиатеке: все плейлисты, без повторов, с начала слова выше",
              searchHits.count == 2 && searchHits[0].track == 1)
        let wrap = YearWrap.make(year: "2026", artistLog: ["2026-03-14": ["А": 7200], "2026-05-01": ["Б": 600], "2025-12-31": ["В": 9999]],
                                 songLog: ["2026-03-14": ["Песня — А": 7200]])
        check("итоги года: часы, лучший месяц и день только за этот год",
              YearWrap.hours(wrap.totalSeconds) == "2 ч" && wrap.artists.first?.name == "А" && wrap.artistCount == 2
                  && wrap.bestDay?.day == "2026-03-14" && wrap.bestMonth == "Март 2026" && YearWrap.dayTitle("2026-03-14") == "14 марта")
        let cal = Calendar.current
        let nine = cal.date(bySettingHour: 9, minute: 5, second: 0, of: Date())!
        let eight = cal.date(bySettingHour: 8, minute: 59, second: 0, of: Date())!
        var task = ScheduledTask(hour: 9, minute: 0, request: "утренняя сводка")
        let dueAtNine = task.isDue(now: nine), dueAtEight = task.isDue(now: eight)
        task.lastRun = nine
        check("расписание: в 9:00 один раз в день, не раньше",
              dueAtNine && !dueAtEight && !task.isDue(now: nine.addingTimeInterval(60))
                  && ScheduledTask(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6], request: "x").daysTitle == "по будням")
        let incognitoReply = Incognito.command("не записывай этот разговор")
        let blocked = Monitor.shared.remember("я люблю тест-инкогнито", source: "голос")
        _ = Incognito.command("можешь записывать")
        check("не записывай: память и журнал молчат, потом снова записывает",
              incognitoReply != nil && blocked.contains("не запомню") && !Incognito.isOn
                  && !Monitor.shared.memoryItems.contains { $0.text.contains("тест-инкогнито") })
        check("язык жестов: формы кисти без обучения",
              Handshape.detect(fakeHand([false, true, false, false, true])) == .rock
                  && Handshape.detect(fakeHand([false, true, true, false, false]).spreading()) == .victory
                  && Handshape.detect(fakeHand([false, true, false, false, false])) == .pointUp
                  && Handshape.detect(fakeHand([false, true, false, false, false], point: CGVector(dx: -1, dy: 0))) == .pointRight
                  && Handshape.detect(fakeHand([false, false, false, false, false])) == .fist
                  && WaveDetector.isWave([(0.4, 0.1), (0.5, 0.1), (0.6, 0.1), (0.5, 0.1), (0.4, 0.1), (0.5, 0.1), (0.6, 0.1)])
                  && !WaveDetector.isWave([(0.4, 0.1), (0.41, 0.1), (0.42, 0.1), (0.41, 0.1), (0.4, 0.1), (0.41, 0.1)]))
        check("жесты-команды: подборка по умолчанию у каждого жеста",
              GestureCommands.defaults.count == Handshape.allCases.count
                  && GestureCommands.defaults[.pointRight] == .next && GestureCommands.defaults[.love] == .heart)
        check("топ месяца и года: в конце периода вечером, уточняется после",
              Monitor.topIsDue("2026-11", now: lastEvening) == (true, false)
                  && Monitor.topIsDue("2026-11", now: midMonth) == (false, false)
                  && Monitor.topIsDue("2026-10", now: midMonth) == (true, true)
                  && Monitor.topIsDue("2026", now: newYearEve) == (true, false)
                  && Monitor.topIsDue("2026", now: lastEvening) == (false, false)
                  && Monitor.topIsDue("2025", now: midMonth) == (true, true)
                  && Monitor.yearTitle("2026") == "Топ · 2026")
        check("топ месяца: песни только этого месяца, название по-русски",
              Monitor.monthTop(["2026-10-03": ["А — Б": 100, "В — Г": 20], "2026-11-01": ["А — Б": 500]], month: "2026-10")
                  .map(\.artist) == ["А — Б"]
                  && Monitor.monthTitle("2026-10") == "Топ · Октябрь 2026")
        check("английский: разделы и подписи разделов в верхнем регистре",
              Localizer.englishPack["Музыка"] == "Music" && Localizer.englishPack["Настройки"] == "Settings"
                  && Localizer.table(for: Localizer.russian).isEmpty)
        check("мой топ: время песни пишется отдельно от исполнителя",
              ListeningStats.top(["2026-10-30": ["Песня — Автор": 90]], period: .all).first?.artist == "Песня — Автор")
        check("дата выхода: «2026-07-24T…» → «24 июля 2026»",
              MusicImport.readableDate("2026-07-24T00:00:00+03:00") == "24 июля 2026" && MusicImport.readableDate("2026") == nil)
        check("импорт: перенос списком «Исполнитель — Название»",
              MusicImport.textList([Monitor.PlaylistTrack(path: "x", displayName: "Loser", artist: "Tame Impala"),
                                    Monitor.PlaylistTrack(path: "y", displayName: "Без автора")]) == "Tame Impala — Loser\nБез автора")

        // Свой образ: лицо по трём точкам и белый фон.
        let customFace = CustomOutfit(key: "t", title: "t", file: "t.png", leftEye: CGPoint(x: 0.4, y: 0.2),
                                      rightEye: CGPoint(x: 0.6, y: 0.2), mouth: CGPoint(x: 0.5, y: 0.28))
            .face(imageSize: CGSize(width: 1000, height: 2000))
        check("свой образ: два глаза и рот по точкам", customFace.eyes.count == 2 && customFace.mouthWidth > 0.05
                  && abs(customFace.eyes[0].tilt) < 0.001)
        if let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            context.setFillColor(CGColor(red: 0.6, green: 0.2, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            if let image = context.makeImage(), let clean = PetAssets.removeBackground(image),
               let data = clean.dataProvider?.data, let bytes = CFDataGetBytePtr(data) {
                let corner = bytes[3], center = bytes[(20 * 40 + 20) * 4 + 3]
                check("свой образ: белый фон убирается, сама картинка остаётся", corner == 0 && center == 255)
            }
        }

        // Слово «Нора»: фоновое слушание выполняет только обращённые к ней фразы.
        check("«Нора»: просьба после имени", WakeWord.command(in: "Нора, открой ютуб") == "открой ютуб")
        check("«Нора»: имя в конце фразы", WakeWord.command(in: "включи музыку, Нора") == "включи музыку")
        check("«Нора»: позвали без просьбы", WakeWord.command(in: "Нора!") == "")
        check("«Нора»: чужой разговор не трогаем", WakeWord.command(in: "пойдём в кино вечером") == nil)
        check("«Нора»: слово внутри другого не считается", WakeWord.command(in: "это просто нормально") == nil)
        check("«Нора»: «Норочка» тоже зовёт", WakeWord.command(in: "Норочка, который час") == "который час")

        // ИИ-помощник: выбор пути, оценка опасности, запуск команд — без сети.
        check("помощник: простые команды Нора делает сама",
              monitor.handlesLocally("открой ютуб") && monitor.handlesLocally("таймер на 5 минут"))
        check("помощник: незнакомая просьба уходит помощнику",
              !monitor.handlesLocally("разбери почту и ответь Ивану, что я опоздаю"))
        check("помощник: удаление и sudo считаются опасными",
              NoraAgent.isRiskyShell("rm -rf ~/tmp") && NoraAgent.isRiskyShell("sudo pmset sleepnow")
                  && NoraAgent.isRiskyShell("echo hi > file.txt"))
        check("помощник: чтение не считается опасным",
              !NoraAgent.isRiskyShell("du -sh ~/Downloads") && !NoraAgent.isRiskyShell("ls -la | head -5")
                  && !NoraAgent.isRiskyShell("sw_vers 2>&1"))
        check("помощник: опасный AppleScript замечается",
              NoraAgent.isRiskyAppleScript("tell application \"Finder\" to delete file \"a\"")
                  && !NoraAgent.isRiskyAppleScript("tell application \"Safari\" to activate"))
        check("помощник: команда выполняется и возвращает вывод",
              NoraAgent.runProcess("/bin/echo", ["нора"], timeout: 5) == (0, "нора"))
        check("помощник: зависшая команда останавливается по времени",
              NoraAgent.runProcess("/bin/sleep", ["5"], timeout: 0.5).0 == 124)
        let agentBody = NoraAgent(apiKey: "test", confirmMode: .risky)
            .requestBody([["role": "user", "content": "привет"]])
        check("помощник: тело запроса — корректный JSON с моделью и инструментами",
              JSONSerialization.isValidJSONObject(agentBody)
                  && agentBody["model"] as? String == "claude-opus-5-5"
                  && (agentBody["tools"] as? [[String: Any]])?.count == 7)

        // Статистика прослушивания: чистые подсчёты, без звука и диска.
        do {
            let now = Date()
            let day = { (back: Int) in
                ListeningStats.dayKey(Calendar.current.date(byAdding: .day, value: -back, to: now)!)
            }
            let log: [String: [String: Double]] = [
                day(0): ["Огни": 3600, "Маяк": 600],
                day(3): ["Маяк": 1800],
                day(20): ["Маяк": 7200],
                day(200): ["Высота": 36000],
                day(500): ["Высота": 3600],
            ]
            let week = ListeningStats.top(log, period: .week, now: now)
            check("топ: за неделю первый тот, кого слушали дольше",
                  week.first?.artist == "Огни" && week.first?.seconds == 3600)
            check("топ: за неделю старые дни не считаются",
                  week.count == 2 && week.last?.seconds == 2400)
            check("топ: за месяц лидер меняется",
                  ListeningStats.top(log, period: .month, now: now).first?.artist == "Маяк")
            check("топ: за год и за всё время",
                  ListeningStats.top(log, period: .year, now: now).first?.seconds == 36000
                      && ListeningStats.top(log, period: .all, now: now).first?.seconds == 39600)
            let bars = ListeningStats.series(log, period: .week, now: now)
            check("топ: график недели — 7 дней, сегодня последний",
                  bars.count == 7 && bars.last?.isCurrent == true && bars.last?.seconds == 4200)
            // Новости: лента издания, заголовки со страницы и текст статьи.
            let rss = """
            <rss><channel><title>Пример</title>
            <item><title><![CDATA[Свежая &laquo;новость&raquo;]]></title><link>https://ex.ru/news/2026/1</link>
            <pubDate>\(DateFormatter.rfc822Sample(now.addingTimeInterval(-3600)))</pubDate>
            <description><![CDATA[<p>Анонс &#8212; коротко</p>]]></description>
            <enclosure url="https://ex.ru/a.jpg" type="image/jpeg"/></item>
            <item><title>Старая новость</title><link>https://ex.ru/news/2020/2</link>
            <pubDate>Mon, 06 Jan 2020 10:00:00 +0300</pubDate></item>
            </channel></rss>
            """
            let parsed = NewsReader.parseHeadlines(xml: rss)
            check("новости: лента разобрана с датой, анонсом и картинкой",
                  parsed.count == 2 && parsed[0].title == "Свежая «новость»" && parsed[0].date != nil
                      && parsed[0].summary == "Анонс — коротко" && parsed[0].image == "https://ex.ru/a.jpg")
            let todayNews = NewsReader.today(parsed, now: now)
            check("новости: за день только свежие",
                  todayNews.fresh && todayNews.items.map { $0.title } == ["Свежая «новость»"])
            check("новости: название ленты", NewsReader.channelTitle(rss) == "Пример")
            let page = """
            <html><head><link rel="alternate" type="application/rss+xml" href="/rss/all"></head><body>
            <a href="/news/2026/10/28/metro-12345">В Москве открыли ещё три станции метро сегодня</a>
            <a href="/about">О нас и наша команда редакции сайта</a>
            <a href="https://other.ru/news/12345">Чужая ссылка на другой сайт с новостью дня</a>
            </body></html>
            """
            let base = URL(string: "https://ex.ru/")!
            check("новости: лента, объявленная сайтом, находится",
                  NewsReader.discoverFeeds(html: page, base: base) == ["https://ex.ru/rss/all"])
            let fromPage = NewsReader.headlinesFromPage(html: page, base: base)
            check("новости: со страницы берутся только статьи этого сайта",
                  fromPage.count == 1 && fromPage[0].link == "https://ex.ru/news/2026/10/28/metro-12345")
            let article = NewsReader.extractArticle(html: """
            <html><head><meta property="og:title" content="Заголовок статьи"></head><body>
            <nav><p>Меню сайта со ссылками на все разделы и рубрики</p></nav>
            <article><h1>Заголовок</h1><p>Первый абзац статьи, в котором рассказывается главное.</p>
            <p>Второй абзац с подробностями: что произошло и почему это важно.</p>
            <p>Подпишитесь на наш канал, чтобы не пропустить новости дня!</p></article>
            </body></html>
            """, link: "https://ex.ru/news/1", fallbackTitle: "")
            check("новости: из статьи берутся абзацы без меню и рекламы",
                  article.title == "Заголовок статьи" && article.paragraphs.count == 2)

            check("топ: часы пишутся по-русски",
                  ListeningStats.duration(3600 * 12 + 300) == "12 ч 5 мин"
                      && ListeningStats.duration(2700) == "45 мин"
                      && ListeningStats.artistCount(3) == "3 исполнителя")
        }

        // Голос для ответов выбран. Беззвучно: озвучку-проверку убрали по просьбе —
        // Нора не должна говорить сама по себе, только отвечая.
        check("голос: голос для ответов выбран", monitor.answerVoice != nil)
        check("голос: выбран русский голос",
              monitor.answerVoice?.language.hasPrefix("ru") == true)
        check("голос: речь режется на фразы",
              Monitor.sentences(of: "Привет. Как дела? Хорошо!").count == 3)
        check("голос: одна фраза остаётся целой",
              Monitor.sentences(of: "Просто фраза").count == 1)
        check("голос: хвост без точки не теряется",
              Monitor.sentences(of: "Первое. Второе без точки").count == 2)
        if let voice = monitor.answerVoice {
            print("голос: выбран \(voice.name) (\(voice.identifier))")
        }
        print("голос: русские голоса в системе = "
              + Monitor.russianVoiceChoices.map(\.name).joined(separator: ", "))
        let voiceNames = Monitor.russianVoiceChoices.map { $0.name.lowercased() }
        check("голос: список голосов без повторов", Set(voiceNames).count == voiceNames.count)

        // Нейроголос: синтез проверяем молча — сравниваем размер записи, а не слушаем.
        print("голос: нейродвижок " + (Monitor.neuralVoiceAvailable ? "есть" : "не установлен"))
        if Monitor.neuralVoiceAvailable {
            let record = NSTemporaryDirectory() + "nora-voice-check.wav"
            let size = monitor.synthesizeNeural("Проверка голоса.", to: record)
            print("голос: размер записи нейроголоса = \(size) байт")
            check("голос: нейродвижок синтезирует речь", size > 20000)
            try? FileManager.default.removeItem(atPath: record)
        } else {
            check("голос: без движка отвечает системным голосом",
                  monitor.answerVoice != nil)
        }

        // Запасные пути проверяем беззвучно: смотрим, куда ведёт выбор голоса.
        // Облако на время проверки выключаем — иначе оно перекроет остальные пути.
        let savedNeural = monitor.neuralVoice
        let savedCloud = monitor.cloudVoice
        monitor.cloudVoice = false

        monitor.neuralVoice = false
        check("голос: выбранный голос один на всё — старый флажок его не перебивает",
              monitor.route(for: "silero:xenia") == .silero || !SileroSpeaker.available)
        monitor.neuralVoice = true
        check("голос: при включённом нейроголосе путь ведёт к нейро",
              monitor.route(for: "piper:irina") == .neural || !Monitor.neuralVoiceAvailable)
        check("голос: Ксения звучит через Silero, если он установлен",
              monitor.route(for: "silero:xenia") == .silero || !SileroSpeaker.available)
        check("голос: системный голос выбирается напрямую",
              monitor.route(for: "system:x") == .system)
        check("голос: разбор выбора «движок:голос»",
              Monitor.voiceEngine("cloud:alena") == "cloud" && Monitor.voiceValue("cloud:alena") == "alena")

        // Облачный голос: разбор ответа SpeechKit проверяем на выдуманном ответе —
        // без ключа. Сам синтез в облаке проверяется отдельно, вживую.
        let chunkA = Data(repeating: 7, count: 2000).base64EncodedString()
        let chunkB = Data(repeating: 9, count: 500).base64EncodedString()
        let fakeResponse = Data(("{\"result\":{\"audioChunk\":{\"data\":\"\(chunkA)\"}}}\n"
                                 + "{\"result\":{\"audioChunk\":{\"data\":\"\(chunkB)\"}}}").utf8)
        check("облако: звук склеивается из нескольких сообщений",
              Monitor.audioChunks(from: fakeResponse).count == 2500)
        check("облако: пустой ответ не ломает разбор",
              Monitor.audioChunks(from: Data("{}".utf8)).isEmpty)
        check("облако: готовность считается верно",
              monitor.cloudVoiceReady == (!monitor.speechkitKey.isEmpty
                                          && !monitor.speechkitFolder.isEmpty))
        print("облако: ключ SpeechKit " + (monitor.cloudVoiceReady ? "задан" : "не задан"))

        // Выбор голоса и темпа речи
        check("облако: голоса в списке без повторов",
              Set(Monitor.cloudVoices.map(\.name)).count == Monitor.cloudVoices.count)
        check("облако: имя голоса задано строчными буквами",
              !monitor.cloudVoiceName.isEmpty
                  && monitor.cloudVoiceName == monitor.cloudVoiceName.lowercased())
        check("облако: темп в разумных пределах",
              monitor.cloudVoiceSpeed >= 0.7 && monitor.cloudVoiceSpeed <= 1.3)
        print("облако: голос «\(monitor.cloudVoiceName)», темп \(monitor.cloudVoiceSpeed)")

        // Прослушивание: без ключа должно честно отказать, а не молчать.
        // С ключом проверку не запускаем — иначе само-проверка заговорит вслух.
        if !monitor.cloudVoiceReady {
            let audition = monitor.auditionCloudVoice()
            check("облако: без ключа прослушивание честно отказывает",
                  audition.contains("впишите ключ"))
            print("облако: прослушивание без ключа → «\(audition)»")
        } else {
            print("облако: ключ есть, прослушивание доступно")
        }

        monitor.cloudVoice = true
        check("облако: без ключа путь к облаку не ведёт",
              monitor.cloudVoiceReady || monitor.voiceRoute != .cloud)
        check("облако: с ключом путь ведёт к облаку",
              !monitor.cloudVoiceReady || monitor.route(for: "cloud:alena") == .cloud)

        monitor.cloudVoice = savedCloud
        monitor.neuralVoice = savedNeural

        // Распознанное разбирается тем же путём, что и сказанное в микрофон.
        let replyTime = monitor.handleTranscript("который час")
        check("голос: на сказанное отвечает", replyTime.contains("Сейчас"))
        check("голос: услышанное запомнено для экрана", monitor.heardText == "который час")
        check("голос: ответ записан для экрана", monitor.spokenAnswer == replyTime)
        check("голос: пустую фразу честно пропускает",
              monitor.handleTranscript("   ").contains("Ничего не расслышала"))

        print("голос: распознавание речи доступно = \(monitor.isSpeechAvailable)")
        let micAccess = AVCaptureDevice.authorizationStatus(for: .audio)
        let micWord = micAccess == .authorized ? "разрешён"
            : micAccess == .denied ? "запрещён" : "спросит при первом нажатии"
        print("голос: доступ к микрофону = \(micWord)")
        monitor.stopSpeaking()

        let updateKey = Bundle.main.object(forInfoDictionaryKey: "NoraUpdateKey") as? String ?? ""
        check("обновление: открытый ключ записан", Data(base64Encoded: updateKey)?.count == 32)
        check("обновление: распорядитель обновлений поднят", Updater.shared.isReady)
        check("обновление: 0.1.10 новее 0.1.9", Updater.isNewer("0.1.10", than: "0.1.9"))

        // Вставить ключ: сервис угадывается по виду ключа.
        let guess = { (key: String) in KeyPaste.candidates(for: key).map(\.title) }
        check("ключи: sk-ant- → Claude, sk-or- → OpenRouter, sk- → OpenAI/DeepSeek",
              guess("sk-ant-api03-abc") == ["Claude"] && guess("sk-or-v1-abc") == ["OpenRouter"]
                && guess("sk-proj-abc") == ["OpenAI", "DeepSeek"])
        check("ключи: Gemini, Groq, GitHub, Telegram-бот, Hugging Face узнаются",
              guess("AIzaSyD-abc") == ["Google Gemini"] && guess("AQ.Ab8RN-test") == ["Google Gemini"] && guess("gsk_abc") == ["Groq"] && guess("ghp_abc") == ["GitHub"]
                && guess("1234567890:AAH9xYzAbCdEfGhIjKlMnOpQrStUvWxYz12") == ["Telegram-бот"] && guess("hf_abc") == ["Hugging Face"])
        check("ключи: обычный текст ключом не считается", guess("привет как дела").isEmpty && !KeyPaste.looksLikeKey("просто текст"))

        // База фраз: подстановки, темы по обстановке.
        var phraseScene = PhraseContext(hour: 9, weekday: 2, idleMinutes: 0, name: "Аня", temp: 3, weather: "снег",
                                        track: nil, artist: nil, app: nil, todo: nil, todoCount: 0, event: nil,
                                        like: nil, topArtist: nil, headline: nil, busy: false)
        check("фразы: {имя} и {погода} подставляются", phraseScene.fill("{имя}, на улице {темп}°, {погода}") == "Аня, на улице 3°, снег")
        check("фразы: без музыки шаблон про трек не берётся", phraseScene.fill("Мне нравится «{трек}»") == nil)
        phraseScene.track = "Звезда"
        check("фразы: играет музыка — тема «музыка» в приоритете, утро — «утро»",
              phraseScene.topics.contains { $0.0 == "музыка" } && phraseScene.topics.contains { $0.0 == "утро" })
        check("фразы: «Попей воды, пожалуйста» и «Попей воды, ладно?» — одна мысль, повторяться не будут",
              PhraseBank.similar(PhraseBank.stems("Попей воды, пожалуйста."), PhraseBank.stems("Попей воды, ладно?"))
                && !PhraseBank.similar(PhraseBank.stems("Попей воды"), PhraseBank.stems("Как прошёл день?")))
        check("фразы: во встроенной базе больше 100 фраз по 18 темам",
              PhraseBank.base.count > 100 && Set(PhraseBank.base.map(\.topic)).count >= 18)

        // Другие ИИ: разговор в формате OpenAI и ответ обратно в формате Claude.
        let converted = AIProviders.openAIMessages(system: "S", messages: [
            ["role": "user", "content": "открой сафари"],
            ["role": "assistant", "content": [["type": "text", "text": "Открываю"],
                                              ["type": "tool_use", "id": "c1", "name": "open_item", "input": ["target": "Safari"]]]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "c1", "content": "Открыто"]]],
        ])
        let callArgs = ((converted[2]["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["arguments"] as? String
        check("ИИ: разговор переводится в формат OpenAI (система, вызов функции, ответ инструмента)",
              converted.count == 4 && converted[0]["role"] as? String == "system"
                && callArgs?.contains("Safari") == true
                && converted[3]["role"] as? String == "tool" && converted[3]["tool_call_id"] as? String == "c1")
        let shaped = AIProviders.claudeShaped(["choices": [["finish_reason": "tool_calls", "message": [
            "content": "", "tool_calls": [["id": "x", "type": "function",
                                           "function": ["name": "screenshot", "arguments": "{}"]]]]]]])
        check("ИИ: вызов функции из ответа OpenAI становится tool_use",
              shaped["stop_reason"] as? String == "tool_use"
                && (shaped["content"] as? [[String: Any]])?.first?["name"] as? String == "screenshot")
        let geminiBody = NoraAgent(apiKey: "", confirmMode: .risky,
                                   provider: AIProvider(id: "gemini", baseURL: "https://x", model: "gemini-flash-latest"))
            .openAIBody([["role": "user", "content": "привет"]])
        check("ИИ: Gemini отвечает быстро — без «размышлений»",
              (geminiBody["reasoning_effort"] as? String == "none"
               || AIProviders.rejectsEffort.contains("gemini-flash-latest"))
                && geminiBody["model"] as? String == "gemini-flash-latest")

        check("память: «Нора, запомни, что меня зовут Аня» → «Зовут Аня»",
              MemoryParser.phrase("Нора, запомни, что меня зовут Аня") == "Зовут Аня"
                && MemoryParser.phrase("запомни что я люблю горы") == "Любит горы")

        // Быстрые ответы: папки — сами, разговор — без инструментов.
        check("быстро: «Сколько места занимают Загрузки?» — считает сама",
              monitor.folderSizeQuery("Сколько места занимают Загрузки?")?.title == "Загрузки"
                && monitor.folderSizeQuery("как дела") == nil)
        check("быстро: «как дела?» и «расскажи шутку» — без инструментов, «открой ютуб» — с ними",
              !monitor.needsTools("как дела?") && !monitor.needsTools("расскажи шутку") && monitor.needsTools("открой ютуб"))
        check("быстро: 12,3 гигабайта и 512 мегабайт",
              Monitor.spokenBytes(12_300_000_000) == "12,3 гигабайта" && Monitor.spokenBytes(512_000_000) == "512 мегабайт")

        // Настроение и «не беспокоить».
        check("настроение: «[радость] Ура!» → радость и текст без тега",
              Mood.split("[радость] Ура, получилось!").0 == .joy && Mood.split("[радость] Ура, получилось!").1 == "Ура, получилось!")
        check("настроение: без тега — текст как есть", Mood.split("Привет").0 == nil && Mood.split("Привет").1 == "Привет")
        check("настроение: грусть — ниже и медленнее, радость — выше", Mood.sad.prosody.pitch == "low" && Mood.joy.prosody.pitch == "high")

        // Навыки: похожая фраза узнаётся, опасные шаги не запоминаются.
        check("навыки: «Нора, включи режим не беспокоить!» → «включи режим не беспокоить»",
              SkillBook.normalize("Нора, включи режим не беспокоить!") == "включи режим не беспокоить")
        check("навыки: «включи режим не беспокоить» ≈ «включить режим не беспокоить»",
              SkillBook.similarity("включи режим не беспокоить", "включить режим не беспокоить") >= 0.8
                && SkillBook.similarity("включи режим не беспокоить", "открой ютуб") < 0.3)
        check("навыки: безопасные шаги повторяются, опасные — нет",
              SkillBook.repeatable([SkillStep(tool: "open_item", input: ["target": "https://youtube.com"])])
                && !SkillBook.repeatable([SkillStep(tool: "run_shell", input: ["command": "rm -rf ~/Downloads/x"])])
                && !SkillBook.repeatable([]))
        check("ИИ: DeepSeek без лишнего параметра",
              AIProviders.quickEffort(AIProvider(id: "deepseek", baseURL: "", model: "")) == nil)
        check("ИИ: на выбор Claude, OpenAI, Gemini, DeepSeek, локальная модель и своё API",
              ["claude", "openai", "gemini", "deepseek", "ollama", "custom"].allSatisfy { id in AIProviders.presets.contains { $0.id == id } })
        let editActions = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.compactMap(\.action) ?? []
        check("меню «Правка»: копировать, вставить, вырезать, выбрать все",
              [#selector(NSText.copy(_:)), #selector(NSText.paste(_:)), #selector(NSText.cut(_:)),
               #selector(NSText.selectAll(_:))].allSatisfy(editActions.contains))

        // Свои API: ключ подставляется по способу подключения и только на адрес API.
        func apiSample(_ auth: ApiConnection.Auth, _ url: String, field: String = "") -> ApiConnection {
            ApiConnection(id: "t", name: "Тест", baseURL: url, auth: auth, field: field, note: "", added: Date())
        }
        let bearer = try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com/v1"), key: "K1",
                                                  method: "get", path: "/items", query: ["q": "кот"])
        check("API: Bearer — ключ в заголовке, путь и параметры на месте",
              bearer?.value(forHTTPHeaderField: "Authorization") == "Bearer K1"
                && bearer?.url?.absoluteString.hasPrefix("https://api.example.com/v1/items?q=") == true)
        let byQuery = try? ApiKeyStore.makeRequest(apiSample(.query, "https://api.openweathermap.org/data/2.5", field: "appid"),
                                                   key: "K2", method: "GET", path: "weather")
        check("API: ключ параметром ?appid=", byQuery?.url?.query?.contains("appid=K2") == true)
        let byPath = try? ApiKeyStore.makeRequest(apiSample(.path, "https://api.telegram.org/bot{key}"), key: "12:AB",
                                                  method: "POST", path: "/sendMessage", body: "{\"text\":\"hi\"}")
        check("API: ключ внутри адреса (Telegram-бот), тело — JSON",
              byPath?.url?.absoluteString == "https://api.telegram.org/bot12:AB/sendMessage"
                && byPath?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let byHeader = try? ApiKeyStore.makeRequest(apiSample(.header, "https://x.io", field: "X-Token"), key: "K4",
                                                    method: "GET", path: "")
        check("API: свой заголовок", byHeader?.value(forHTTPHeaderField: "X-Token") == "K4")
        check("API: ключ не уходит на чужой сайт",
              (try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com"), key: "K", method: "GET",
                                            path: "https://evil.example/steal")) == nil
                && (try? ApiKeyStore.makeRequest(apiSample(.bearer, "https://api.example.com"), key: "K", method: "GET",
                                                 path: "//evil.example/steal")) == nil)

        // Сценарии: запуск голосом по названию.
        let scenarioSample = [Scenario(id: "a", name: "Рабочее место", steps: [
                          .init(kind: .app, title: "Safari", target: "/Applications/Safari.app"),
                          .init(kind: .site, title: "youtube.com", target: "youtube.com")], voice: true),
                      Scenario(id: "b", name: "Стрим", steps: [], voice: false)]
        check("сценарии: «Нора, запусти рабочее место» находит сценарий",
              ScenarioStore.match("Запусти рабочее место!", in: scenarioSample)?.id == "a")
        check("сценарии: без голоса по фразе не запускается", ScenarioStore.match("стрим", in: scenarioSample) == nil)
        check("сценарии: шаги стрелками", scenarioSample[0].summary == "Safari → youtube.com" && scenarioSample[1].summary == "Пустой сценарий")

        check("обновление: 0.1.5 не новее 0.1.5", !Updater.isNewer("0.1.5", than: "0.1.5"))
        if let valid = Updater.shared.verifyPublished() {
            check("обновление: подпись образа в iCloud сходится", valid)
        }

        // Связь с сервером Норы по MQTT
        check("связь: тема команд задана", !monitor.mqttTopicCommand.isEmpty)
        check("связь: тема ответов задана", !monitor.mqttTopicResponse.isEmpty)
        check("связь: порт брокера разумный", monitor.mqttPort > 0 && monitor.mqttPort <= 65535)
        check("связь: пустую команду не отправляет", monitor.mqttSend("   ") == "Пустая команда")
        let refused = monitor.mqttSend("проверка без подключения")
        check("связь: без подключения честно отказывает",
              refused.contains("выключена") || refused.contains("Нет связи"))

        // Что Нора поняла про внешний плеер — печатаем как есть, это не проверка.
        let before = monitor.nowPlayingNote
        monitor.refreshNowPlaying()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        print("плеер: источник=\(monitor.externalSource ?? "нет"), "
              + "трек=«\(monitor.trackTitle)», исполнитель=«\(monitor.trackArtist)»")
        print("плеер: пояснение до опроса=«\(before)», после=«\(monitor.nowPlayingNote)»")

        // Разбор ответа плеера (без запуска самого плеера)
        let feedTrack = Monitor.parseNowPlaying("Песня\nИсполнитель\n214.5\n42.1", durationFactor: 1)
        check("плеер: разобраны название и исполнитель",
              feedTrack?.title == "Песня" && feedTrack?.artist == "Исполнитель")
        check("плеер: длительность и позиция верные",
              feedTrack?.duration == 214.5 && feedTrack?.position == 42.1)
        let spotifyTrack = Monitor.parseNowPlaying("Трек\nАртист\n214500\n42.1", durationFactor: 0.001)
        check("плеер: Spotify считает длительность в миллисекундах",
              spotifyTrack.map { abs($0.duration - 214.5) < 0.01 } == true)
        check("плеер: пустой ответ не ломает", Monitor.parseNowPlaying("", durationFactor: 1) == nil)
        check("плеер: ответ без названия пропускается",
              Monitor.parseNowPlaying("\nАртист\n100\n1", durationFactor: 1) == nil)
        check("плеер: обрезанный ответ пропускается",
              Monitor.parseNowPlaying("Только название", durationFactor: 1) == nil)

        // Новости: сводка со страницы и распознавание ленты.
        let sampleHTML = """
        <html><head><title>Заголовок издания</title><style>.a{color:red}</style></head>
        <body><script>var x = 1;</script>
        <p>Первый абзац новости достаточно длинный, чтобы попасть в сводку текста.</p>
        <p>Второй абзац тоже длинный и содержит продолжение истории об этом событии.</p>
        </body></html>
        """
        let digest = NewsDigestLoader.extract(html: sampleHTML, fallbackTitle: "сайт")
        check("новости: заголовок со страницы", digest.title == "Заголовок издания")
        check("новости: сводка берёт абзацы", digest.summary.contains("Первый абзац"))
        check("новости: сводка разбита на пункты", digest.items.count >= 2)
        let feedHTML = """
        <html><head><title>Лента</title></head><body>
        <li><a href="1">Атака на Омск продолжается: удар по складу Ozon</a></li>
        <li><a href="2">Режим прекращения огня распространится на территории</a></li>
        <li><a href="3">Северный промышленный узел Омска атакован</a></li>
        </body></html>
        """
        let feedDigest = NewsDigestLoader.extract(html: feedHTML, fallbackTitle: "лента")
        check("новости: лента собирается пунктами из li",
              feedDigest.items.contains { $0.contains("складу Ozon") })
        check("новости: скрипты в сводку не попадают", !digest.summary.contains("var x"))
        check("новости: лента распознаётся",
              NewsDigestLoader.looksLikeFeed("<rss><channel><item>1</item></channel></rss>"))
        check("новости: страница лентой не считается",
              !NewsDigestLoader.looksLikeFeed("<html><body><p>текст</p></body></html>"))

        // Повтор трека: режимы идут по кругу и запоминаются.
        let savedRepeat = monitor.repeatMode
        monitor.repeatMode = .off
        _ = monitor.cycleRepeat()
        check("повтор: после выкл включается один трек", monitor.repeatMode == .one)
        _ = monitor.cycleRepeat()
        check("повтор: затем повторяются все", monitor.repeatMode == .all)
        _ = monitor.cycleRepeat()
        check("повтор: и снова выключается", monitor.repeatMode == .off)
        monitor.repeatMode = savedRepeat

        // Календарь: событие попадает в свой день и убирается.
        let eventsBefore = monitor.events.count
        monitor.addEvent("проверка календаря", on: Date())
        check("календарь: событие добавилось",
              monitor.events.count == eventsBefore + 1
                  && monitor.events(on: Date()).contains { $0.title == "проверка календаря" })
        if let index = monitor.events.firstIndex(where: { $0.title == "проверка календаря" }) {
            monitor.removeEvent(at: index)
        }
        check("календарь: событие убралось", monitor.events.count == eventsBefore)

        // Ласка: уходит до нуля, и на нуле аватар прячется.
        check("ласка: без ласки падает до нуля",
              Monitor.decay(affection: 40, minutesSinceTouch: 180 + 60 * 60) == 0)
        check("ласка: первые три часа не меняется",
              Monitor.decay(affection: 40, minutesSinceTouch: 120) == 40)
        check("ласка: не уходит в минус",
              Monitor.decay(affection: 5, minutesSinceTouch: 180 + 60 * 40) == 0)

        // Микрофон: важно знать, какой вход выбран и есть ли встроенный.
        print("микрофон: вход по умолчанию = \(AudioInput.name(of: AudioInput.defaultDevice) ?? "нет")")
        check("микрофон: выбранный вход известен", !AudioInput.currentName.isEmpty)
        if Bundle.main.bundleIdentifier == "ru.nora.desktop.test-runner",
           AudioInput.defaultDevice == 0, AudioInput.builtInDevice == nil {
            print("SKIP hardware: Core Audio не видит входов. Встроенный микрофон требует проверки на Mac.")
            check("микрофон: без устройства отображается запасная подпись",
                  AudioInput.name(of: 0) == nil && AudioInput.currentName == "микрофон по умолчанию")
        } else {
            check("микрофон: встроенный найден", AudioInput.builtInDevice != nil)
        }

        // Будильник: время вводится как угодно — «7:30», «0730», «7.30», «7».
        check("будильник: ручной ввод времени понимается",
              AlarmScreen.parseTime("7:30")! == (7, 30) && AlarmScreen.parseTime("0730")! == (7, 30)
                  && AlarmScreen.parseTime("23.05")! == (23, 5) && AlarmScreen.parseTime("7")! == (7, 0)
                  && AlarmScreen.parseTime("25:00") == nil && AlarmScreen.parseTime("абв") == nil)
        // Ключ Resend узнаётся по виду и ведёт к шаблону для писем с кодами.
        check("почта: ключ Resend узнаётся",
              KeyPaste.candidates(for: "re_123abc").map(\.title) == ["Resend"]
                  && ApiKeyStore.templates.contains { $0.title == "Resend" })

        // Кнопки-значки: VoiceOver называет их по-русски, а не именем значка.
        check("кнопка-значок называется по-русски",
              makeCircleButton("trash", diameter: 26, target: NSObject(), action: #selector(NSObject.description))
                  .accessibilityLabel() == "Удалить"
                  && makeCircleButton("play.fill", diameter: 26, title: "Свой", target: NSObject(),
                                      action: #selector(NSObject.description)).accessibilityLabel() == "Свой")

        // Свой фон: текст по его яркости — на тёмно-красном светлый, на розовом и белом тёмный.
        check("тема: текст по яркости своего фона",
              Theme.luminance(NSColor(srgbRed: 0.345, green: 0, blue: 0.012, alpha: 1)) < 0.179
                  && Theme.luminance(NSColor(srgbRed: 1, green: 0.45, blue: 0.53, alpha: 1)) > 0.179
                  && Theme.luminance(.white) > 0.179 && Theme.luminance(.black) < 0.179)

        // Иконки приложения: каждый рисунок в каждом цвете рисуется, знак читается на фоне.
        let iconTotal = AppIcons.designs.count * AppIcons.palettes.count
        var iconsDrawn = 0
        for design in AppIcons.designs {
            for palette in AppIcons.palettes {
                let rep = AppIcons.bitmap(design: design.key, palette: palette, pixels: 64)
                let corner = rep.colorAt(x: 1, y: 1)?.alphaComponent ?? 1
                let middle = rep.colorAt(x: 32, y: 32)?.alphaComponent ?? 0
                if corner < 0.05 && middle > 0.95 { iconsDrawn += 1 }
            }
        }
        check("иконки: все \(iconTotal) рисуются", iconsDrawn == iconTotal)
        func luminance(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
        }
        check("иконки: знак контрастный во всех цветах", AppIcons.palettes.allSatisfy { palette in
            let a = luminance(palette.mark), b = luminance(palette.background)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05) >= 2
        })
        check("иконки: чёрная и белая — с оранжевым",
              ["black", "white"].allSatisfy { key in
                  let accent = AppIcons.palette(key).accent.usingColorSpace(.sRGB)
                  return (accent?.redComponent ?? 0) > 0.95 && (accent?.blueComponent ?? 1) < 0.1
              })

        // Плавность: пружина без перелёта доходит до цели и на частых, и на редких кадрах.
        var spring = SmoothSpring(0, response: 0.4)
        spring.target = 1
        var springOvershoot = false
        for _ in 0..<240 {
            spring.step(1.0 / 120)
            if spring.value > 1.0001 { springOvershoot = true }
        }
        check("плавность: пружина доходит до цели без перелёта", abs(spring.value - 1) < 0.001 && !springOvershoot)
        var coarse = SmoothSpring(0, response: 0.4)
        coarse.target = 1
        for _ in 0..<40 { coarse.step(1.0 / 20) }
        check("плавность: пружина устойчива на редких кадрах", abs(coarse.value - 1) < 0.001)

        // Прогулка: разгон и торможение плавные, встаёт точно в цель и не проскакивает её.
        let walker = PetRoamer()
        let goal = CGPoint(x: 600, y: 200)
        walker.begin(from: .zero, to: goal, plan: .stroll, speed: 110)
        var walkFrames = 0, walkAccel: CGFloat = 0, walkStep: CGFloat = 0, walkPassed = false
        var walkVelocity = CGVector.zero, walkLast = CGPoint.zero
        while walker.isMoving && walkFrames < 120 * 30 {
            _ = walker.step(1.0 / 120)
            walkFrames += 1
            if walker.isMoving {
                let v = walker.velocity
                walkAccel = max(walkAccel, hypot(v.dx - walkVelocity.dx, v.dy - walkVelocity.dy) * 120)
                walkVelocity = v
            }
            walkStep = max(walkStep, hypot(walker.position.x - walkLast.x, walker.position.y - walkLast.y))
            walkLast = walker.position
            let beyond = ((walker.position.x - goal.x) * goal.x + (walker.position.y - goal.y) * goal.y) / hypot(goal.x, goal.y)
            if beyond > 1 { walkPassed = true }
        }
        print("прогулка: \(walkFrames) кадров, ускорение до \(Int(walkAccel)), шаг за кадр до \(String(format: "%.2f", walkStep))")
        check("прогулка: доходит точно до цели", !walker.isMoving && walker.position == goal && walkFrames < 120 * 20)
        check("прогулка: без рывков — ускорение в пределах", walkAccel <= walker.acceleration + 1)
        check("прогулка: не проскакивает цель", !walkPassed)
        check("прогулка: за кадр — не больше пары точек", walkStep < 2)
        let screenArea = CGRect(x: 0, y: 40, width: 1440, height: 820), petSize = CGSize(width: 300, height: 540)
        var walkInside = true
        for plan in [PetRoamer.Plan.stroll, .explore, .edge, .visit] {
            for _ in 0..<50 {
                let p = PetRoamer.destination(plan: plan, visible: screenArea, size: petSize,
                                              current: CGPoint(x: 600, y: 40), mouse: CGPoint(x: 700, y: 500))
                if p.x < screenArea.minX || p.x + petSize.width > screenArea.maxX
                    || p.y < screenArea.minY || p.y + petSize.height > screenArea.maxY { walkInside = false }
            }
        }
        check("прогулка: всегда целиком на экране", walkInside)
        // Середину экрана Нора не занимает: цель всегда у края (бок или низ).
        var walkEdges = true
        for plan in [PetRoamer.Plan.stroll, .explore, .edge, .visit] {
            for _ in 0..<50 {
                let p = PetRoamer.destination(plan: plan, visible: screenArea, size: petSize,
                                              current: CGPoint(x: 600, y: 40), mouse: CGPoint(x: 700, y: 500))
                let center = p.x + petSize.width / 2
                if center - screenArea.minX > screenArea.width * 0.22 + 1, screenArea.maxX - center > screenArea.width * 0.22 + 1,
                   p.y - screenArea.minY > screenArea.height * 0.2 + 1 { walkEdges = false }
            }
        }
        check("прогулка: не ходит посреди экрана", walkEdges
              && PetRoamer.edge(CGPoint(x: 570, y: 300), visible: screenArea, size: petSize) != CGPoint(x: 570, y: 300))

        // Виджеты: размер за правый нижний угол — одним движением.
        check("виджет: тянем вправо — ширина 2",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 60, dy: 0).cols == 2)
        check("виджет: тянем вниз — высота 2",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 0, dy: -60).rows == 2)
        check("виджет: тянем влево и вверх — обратно 1×1",
              WidgetsScreen.proposedSize(cols: 2, rows: 2, dx: -60, dy: 60)
                  == (cols: 1, rows: 1))
        check("виджет: мелкое дрожание размер не меняет",
              WidgetsScreen.proposedSize(cols: 1, rows: 1, dx: 12, dy: -9)
                  == (cols: 1, rows: 1))

        // Голосовые команды: только разбор фразы, ничего не открываем.
        let phrases: [(String, VoiceIntent?)] = [
            ("Нора, открой браузер", .openBrowser),
            ("открой, пожалуйста, ютуб", .openURL("https://www.youtube.com")),
            ("Зайди на habr.com", .openURL("https://habr.com")),
            ("открой сайт ютуб точка ком", .openURL("https://www.youtube.com")),
            ("зайди на github точка ком", .openURL("https://github.com")),
            ("открой example точка ком", .openURL("https://example.com")),
            ("найди в интернете рецепт блинов", .webSearch("рецепт блинов")),
            ("загугли курс доллара", .webSearch("курс доллара")),
            ("найди на ютубе лофи", .youtubeSearch("лофи")),
            ("найди в Finder отчёт", .finderSearch("отчет")),
            ("найди отчет в файндере", .finderSearch("отчет")),
            ("найди файл презентация", .finderSearch("презентация")),
            ("открой загрузки", .openFolder("~/Downloads")),
            ("открой папку документы", .openFolder("~/Documents")),
            ("открой телеграм", .openApp("телеграм")),
            ("запусти калькулятор", .openApp("калькулятор")),
            ("включи телеграм", .openApp("телеграм")),
            ("закрой калькулятор", .quitApp("калькулятор")),
            ("пауза", .musicPause),
            ("громкость 30", .setVolume(30)),
            ("сделай скриншот", .screenshot),
            ("напомни открыть браузер", nil),
            ("запиши купить хлеб", nil),
            ("включи таймер на 5 минут", nil),
        ]
        for (phrase, expected) in phrases {
            let got = VoiceCommands.parse(phrase)
            check("голос: «\(phrase)»" + (got == expected ? "" : " → \(String(describing: got))"),
                  got == expected)
        }
        check("голос: калькулятор находится на этом Mac",
              Monitor.findApplication("калькулятор") != nil)
        check("голос: «телеграмму» тоже узнаётся как Telegram",
              VoiceCommands.appAliases["телеграм"] == "Telegram")

        // Живой человек из папки с видео: речь, качество кусочков, видеофайлы.
        do {
            // Тишина 1 с, «речь» 1 с (тон 220 Гц), тишина 1 с — речь найдена посередине.
            var audio = [Float](repeating: 0.001, count: 48000)
            for index in 16000..<32000 { audio[index] = 0.3 * sin(Float(index) * 2 * .pi * 220 / 16000) }
            let mask = PersonVideoProcessor.speechMask(audio)
            let speech = mask.indices.filter { mask[$0] }
            check("человек: речь найдена там, где говорят",
                  !speech.isEmpty && speech.first! >= 45 && speech.first! <= 55 && speech.last! <= 115)
            check("человек: в тишине речи нет", PersonVideoProcessor.speechMask([Float](repeating: 0.001, count: 32000))
                .allSatisfy { !$0 })
            let steady = (0..<16).map { PersonVideoProcessor.Look(time: Double($0) / 4, face: CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.2)) }
            let shaky = (0..<16).map { PersonVideoProcessor.Look(time: Double($0) / 4,
                                                                  face: $0 % 2 == 0 ? CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.2) : nil) }
            check("человек: неподвижный кусочек лучше дрожащего",
                  PersonVideoProcessor.quality(steady) > PersonVideoProcessor.quality(shaky) + 0.3)
            check("человек: .MOV с iPhone — видео", VideoAvatarProgress.isVideo(URL(fileURLWithPath: "/tmp/IMG_3451.MOV")))
            check("человек: фото — не видео", !VideoAvatarProgress.isVideo(URL(fileURLWithPath: "/tmp/photo.jpg")))
            let pose = PersonClip(id: "t", video: "a.jpg", kind: .photo, frameCount: 1, fps: 1, quality: 0.8,
                                  leftEye: CGPoint(x: 0.4, y: 0.2), rightEye: CGPoint(x: 0.6, y: 0.2),
                                  mouth: CGPoint(x: 0.5, y: 0.3), eyeSize: CGSize(width: 0.05, height: 0.03), mouthSize: 0.08)
            check("человек: поза с фото моргает и говорит губами", pose.face.eyes.count == 2 && pose.face.mouthWidth > 0)
            check("человек: .HEIC — фото", PersonVideoProcessor.isPhoto(URL(fileURLWithPath: "/tmp/IMG_1.HEIC")))
            check("человек: голос из видео есть в списке голосов",
                  monitor.voiceOptions.contains { $0.id == PersonVoice.choice })
        }

        // Музыка: только на примерных плейлистах (NORA_MUSIC_DEMO=1) — они
        // живут в памяти, и настоящие плейлисты проверка не трогает.
        if ProcessInfo.processInfo.environment["NORA_MUSIC_DEMO"] != nil {
            monitor.loadPlaylists()
            let likes = Monitor.likesPlaylistName
            let likesCount = { monitor.playlists.first { $0.name == likes }?.tracks.count ?? -1 }
            let before = likesCount()
            guard let run = monitor.playlists.firstIndex(where: { $0.name == "Тренировка" }) else {
                check("музыка: примерный плейлист найден", false)
                print(failures == 0 ? "ИТОГ: все проверки пройдены" : "ИТОГ: провалов \(failures)")
                return
            }
            let path = monitor.playlists[run].tracks[0].path
            monitor.setTrackLiked(path: path, true)
            check("музыка: сердечко добавляет трек в «\(likes)»", likesCount() == before + 1)
            check("музыка: сердечко видно и в исходном плейлисте",
                  monitor.playlists[run].tracks[0].liked && monitor.isTrackLiked(path: path))
            monitor.setTrackLiked(path: path, false)
            check("музыка: снятое сердечко убирает трек из «\(likes)»", likesCount() == before)
            check("музыка: и в исходном плейлисте тоже", !monitor.isTrackLiked(path: path))
        }

        // Без видимого окна системные метрики редеют, а таймер продолжает отсчёт.
        MainActor.assumeIsolated { monitor.start() }
        monitor.addTimer(title: "проверка фонового таймера", seconds: 10)
        let initialSamples = monitor.sampleCount
        RunLoop.current.run(until: Date().addingTimeInterval(2.3))
        if let index = monitor.timers.firstIndex(where: { $0.title == "проверка фонового таймера" }) {
            check("таймер: отсчёт без видимого окна", monitor.timers[index].remaining <= 8)
            monitor.removeTimer(index)
        } else {
            check("таймер: отсчёт без видимого окна", false)
        }
        check("мониторинг: фоновый отсчёт без лишних замеров", monitor.sampleCount == initialSamples)
        print(failures == 0 ? "ИТОГ: все проверки пройдены" : "ИТОГ: провалов \(failures)")
    }

}

func prepareForLaunch() {
    if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--claude-usage-statusline" {
        do {
            let limit = 256 * 1024
            if let input = try FileHandle.standardInput.read(upToCount: limit + 1), input.count <= limit {
                try AIUsageReader.recordClaudeStatusLine(input)
            }
            exit(0)
        } catch {
            fputs("Nora could not save Claude usage limits.\n", stderr)
            exit(1)
        }
    }


    // Run the same self-test and menu code in a dedicated, background-only test bundle.
    // The regular app still uses AppKit's launch sequence and the physical device check.
    if CommandLine.arguments.contains("--isolated-self-test") {
        let environment = ProcessInfo.processInfo.environment
        guard environment["NORA_SELF_TEST"] == "1", environment["NORA_DEMO"] == "1",
              environment["NORA_DATA_DIR"] != nil, environment["CFFIXED_USER_HOME"] != nil,
              Bundle.main.bundleIdentifier == "ru.nora.desktop.test-runner",
              Bundle.main.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "BNDL" else { exit(2) }
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            let delegate = AppDelegate()
            NSApp.delegate = delegate
            Theme.applyAppearance()
            delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
            withExtendedLifetime(delegate) { RunLoop.current.run(until: Date().addingTimeInterval(3)) }
        }
        exit(3)
    }

    if CommandLine.arguments.contains("--preview-pistachio-smoke") {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else { exit(2) }
        setenv("NORA_DEMO", "1", 1)
        _ = NSApplication.shared
        let passed = MainActor.assumeIsolated { DeveloperPreview.pistachioCheck() }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-scenario-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { ScenarioStore.previewCheck() && Localizer.previewCheck() && DeveloperPreview.avatarNightGazeCheck() }
        if passed { print("PASS: scenario actions and restoring original language labels after a custom translation") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-lyrics-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { Lyrics.layoutCheck() && PlayerScreen.playbackLayoutCheck() && CapturePanel.layoutCheck() && ReadingImport.fixtureCheck()
            && PhoneCard.image(String(repeating: "я", count: 601)) == nil
            && PhoneCard.image("Молоко и хлеб")?.representations.count == 1 }
        if passed { print("PASS: lyrics mode and close controls fit, current timestamp renders in the overlay") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-icon-audit-smoke") {
        _ = NSApplication.shared
        let passed = MainActor.assumeIsolated { DeveloperPreview.iconAuditTest() }
        if passed { print("PASS: navigation and picker symbols, replacement for a missing icon and saturated palette contrast") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-direct-shortcut-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { AppDelegate.directShortcutCheck() }
        if passed { print("PASS: all direct section bindings, quick actions, searchable names and no collisions") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-action-journal-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { Monitor.shared.actionJournalCheck() }
        if passed { print("PASS: legacy journal, replay routing, pin persistence, search, history cap and incognito") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-launch-shortcut-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { CommandsScreen.shortcutCheck() }
        if passed { print("PASS: shortcut section and voice aliases") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-daily-note-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = MainActor.assumeIsolated { NotesScreen.dailyNoteCheck() }
        if passed { print("PASS: the Notes button, voice and typed commands open one daily note") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-legacy-stop-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = Monitor.shared.legacyStopCheck()
        if passed { print("PASS: legacy stop waits for the final words and ignores a cancelled timeout") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-dictation-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = AssistantScreen.composerDictationCheck()
        if passed { print("PASS: transcript becomes an editable draft, re-record replaces speech, Escape and chat changes cancel") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-chat-draft-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        let passed = AssistantScreen.draftIsolationCheck()
        if passed { print("PASS: AppKit composer isolates drafts, routes late attachments and restores after restart") }
        exit(passed ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-reminder-smoke") {
        _ = NSApplication.shared
        setenv("NORA_DEMO", "1", 1)
        exit(Monitor.shared.reminderScheduleTest() && AssistantScreen.localCommandCheck() ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-search-smoke") {
        setenv("NORA_DEMO", "1", 1)
        exit(MainActor.assumeIsolated { DeveloperPreview.contentSearchTest() } ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-speech-smoke") {
        setenv("NORA_DEMO", "1", 1)
        exit(MainActor.assumeIsolated { DeveloperPreview.speechInterruptionTest() } ? 0 : 1)
    }

    if CommandLine.arguments.contains("--preview-glass-smoke") {
        exit(MainActor.assumeIsolated { DeveloperPreview.glassLayoutTest() && DeveloperPreview.instrumentAccessibilityTest() } ? 0 : 1)
    }

    if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--preview-smoke" {
        guard let bundle = Bundle(path: CommandLine.arguments[2]) else { exit(1) }
        exit(MainActor.assumeIsolated { DeveloperPreview.smokeTest(bundle: bundle, sectionIDs: WorkspaceNavigation.sections.map(\.screen)) } ? 0 : 1)
    }

    if DeveloperPreview.isEnabled {
        let container = "/Library/Containers/ru.nora.desktop.developer-preview/Data"
        guard NSHomeDirectory().hasSuffix(container) else {
            fputs("Developer Preview requires its App Sandbox container.\n", stderr)
            exit(1)
        }
        setenv("NORA_DEMO", "1", 1)
        setenv("NORA_DEVELOPER_PREVIEW", "1", 1)
    }

    /* Служебная проверка раскладки: работает без оконного сервера, поэтому
       применима и там, где приложение не может открыть окно. */
    if ProcessInfo.processInfo.environment["NORA_LAYOUT_CHECK"] != nil {
        MainActor.assumeIsolated { LayoutCheck.run() }
        exit(0)
    }

    // Настройки возвращаем из копии до того, как Нора их прочитает. Служебные
    // проверки работают на настоящих настройках и копию не трогают.

    if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("NORA_") }) {
        SettingsSync.startAtLaunch()
    }
}
