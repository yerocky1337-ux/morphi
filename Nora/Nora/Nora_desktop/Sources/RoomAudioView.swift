import AppKit

/// The home screen and the player use the same controls. No audio from the
/// Mac is captured or redirected. Snapserver owns the streams and groups.
final class RoomAudioView: NSView {
    override var isFlipped: Bool { true }
    private let header = NSTextField(labelWithString:"Звук по комнатам")
    private let note = NSTextField(labelWithString:"")
    private let retry = MusicButton("arrow.clockwise","Обновить колонки",.flat)
    private let setup = MusicButton("slider.horizontal.3","Подключение к mini_Nora",.flat)
    private var speakers = [RoomSpeakerView]()
    private var data: HomeAudio?
    private var request: Task<Void,Never>?
    private var nextRead = Date.distantPast
    private var changing = false
    private let notices = NotificationSubscriptions()
    private var lastWidth: CGFloat = 0
    private var connection: HomeConnection?
    private let compact: Bool
    var onSetup: (() -> Void)?

    init(compact: Bool = false) {
        self.compact = compact
        super.init(frame:.zero)
        translatesAutoresizingMaskIntoConstraints = false
        header.font = Theme.text(17,.bold)
        header.textColor = MusicStyle.ink
        note.font = Theme.text(12)
        note.lineBreakMode = .byTruncatingTail
        setup.isHidden = !compact
        for item in [header,note,setup,retry] as [NSView] { addSubview(item) }
        retry.run = { [weak self] _ in self?.refresh(force:true) }
        setup.run = { [weak self] _ in
            self?.onSetup?()
            HomeSetup.shared.present()
        }
        notices.observe(HomeSetup.changed) { [weak self] in self?.clear() }
        notices.observe(.init("noraWillLock")) { [weak self] in self?.clear() }
        if Monitor.isDemo { show(Self.demo) }
    }
    required init?(coder: NSCoder) { nil }
    deinit { request?.cancel() }

    private var columns: Int { compact || bounds.width < 750 ? 1 : bounds.width < 1140 ? 2 : 3 }
    override var intrinsicContentSize: NSSize {
        let n = min(max(1,speakers.count),columns)
        return NSSize(width:NSView.noIntrinsicMetric,height:63+CGFloat((speakers.count+n-1)/n)*119)
    }
    override func layout() {
        super.layout()
        let w = bounds.width
        if w != lastWidth { lastWidth = w; invalidateIntrinsicContentSize() }
        let textW = max(1,w-(compact ? 103 : 56))
        header.frame = NSRect(x:0,y:0,width:textW,height:24)
        note.frame = NSRect(x:0,y:27,width:textW,height:20)
        setup.frame = NSRect(x:w-90,y:0,width:44,height:44)
        retry.frame = NSRect(x:w-44,y:0,width:44,height:44)
        let n = min(max(1,speakers.count),columns)
        let width = floor(max(1,w+12)/CGFloat(n))-12
        for (i,speaker) in speakers.enumerated() {
            speaker.frame = NSRect(x:CGFloat(i%n)*(width+12),y:58+CGFloat(i/n)*119,
                                   width:max(1,width),height:108)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { clear() }
        super.viewWillMove(toWindow:newWindow)
    }

    func clear() {
        request?.cancel()
        request = nil
        connection = nil
        changing = false
        nextRead = .distantPast
        data = nil
        speakers.forEach { $0.removeFromSuperview() }
        speakers.removeAll()
        setNote("Здесь появятся колонки Snapcast")
        retry.isEnabled = true
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func setNote(_ text: String, warning: Bool = false) {
        note.stringValue = text
        note.toolTip = text
        note.textColor = warning ? Theme.warn : MusicStyle.secondary
    }

    func refresh(force: Bool = false) {
        guard !isHiddenOrHasHiddenAncestor, !AppLock.shared.isLocked else { return }
        if Monitor.isDemo {
            if data == nil || force { show(Self.demo) }
            return
        }
        guard request == nil, force || Date() >= nextRead, window?.occlusionState.contains(.visible) == true else { return }
        if connection == nil { connection = HomeSetup.shared.current }
        guard connection != nil else {
            nextRead = .distantFuture
            setNote("Подключите сервер mini_Nora для управления Snapcast.")
            return
        }
        loadAudio(nil)
    }

    private func loadAudio(_ change: AudioChange?) {
        guard let connection, !AppLock.shared.isLocked, !changing else { return }
        request?.cancel()
        changing = change != nil
        retry.isEnabled = false
        if changing {
            for speaker in speakers { speaker.block() }
            setNote("Проверяю изменение…")
        } else if data == nil { setNote("Запрашиваю колонки…") }
        request = Task { [weak self] in
            let client = HomeClient(connection)
            do {
                let latest: HomeAudio
                if let change { latest = try await client.changeSound(change) }
                else { latest = try await client.sound() }
                guard let self, !Task.isCancelled, !AppLock.shared.isLocked else { return }
                self.show(latest)
                self.nextRead = Date().addingTimeInterval(latest.speakers.contains(where:\.online) ? 5 : 20)
            } catch {
                guard let self, !Task.isCancelled, !AppLock.shared.isLocked else { return }
                self.nextRead = Date().addingTimeInterval(20)
                for speaker in self.speakers { speaker.block(stale:true) }
                self.setNote(error.localizedDescription,warning:true)
            }
            guard let self, !Task.isCancelled else { return }
            self.request = nil
            self.changing = false
            self.retry.isEnabled = true
        }
    }

    private func show(_ fresh: HomeAudio) {
        data = fresh
        let connected = fresh.speakers.filter(\.online)
        let online = connected.count
        let together = Dictionary(grouping: connected.compactMap(\.stream).filter { !$0.isEmpty }, by: { $0 })
            .filter { $0.value.count > 1 }.sorted { $0.key < $1.key }
        let detail = together.map { " · \($0.key): \($0.value.count) кол." }.joined()
        let count = fresh.speakers.count
        setNote(count == 0 ? "Укажите колонки в файле data/rooms.json на сервере." :
            (Monitor.isDemo ? "Демо" : "Snapcast")+" · В сети \(online) из \(count)" + detail)
        if speakers.map(\.speakerID) != fresh.speakers.map(\.id) {
            speakers.forEach { $0.removeFromSuperview() }
            speakers = fresh.speakers.map { item in
                let speaker = RoomSpeakerView(item.id)
                speaker.change = { [weak self] command in self?.change(command) }
                speaker.pick = { [weak self] button in self?.pick(item.id,at:button) }
                addSubview(speaker)
                return speaker
            }
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
        for (speaker,value) in zip(speakers,fresh.speakers) { speaker.display(value) }
    }

    private func change(_ command: AudioChange) {
        guard !changing, var data, !AppLock.shared.isLocked,
              let i = data.speakers.firstIndex(where:{ $0.id == command.id && $0.writable && $0.online }) else { return }
        if Monitor.isDemo {
            switch command {
            case .level(_,let n): data.speakers[i].percent = n
            case .mute(_,let muted): data.speakers[i].muted = muted
            case .stream(_,let group,_,let stream):
                for i in data.speakers.indices where data.speakers[i].group == group { data.speakers[i].stream = stream }
            }
            show(data)
        } else { loadAudio(command) }
    }
    private func pick(_ id: String, at button: NSButton) {
        guard let data, let speaker = data.speakers.first(where: { $0.id == id }),
              speaker.canSwitch, let group = speaker.group else { return }
        let members = data.members(of:group)
        let menu = NSMenu()
        for source in data.streams {
            let item = menu.addItem(withTitle:source,action:#selector(selectStream(_:)),keyEquivalent:"")
            item.representedObject = AudioChange.stream(id,group:group,members:members.map(\.id),stream:source)
            item.state = source == speaker.stream ? .on : .off
            item.target = self
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.maxY),in:button)
    }
    @objc private func selectStream(_ item: NSMenuItem) {
        guard let command = item.representedObject as? AudioChange, let data,
              case let .stream(id,group,ids,stream) = command, data.streams.contains(stream),
              data.speakers.contains(where:{ $0.id == id && $0.stream != stream && $0.canSwitch }),
              !AppLock.shared.isLocked else { return }
        let rooms = data.members(of:group)
        guard Set(rooms.map(\.id)) == Set(ids) else { refresh(force:true); return }
        if ids.count > 1 {
            let alert = NSAlert()
            alert.messageText = "Переключить всю группу на «\(stream)»?"
            alert.informativeText = rooms.map(\.roomName).joined(separator:", ")
            alert.addButton(withTitle:"Переключить")
            alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        change(command)
    }

    private static let demo = HomeAudio(speakers:[
        .init(id:"speaker-living",room:"living",roomName:"Гостиная",name:"Дом",online:true,writable:true,
              group:"main",groupName:"Вместе",groupMuted:false,stream:"Музыка",title:"Между огнями",artist:"Нора",
              status:"playing",canSwitch:true,muted:false,percent:46),
        .init(id:"speaker-study",room:"study",roomName:"Кабинет",name:"Стол",online:true,writable:true,
              group:"main",groupName:"Вместе",groupMuted:false,stream:"Музыка",title:"Между огнями",artist:"Нора",
              status:"playing",canSwitch:true,muted:true,percent:24),
        .init(id:"speaker-hall",room:"hall",roomName:"Прихожая",name:"Вход",online:false,writable:false,
              group:nil,groupName:nil,groupMuted:false,stream:nil,title:nil,artist:nil,
              status:"unknown",canSwitch:false,muted:false,percent:0)
    ],streams:["Музыка","Радио"])

    static func check() -> Bool {
        guard Monitor.isDemo else { return false }
        let view = RoomAudioView(compact:true)
        guard view.speakers.count == 3, view.speakers[0].level.isEnabled,
              !view.speakers[2].level.isEnabled else { return false }
        let first = view.speakers[0]
        view.change(.level("speaker-living",36))
        view.change(.mute("speaker-living",true))
        guard first === view.speakers[0], first.level.integerValue == 36,
              view.data?.speakers[0].muted == true else { return false }
        view.change(.stream("speaker-living",group:"main",members:["speaker-living","speaker-study"],stream:"Радио"))
        guard view.data?.members(of:"main").allSatisfy({ $0.stream == "Радио" }) == true else { return false }
        view.clear()
        return view.speakers.isEmpty
    }
}

private final class RoomSpeakerView: NSView {
    override var isFlipped: Bool { true }
    let speakerID: String
    let level = NSSlider()
    private let title = NSTextField(labelWithString:"")
    private let detail = NSTextField(labelWithString:"")
    private let percent = NSTextField(labelWithString:"")
    private let mute = MusicButton("speaker.wave.2","Выключить звук",.flat)
    private let source = MusicButton("chevron.down","Выбрать поток",.soft)
    private var current: HomeSpeaker?
    var change: ((AudioChange) -> Void)?
    var pick: ((NSButton) -> Void)?

    init(_ id: String) {
        speakerID = id
        super.init(frame:.zero)
        wantsLayer = true
        layer?.backgroundColor = MusicStyle.chrome.cgColor
        layer?.cornerRadius = 13
        title.font = Theme.text(15,.semibold)
        title.textColor = MusicStyle.ink
        detail.font = Theme.text(12)
        percent.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        percent.textColor = MusicStyle.ink
        percent.alignment = .right
        for item in [title,detail,percent,mute,source,level] as [NSView] { addSubview(item) }
        for label in [title,detail,percent] { label.lineBreakMode = .byTruncatingTail }
        level.minValue = 0
        level.maxValue = 100
        level.isContinuous = false
        level.target = self
        level.action = #selector(setVolume)
        level.trackFillColor = MusicStyle.accent
        mute.run = { [weak self] _ in
            guard let self, let current = self.current else { return }
            self.change?(.mute(current.id,!current.muted))
        }
        source.run = { [weak self] sender in self?.pick?(sender) }
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let w = bounds.width
        let buttonW = min(150,floor(w*0.39))
        title.frame = NSRect(x:16,y:11,width:max(1,w-buttonW-32),height:21)
        detail.frame = NSRect(x:16,y:34,width:max(1,w-buttonW-32),height:18)
        source.frame = NSRect(x:w-buttonW-9,y:9,width:buttonW,height:44)
        mute.frame = NSRect(x:4,y:56,width:44,height:44)
        level.frame = NSRect(x:52,y:66,width:max(1,w-122),height:24)
        percent.frame = NSRect(x:w-64,y:69,width:50,height:19)
    }
    func display(_ value: HomeSpeaker) {
        current = value
        title.stringValue = value.roomName
        title.toolTip = [value.name,value.groupName].compactMap { $0 }.joined(separator:" · ")
        detail.stringValue = value.detail
        detail.toolTip = value.detail
        detail.textColor = value.online ? MusicStyle.secondary : Theme.warn
        source.isHidden = !value.online
        let stream = value.stream ?? "Поток"
        source.caption = stream.count > 11 ? String(stream.prefix(10))+"…" : stream
        source.label([value.groupName,stream].compactMap { $0 }.joined(separator:" · "))
        source.icon = value.canSwitch ? "chevron.down" : ""
        source.isEnabled = value.canSwitch
        let enabled = value.online && value.writable
        level.isEnabled = enabled
        if !(level.cell?.isHighlighted ?? false) { level.integerValue = value.percent }
        level.setAccessibilityLabel("Громкость · "+value.roomName)
        level.setAccessibilityValueDescription("\(value.percent) %")
        mute.icon = value.muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        mute.label((value.muted ? "Включить звук · " : "Выключить звук · ")+value.roomName)
        mute.isEnabled = enabled
        mute.color = value.muted ? MusicStyle.accent : MusicStyle.ink
        percent.stringValue = value.online ? "\(value.percent) %" : "—"
    }
    func block(stale: Bool = false) {
        level.isEnabled = false
        source.isEnabled = false
        mute.isEnabled = false
        if stale { detail.stringValue = "Данные устарели" }
    }
    @objc private func setVolume() { change?(.level(speakerID,level.integerValue)) }
}
