import AppKit
import CoreGraphics

/// Жесты наушников и медиаклавиши. AirPods на двойное нажатие шлют «следующий трек»,
/// на тройное — «предыдущий»: те же NSSystemDefined-события, что у клавиш ⏯ ⏭ ⏮.
///
/// Система отдаёт их тому приложению, которое считает «играющим». Музыка Норы звучит
/// внутри страницы сервиса (WKWebView), и для системы играет она, а не Нора: команды
/// до NowPlayingBridge не доходят. Поэтому Нора слушает жесты сама.
///
/// Без доступа «Мониторинг ввода» система разрешает создать слушатель, но события
/// до него не доводит, — поэтому доступ просим один раз при первом включении музыки.
final class MediaKeys {

    static let shared = MediaKeys()

    /// Можно ли забрать команду себе: играет музыка Норы, а не Music или Spotify.
    var canHandle: () -> Bool = { false }
    /// Что сделать с командой.
    var perform: (MediaKeyCode.Action) -> Void = { _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var consuming = false
    private var askedAccess = false
    private var handledAt = Date.distantPast
    /// Сколько времени после нашего действия MPRemoteCommandCenter не повторяет команду.
    private let repeatWindow: TimeInterval = 0.5

    private init() {}

    /// Ставит слушатель, если доступ уже выдан. Ничего не спрашивает.
    func start() {
        install()
    }

    /// Команду уже выполнили по жесту наушников — второй раз не надо.
    func consumedRecently() -> Bool {
        Date().timeIntervalSince(handledAt) < repeatWindow
    }

    /// Слушаем ли события.
    var isListening: Bool { tap != nil }

    /// Просит «Мониторинг ввода» и ставит слушатель. Вызывается при первом включении музыки.
    func requestAccess() {
        if tap == nil, !askedAccess {
            askedAccess = true
            if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
        }
        install()
        // Доступ могут выдать, не перезапуская Нору, — пробуем ещё несколько раз.
        for delay in [2.0, 5.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.install() }
        }
    }

    private func install() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << MediaKeyCode.systemDefined)
        let info = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            return Unmanaged<MediaKeys>.fromOpaque(info).takeUnretainedValue().handle(type: type, event: event)
        }
        // Перехватывающий tap (доступ «Универсальный доступ») заодно не даёт системе
        // выполнить ту же команду второй раз.
        if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                       options: .defaultTap, eventsOfInterest: mask,
                                       callback: callback, userInfo: info) {
            tune(tap, consuming: true)
            return
        }
        // Без «Мониторинга ввода» слушатель создаётся, но событий не получает — не ставим.
        guard CGPreflightListenEventAccess(),
              let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: callback, userInfo: info) else { return }
        tune(tap, consuming: false)
    }

    private func tune(_ tap: CFMachPort, consuming: Bool) {
        self.tap = tap
        self.consuming = consuming
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == MediaKeyCode.systemDefined,
              let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == MediaKeyCode.auxSubtype else {
            return Unmanaged.passUnretained(event)
        }
        let data = ns.data1
        let keyCode = MediaKeyCode.keyCode(data)
        guard let action = MediaKeyCode.action(keyCode: keyCode, down: true),
              canHandle() else { return Unmanaged.passUnretained(event) }
        if MediaKeyCode.isDown(data) {
            handledAt = Date()
            DispatchQueue.main.async { [weak self] in self?.perform(action) }
        }
        // Свою клавишу не отдаём системе: иначе она выполнит команду ещё раз.
        return consuming ? nil : Unmanaged.passUnretained(event)
    }
}
