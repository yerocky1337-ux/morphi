import AppKit
import UniformTypeIdentifiers

// MARK: - Расширения

/// «Расширения» в раскладке панелей: слева карточка аватара (образ, ласка,
/// погладить и покормить), справа модули — каждый строкой с кнопкой
/// установки, — и голосовые надстройки.
final class ExtensionsScreen: ScreenView {

    private static let creativeServices: [(title: String, url: String, note: String)] = [
        ("Nano Banana · изображения", "https://gemini.google.com/app", "Создание и изменение изображений в Gemini. Нужен вход Google; бесплатная квота зависит от аккаунта и региона."),
        ("Bing Image Creator · изображения", "https://www.bing.com/images/create", "Бесплатные изображения с ограничениями скорости и квоты. Нужен аккаунт Microsoft."),
        ("Adobe Firefly · изображения и видео", "https://firefly.adobe.com/", "Есть бесплатные ежедневные генерации изображений и видео. Доступные модели и лимиты показаны на сайте."),
        ("Ideogram · изображения", "https://ideogram.ai/", "Бесплатные еженедельные кредиты при входе через Google или Apple. Работы бесплатного плана публичные."),
        ("Haiper · видео", "https://haiper.ai/", "Пробная генерация видео с ограниченной бесплатной квотой. Условия и доступность проверяйте на сайте."),
    ]

    private let petImage = NSImageView()
    private let noAvatar = makeFlowLabel("Добавьте изображение или видео, чтобы создать свой аватар.",
                                         font: Theme.text(12), color: Theme.textMuted)
    private let petName = makeLabel("", font: Theme.rounded(24, .semibold), align: .center)
    private let petMood = makeLabel("", font: Theme.text(12), color: Theme.textMuted, align: .center)
    private let affectionBar = BarView(height: 6)
    private var outfitTiles: [String: NSButton] = [:]
    private let petColorControls = NSStackView.horizontal(spacing: 8)
    private let petColorWell = NSColorWell()
    private var petColorReset: NSButton?
    private var colorOutfitKey = ""
    private var editButton: NSButton?
    private let outfitGrid = NSStackView.vertical(spacing: 6, alignment: .leading)
    private var outfitSignature = ""
    private var shownOutfitKey = ""
    private var removeButton: NSButton?
    private var petSwitch: NSSwitch?
    private let petDisplayPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private var petDisplayAppsButton: NSButton?

    private let modules = NSStackView.vertical(spacing: 10, alignment: .leading)
    private let headerCount = makeLabel("", font: Instrument.digits(16, .medium), color: Theme.accent)
    private let headerNote = makeLabel("", font: Theme.text(12.5, .medium), color: Theme.textDim)
    private let readField = NSTextField()
    private var signature = ""

    private let avatarOnly: Bool
    private let showsAvatar: Bool

    convenience init() { self.init(avatarOnly: false) }

    init(avatarOnly: Bool) {
        self.avatarOnly = avatarOnly
        showsAvatar = avatarOnly || InterfaceLayout.active == .classic
        super.init(title: avatarOnly ? "Аватар" : "Расширения",
                   subtitle: avatarOnly ? "Образы и поведение Норы"
                       : (showsAvatar ? "Аватар и возможности Норы" : "Управление модулями Норы"),
                   symbol: avatarOnly ? "person.crop.circle" : "puzzlepiece.extension")
        useInstrumentHeader()
        if showsAvatar { addColumns(left: buildPortrait(), leftWidth: 260, right: buildSide()) }
        if !avatarOnly {
            let catalog = buildMain()
            catalog.heightAnchor.constraint(equalToConstant: 680).isActive = true
            addRow(catalog)
        }
        refresh(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildPortrait() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 12, alignment: .centerX)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 22, left: 20, bottom: 22, right: 20))
        column.addArrangedSubview(Instrument.capsLabel("Ваш компаньон", color: Theme.accent))
        petImage.translatesAutoresizingMaskIntoConstraints = false
        petImage.imageScaling = .scaleProportionallyUpOrDown
        petImage.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        column.addArrangedSubview(petImage)
        NSLayoutConstraint.activate([
            petImage.widthAnchor.constraint(equalTo: column.widthAnchor),
            petImage.heightAnchor.constraint(equalToConstant: 210),
        ])
        column.addArrangedSubview(noAvatar)
        noAvatar.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.addArrangedSubview(petName)
        buildPetColorControls()
        column.addArrangedSubview(petColorControls)
        let sizeControl = PetSizeControl(compact: true)
        column.addArrangedSubview(sizeControl)
        sizeControl.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        petName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        petName.lineBreakMode = .byTruncatingTail
        petName.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        affectionBar.tint = Theme.accent
        column.addArrangedSubview(affectionBar)
        affectionBar.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        petMood.maximumNumberOfLines = 2
        petMood.lineBreakMode = .byWordWrapping
        column.addArrangedSubview(petMood)
        petMood.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        column.addArrangedSubview(spacer)
        return panel
    }

    private func buildSide() -> NSView {
        let panel = Instrument.plateView()
        let column = NSStackView.vertical(spacing: 14, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24))

        let head = NSStackView.horizontal(spacing: 8)
        head.alignment = .centerY
        head.addArrangedSubview(makeLabel("Образ и поведение", font: Theme.rounded(21, .semibold)))
        head.addArrangedSubview(NSView())
        let toggle = NSSwitch()
        toggle.state = Monitor.shared.petEnabled ? .on : .off
        toggle.target = self
        toggle.action = #selector(petToggled(_:))
        toggle.toolTip = "Показывать аватара"
        toggle.translatesAutoresizingMaskIntoConstraints = false
        petSwitch = toggle
        head.addArrangedSubview(toggle)
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        column.addArrangedSubview(makeLabel("Где показывать аватара", font: Theme.text(13, .semibold)))
        petDisplayPicker.addItems(withTitles: PetDisplayMode.allCases.map(\.title))
        petDisplayPicker.selectItem(at: PetDisplayMode.current.rawValue)
        petDisplayPicker.target = self
        petDisplayPicker.action = #selector(petDisplayChanged)
        petDisplayPicker.setAccessibilityLabel("Где показывать аватара")
        sizeWorkspaceControl(petDisplayPicker)
        column.addArrangedSubview(petDisplayPicker)
        petDisplayPicker.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let apps = makePillButton("Выбрать приложения…", symbol: "macwindow", height: 28,
                                  target: self, action: #selector(showPetDisplayApps(_:)))
        petDisplayAppsButton = apps
        apps.isHidden = PetDisplayMode.current != .selectedApps
        column.addArrangedSubview(apps)

        column.addArrangedSubview(Instrument.capsLabel("Коллекция образов"))
        outfitGrid.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(outfitGrid)
        outfitGrid.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        renderOutfits()

        let imports = NSStackView.horizontal(spacing: 8)
        let photo = makePillButton("Добавить фото…", symbol: "photo", height: 34,
                                   target: self, action: #selector(addOutfit))
        let video = makePillButton("Добавить видео…", symbol: "film", height: 34,
                                   target: self, action: #selector(outfitFromVideo))
        imports.addArrangedSubview(photo)
        imports.addArrangedSubview(video)
        imports.distribution = .fillEqually
        column.addArrangedSubview(imports)
        imports.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let actions = NSStackView.horizontal(spacing: 8)
        actions.distribution = .fillEqually
        // Поглаживание доступно удержанием на питомце или из его меню.
        let talk = makePillButton("Поговорить", symbol: "bubble.left.fill", style: .accent, height: 30,
                                  target: self, action: #selector(talkToPet))
        talk.toolTip = "Нора скажет что-нибудь прямо сейчас"
        let call = makePillButton("Позвать", symbol: "location.fill", height: 30, target: self, action: #selector(callPet))
        call.toolTip = "Нора подойдёт к курсору"
        actions.addArrangedSubview(talk)
        actions.addArrangedSubview(call)
        column.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let rename = makeCircleButton("pencil", diameter: 30, title: "Переименовать питомца",
                                      tint: Theme.text, style: .plain, target: self, action: #selector(renamePet))
        removeButton = makeCircleButton("trash", diameter: 30, title: "Удалить образ", tint: Theme.bad,
                                        style: .plain, target: self, action: #selector(removeOutfit(_:)))
        let lower = NSStackView.horizontal(spacing: 8)
        lower.addArrangedSubview(rename)
        let phrases = makeCircleButton("text.bubble", diameter: 26, title: "Фразы Норы",
                                       tint: Theme.text, style: .plain, target: self, action: #selector(openPhrases))
        phrases.toolTip = "База фраз Норы: что она говорит сама и что придумывает"
        lower.addArrangedSubview(phrases)
        let edit = makePillButton("Изменить…", symbol: "crop", height: 30,
                                  target: self, action: #selector(editOutfit(_:)))
        edit.toolTip = "Обрезать или переименовать выбранный образ"
        editButton = edit
        lower.addArrangedSubview(edit)
        if let removeButton { lower.addArrangedSubview(removeButton) }
        column.addArrangedSubview(lower)

        let tools = makePillButton("Инструменты образа", symbol: "ellipsis.circle", height: 30,
                                   target: self, action: #selector(showAvatarTools(_:)))
        column.addArrangedSubview(tools)

        let flex = NSView()
        flex.translatesAutoresizingMaskIntoConstraints = false
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        column.addArrangedSubview(flex)
        return panel
    }

    private func buildMain() -> NSView {
        let panel = makePanel()
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let (scroll, document) = makePanelScroll(content, insets: NSEdgeInsets(top: 24, left: 28, bottom: 26, right: 28),
                                                 backdrop: true)
        document.backdropHeight = 220
        document.backdropColor = Theme.accent
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        let header = NSStackView.horizontal(spacing: 12)
        header.alignment = .firstBaseline
        header.addArrangedSubview(makeLabel("Модули", font: Theme.text(27, .semibold)))
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(headerCount)
        content.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(8, after: header)
        content.addArrangedSubview(headerNote)
        content.setCustomSpacing(26, after: headerNote)

        content.addArrangedSubview(modules)
        modules.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(28, after: modules)

        // Голос: озвучка уведомлений и «прочитать вслух».
        content.addArrangedSubview(makeLabel("Голос", font: Theme.text(20, .semibold)))
        content.setCustomSpacing(10, after: content.arrangedSubviews.last!)
        let notify = ToggleRow(title: "Озвучивать уведомления", subtitle: "Нора проговаривает входящие вслух",
                               symbol: "bell.badge", isOn: Monitor.shared.speakNotifications) { on in
            Monitor.shared.speakNotifications = on
            Monitor.shared.toast(on ? "Озвучка включена" : "Озвучка выключена")
        }
        content.addArrangedSubview(notify)
        notify.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(12, after: notify)
        let autoStop = ToggleRow(title: "Стоп после паузы", subtitle: "Если вы замолчали на полторы секунды, Нора отвечает сама",
                                 symbol: "pause.circle", isOn: Monitor.shared.voiceAutoStop) { on in
            Monitor.shared.voiceAutoStop = on
        }
        content.addArrangedSubview(autoStop)
        autoStop.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(12, after: autoStop)

        let reader = NSStackView.horizontal(spacing: 10)
        reader.alignment = .centerY
        reader.wantsLayer = true
        reader.layer?.cornerRadius = 12
        reader.layer?.backgroundColor = Theme.veil(0.05).cgColor
        reader.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 8)
        readField.translatesAutoresizingMaskIntoConstraints = false
        readField.placeholderString = "Текст, который Нора прочитает вслух"
        readField.font = Theme.text(13.5)
        readField.isBordered = false
        readField.drawsBackground = false
        readField.focusRingType = .none
        readField.target = self
        readField.action = #selector(readAloud)
        readField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        reader.addArrangedSubview(makeSymbol("text.bubble.fill", size: 15, color: Theme.accent))
        reader.addArrangedSubview(readField)
        reader.addArrangedSubview(makePillButton("Прочитать", symbol: "play.fill", style: .accent, height: 28,
                                                 target: self, action: #selector(readAloud)))
        reader.addArrangedSubview(makePillButton("Голос…", symbol: "waveform", height: 28,
                                                 target: self, action: #selector(chooseVoice)))
        content.addArrangedSubview(reader)
        reader.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if showsAvatar { refreshAvatar(monitor) }

        guard !avatarOnly else { return }
        let store = ExtensionStore.shared
        let fresh = store.catalog.map { "\($0.id)\(store.isInstalled($0.id))" }.joined()
        if fresh != signature { renderModules() }
    }

    private func refreshAvatar(_ monitor: Monitor) {
        let options = PetAccessory.shared.options
        let selected = PetAccessory.shared.selectedKey
        let option = options.first { $0.key == selected }
        let modified = option.flatMap {
            (try? URL(fileURLWithPath: $0.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        let portraitKey = "\(selected)|\(option?.path ?? "")|\(modified?.timeIntervalSince1970 ?? 0)"
        if portraitKey != shownOutfitKey {
            shownOutfitKey = portraitKey
            petImage.image = option?.thumbnail
        }
        petName.stringValue = monitor.petName
        affectionBar.ratio = Double(monitor.petAffection) / 100
        petMood.stringValue = "Ласка \(monitor.petAffection) из 100 · "
            + (monitor.petAffection >= 80 ? "настроение отличное"
               : (monitor.petAffection >= 40 ? "настроение обычное" : "скучает без внимания"))
        let hasAvatar = option != nil
        noAvatar.isHidden = hasAvatar
        petImage.isHidden = !hasAvatar
        petSwitch?.isEnabled = hasAvatar
        petSwitch?.state = monitor.petEnabled && hasAvatar ? .on : .off
        if signature(for: options) != outfitSignature { renderOutfits(options) }
        let editable = CustomOutfit.find(selected) != nil
        removeButton?.isHidden = !editable
        editButton?.isHidden = !editable
        refreshPetColor(for: selected)
        for (key, button) in outfitTiles {
            let active = key == selected
            button.state = active ? .on : .off
            button.layer?.backgroundColor = (active ? Theme.selectionTint(0.30) : Theme.veil(0.06)).cgColor
        }
    }

    private func buildPetColorControls() {
        let label = makeLabel("Цвет корпуса", font: Theme.text(12, .medium), color: Theme.textDim)
        petColorControls.alignment = .centerY
        petColorControls.addArrangedSubview(label)
        petColorWell.translatesAutoresizingMaskIntoConstraints = false
        petColorWell.setAccessibilityLabel("Цвет корпуса")
        petColorWell.toolTip = "Выбрать цвет корпуса питомца"
        if #available(macOS 13.0, *) { petColorWell.colorWellStyle = .minimal }
        if #available(macOS 14.0, *) { petColorWell.supportsAlpha = false }
        petColorWell.isContinuous = true
        petColorWell.target = self
        petColorWell.action = #selector(changePetColor(_:))
        petColorControls.addArrangedSubview(petColorWell)
        NSLayoutConstraint.activate([
            petColorWell.widthAnchor.constraint(equalToConstant: 42),
            petColorWell.heightAnchor.constraint(equalToConstant: 30),
        ])
        let reset = makeCircleButton("arrow.counterclockwise", diameter: 30, title: "Вернуть исходный цвет",
                                     style: .plain, target: self, action: #selector(resetPetColor))
        petColorReset = reset
        petColorControls.addArrangedSubview(reset)
    }

    private func refreshPetColor(for key: String) {
        if colorOutfitKey != key {
            petColorWell.deactivate()
            colorOutfitKey = key
        }
        petColorControls.isHidden = !Pet3D.is3D(key)
        let current = PetBodyColor.color(for: key)
        if !petColorWell.isActive { petColorWell.color = current ?? .white }
        petColorReset?.isEnabled = current != nil
    }

    @objc private func changePetColor(_ sender: NSColorWell) {
        PetBodyColor.set(sender.color, for: colorOutfitKey)
        petColorReset?.isEnabled = PetBodyColor.hex(for: colorOutfitKey) != nil
    }

    @objc private func resetPetColor() {
        petColorWell.deactivate()
        PetBodyColor.set(nil, for: colorOutfitKey)
        refreshPetColor(for: colorOutfitKey)
    }

    private func renderModules() {
        let store = ExtensionStore.shared
        signature = store.catalog.map { "\($0.id)\(store.isInstalled($0.id))" }.joined()
        headerCount.stringValue = "\(store.installed.count) из \(store.catalog.count)"
        let size = store.installedSizeBytes > 0 ? "данные занимают \(store.installedSizeText)" : "данных пока нет"
        headerNote.stringValue = "Установленные модули видны в меню слева · \(size)"
        modules.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var gridRow: NSStackView?
        for (index, ext) in store.catalog.enumerated() {
            let installed = store.isInstalled(ext.id)
            let row = Instrument.plateView(fill: Instrument.well)
            let title = makeLabel(ext.title, font: Theme.text(14, .semibold),
                                  color: installed ? Theme.text : Theme.textDim)
            let note = makeLabel(ext.note + (installed && !ext.keys.isEmpty ? " · " + store.sizeText(ext) : ""),
                                 font: Theme.text(12), color: Theme.textMuted)
            for label in [title, note] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
            let text = NSStackView.vertical(spacing: 2, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(note)
            note.maximumNumberOfLines = 3
            note.lineBreakMode = .byWordWrapping
            note.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            // Обычный переключатель, как в настройках системы: включён — модуль стоит.
            let button = NSSwitch()
            button.state = installed ? .on : .off
            button.target = self
            button.action = #selector(toggleModule(_:))
            button.tag = index
            button.setAccessibilityLabel(ext.title)
            let line = NSStackView.horizontal(spacing: 12)
            line.alignment = .centerY
            line.addArrangedSubview(makeRoundIcon(ext.symbol, tint: installed ? Theme.accent : Theme.textMuted, size: 34))
            line.addArrangedSubview(text)
            line.addArrangedSubview(NSView())
            line.addArrangedSubview(button)
            row.addSubview(line)
            line.pin(to: row, insets: NSEdgeInsets(top: 18, left: 16, bottom: 18, right: 16))
            if index.isMultiple(of: 2) {
                let pair = NSStackView.horizontal(spacing: 10)
                pair.distribution = .fillEqually
                modules.addArrangedSubview(pair)
                pair.widthAnchor.constraint(equalTo: modules.widthAnchor).isActive = true
                gridRow = pair
            }
            gridRow?.addArrangedSubview(row)
            if index == store.catalog.count - 1 && index.isMultiple(of: 2) {
                gridRow?.addArrangedSubview(NSView())
            }
        }
    }

    // MARK: Действия

    @objc private func toggleModule(_ sender: NSControl) {
        let store = ExtensionStore.shared
        guard store.catalog.indices.contains(sender.tag) else { return }
        let ext = store.catalog[sender.tag]
        if store.isInstalled(ext.id) {
            // Удаление стирает данные модуля — спрашиваем, как в системе.
            let alert = NSAlert()
            alert.messageText = "Удалить «\(ext.title)»?"
            alert.informativeText = "Раздел пропадёт из меню, а его данные (\(store.sizeText(ext))) будут стёрты."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Удалить")
            alert.addButton(withTitle: "Отмена")
            // Данных нет — спрашивать нечего, раздел просто убирается из меню.
            guard ext.keys.isEmpty || alert.runModal() == .alertFirstButtonReturn else {
                renderModules()
                return
            }
            Monitor.shared.toast(store.uninstall(ext.id))
        } else {
            Monitor.shared.toast(store.install(ext.id))
        }
        renderModules()
    }

    @objc private func createStarterAvatar() {
        let defaults = UserDefaults.standard
        let setting = "nora_starter_avatar_key"
        if let key = defaults.string(forKey: setting), let outfit = CustomOutfit.find(key),
           FileManager.default.fileExists(atPath: outfit.url.path) {
            PetAccessory.select(key)
        } else {
            do {
                let scene = try AvatarCode.parse(AvatarCode.starter)
                guard let image = AvatarCode.render(scene),
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw AvatarCode.Failure.invalid("Не удалось нарисовать Искру.")
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
                defer { try? FileManager.default.removeItem(at: url) }
                try png.write(to: url, options: .atomic)
                guard var outfit = CustomOutfit.add(from: url) else {
                    throw AvatarCode.Failure.invalid("Не удалось сохранить Искру.")
                }
                outfit.title = scene.name
                outfit.faceChecked = true
                outfit.cutout = outfit.file
                outfit.leftEye = CGPoint(x: 47.0 / 128, y: 51.5 / 160)
                outfit.rightEye = CGPoint(x: 81.0 / 128, y: 51.5 / 160)
                outfit.eyeSize = CGSize(width: 12.0 / 128, height: 15.0 / 160)
                outfit.mouth = CGPoint(x: 0.5, y: 78.5 / 160)
                outfit.mouthSize = 20.0 / 128
                CustomOutfit.update(outfit)
                defaults.set(outfit.key, forKey: setting)
                PetAccessory.select(outfit.key)
            } catch {
                Monitor.shared.toast(error.localizedDescription)
                return
            }
        }
        PetWindowController.reloadOutfit()
        refresh(Monitor.shared)
        Monitor.shared.toast("Искра выбрана")
    }

    @objc private func petToggled(_ sender: NSSwitch) {
        PetWindowController.setEnabled(sender.state == .on)
        refresh(Monitor.shared)
    }

    @objc private func petDisplayChanged() {
        PetDisplayMode.current = PetDisplayMode(rawValue: petDisplayPicker.indexOfSelectedItem) ?? .desktopAndNora
        petDisplayAppsButton?.isHidden = PetDisplayMode.current != .selectedApps
        PetWindowController.live?.updateDisplayVisibility()
    }

    @objc private func showPetDisplayApps(_ sender: NSButton) {
        let menu = NSMenu()
        var apps = PetDisplayMode.applications
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, let title = app.localizedName, id != Bundle.main.bundleIdentifier else { continue }
            apps[id] = title
        }
        for (id, name) in apps.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            let item = NSMenuItem(title: name, action: #selector(togglePetDisplayApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [id, name]
            item.state = PetDisplayMode.applications[id] == nil ? .off : .on
            menu.addItem(item)
        }
        if !apps.isEmpty { menu.addItem(.separator()) }
        let browse = NSMenuItem(title: "Добавить из папки «Программы»…", action: #selector(browsePetDisplayApps), keyEquivalent: "")
        browse.target = self
        menu.addItem(browse)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func togglePetDisplayApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? [String], app.count == 2 else { return }
        var saved = PetDisplayMode.applications
        saved[app[0]] = saved[app[0]] == nil ? app[1] : nil
        PetDisplayMode.applications = saved
        PetWindowController.live?.updateDisplayVisibility()
    }

    @objc private func browsePetDisplayApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            var saved = PetDisplayMode.applications
            for url in panel.urls {
                guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
                saved[id] = url.deletingPathExtension().lastPathComponent
            }
            PetDisplayMode.applications = saved
            PetWindowController.live?.updateDisplayVisibility()
        }
    }

    @objc private func talkToPet() {
        guard !PetAccessory.shared.selectedKey.isEmpty, let pet = PetWindowController.live else {
            Monitor.shared.toast(PetAccessory.shared.selectedKey.isEmpty
                                 ? "Сначала добавьте свой аватар" : "Включите аватар переключателем выше")
            return
        }
        pet.talkNow()
    }

    @objc private func callPet() {
        guard !PetAccessory.shared.selectedKey.isEmpty, let pet = PetWindowController.live else {
            Monitor.shared.toast(PetAccessory.shared.selectedKey.isEmpty
                                 ? "Сначала добавьте свой аватар" : "Включите аватар переключателем выше")
            return
        }
        pet.summon()
    }

    private func signature(for options: [PetAccessory.Option]) -> String {
        options.map { "\($0.key)|\($0.title)|\($0.path)" }.joined(separator: "\n")
    }

    private func renderOutfits(_ options: [PetAccessory.Option] = PetAccessory.shared.options) {
        outfitSignature = signature(for: options)
        outfitGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        outfitTiles.removeAll()
        let custom = CustomOutfit.all
        let videoKeys = Set(custom.filter(\.isVideo).map(\.key))
        let groups = [
            ("3D-питомцы", "cube", options.filter { Pet3D.is3D($0.key) }),
            ("Фото", "photo", options.filter { !Pet3D.is3D($0.key) && !videoKeys.contains($0.key) }),
            ("Видео", "film", options.filter { videoKeys.contains($0.key) }),
        ]
        for (name, symbol, choices) in groups where !choices.isEmpty {
            outfitGrid.addArrangedSubview(makeLabel(name, font: Theme.text(12, .medium), color: Theme.textDim))
            for start in stride(from: 0, to: choices.count, by: 3) {
                let row = NSStackView.horizontal(spacing: 6)
                row.distribution = .fillEqually
                for option in choices[start..<min(start + 3, choices.count)] {
                    row.addArrangedSubview(outfitTile(option, kind: name, symbol: symbol))
                }
                for _ in row.arrangedSubviews.count..<3 { row.addArrangedSubview(NSView()) }
                outfitGrid.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: outfitGrid.widthAnchor).isActive = true
            }
        }
    }

    private func outfitTile(_ option: PetAccessory.Option, kind: String, symbol: String) -> NSButton {
        let image = option.thumbnail ?? NSImage(compatSymbol: symbol, accessibilityDescription: nil) ?? NSImage()
        let tile = NSButton(image: image, target: self, action: #selector(pickOutfit(_:)))
        tile.setButtonType(.pushOnPushOff)
        tile.isBordered = false
        tile.title = option.title
        tile.imagePosition = .imageAbove
        tile.imageScaling = .scaleProportionallyDown
        tile.font = Theme.text(11, .medium)
        tile.lineBreakMode = .byTruncatingTail
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tile.heightAnchor.constraint(equalToConstant: 78).isActive = true
        tile.identifier = NSUserInterfaceItemIdentifier(option.key)
        tile.setAccessibilityLabel("\(option.title), \(kind)")
        tile.toolTip = option.title
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tile.layer?.cornerCurve = .continuous
        let active = option.key == PetAccessory.shared.selectedKey
        tile.state = active ? .on : .off
        tile.layer?.backgroundColor = (active ? Theme.selectionTint(0.30) : Theme.veil(0.06)).cgColor
        if !Pet3D.is3D(option.key) {
            let menu = NSMenu()
            for (name, action) in [("Редактировать…", #selector(editOutfit(_:))), ("Удалить…", #selector(removeOutfit(_:)))] {
                let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = option.key
                menu.addItem(item)
            }
            tile.menu = menu
        }
        outfitTiles[option.key] = tile
        return tile
    }

    @objc private func editOutfit(_ sender: Any) {
        let key = (sender as? NSMenuItem)?.representedObject as? String ?? PetAccessory.shared.selectedKey
        guard let outfit = CustomOutfit.find(key) else { return }
        AvatarEditorWindow.show(outfit) { [weak self] in
            self?.renderOutfits()
            self?.refresh(Monitor.shared)
        }
    }

    /// Удалить свой образ (фото, видео или «Живой человек»).
    @objc private func removeOutfit(_ sender: Any) {
        let key = (sender as? NSMenuItem)?.representedObject as? String
            ?? ((sender as? NSButton) != nil ? PetAccessory.shared.selectedKey : nil)
        guard let key, let outfit = CustomOutfit.find(key) else { return }
        let alert = NSAlert()
        alert.messageText = "Удалить образ «\(outfit.title)»?"
        alert.informativeText = key == PersonProfile.outfitKey
            ? "Кадры и голос «Живого человека» удалятся. Видео в папке «Нора — видео» останутся и заново обрабатываться не будут."
            : "Картинка или кадры образа удалятся с этого Mac."
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        CustomOutfit.remove(key)
        PetWindowController.reloadOutfit()
        Monitor.shared.toast("Образ «\(outfit.title)» удалён")
        renderOutfits()
        refresh(Monitor.shared)
    }

    @objc private func pickOutfit(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue,
              let option = PetAccessory.shared.options.first(where: { $0.key == key }) else { return }
        if key != PetAccessory.shared.selectedKey {
            PetAccessory.select(key)
            Monitor.shared.logCommand("Образ аватара: " + option.title)
            PetWindowController.reloadOutfit()
            Monitor.shared.toast("Образ: " + option.title)
        }
        refresh(Monitor.shared)
    }

    @objc private func renamePet() {
        let alert = NSAlert()
        alert.messageText = "Имя аватара"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = Monitor.shared.petName
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let clean = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Monitor.shared.petName = clean
        Monitor.shared.toast("Теперь зовут «\(clean)»")
        refresh(Monitor.shared)
    }

    @objc private func personFolder() { PersonFolderWatcher.reveal() }

    @objc private func openPhrases() { PhrasesWindow.show() }

    @objc private func showAvatarTools(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, action) in [
            ("Создать Искру", #selector(createStarterAvatar)),
            ("Живой портрет из видео…", #selector(outfitFromPortraitVideo)),
            ("Улучшить аватар через ИИ…", #selector(enhanceOutfitVideo)),
            ("Аватар из кода…", #selector(openAvatarCode)),
            ("Сайт Google внутри Норы…", #selector(openStudio)),
            ("Папка «Нора — видео»…", #selector(personFolder)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let generators = NSMenu(title: "Генераторы на сайтах")
        for (index, service) in Self.creativeServices.enumerated() {
            let item = NSMenuItem(title: service.title, action: #selector(openCreativeWebsite(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.toolTip = service.note
            generators.addItem(item)
        }
        let websites = NSMenuItem(title: generators.title, action: nil, keyEquivalent: "")
        websites.submenu = generators
        menu.addItem(websites)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func outfitFromVideo() { VideoAvatarProgress.start(mode: .loop) }

    @objc private func outfitFromPortraitVideo() { VideoAvatarProgress.start() }

    @objc private func openAvatarCode() { AvatarCodeWindow.show() }

    @objc private func openCreativeWebsite(_ sender: NSMenuItem) {
        guard Self.creativeServices.indices.contains(sender.tag),
              let url = URL(string: Self.creativeServices[sender.tag].url) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openStudio() { NoraStudioWindow.show() }

    @objc private func enhanceOutfitVideo() { GeminiAvatarVideo.start() }

    @objc private func addOutfit() {
        AvatarPicker.show(title: "Добавить фото аватара", done: "Фото добавлено") { [weak self] url in
            guard let outfit = CustomOutfit.add(from: url) else { return false }
            PetAccessory.select(outfit.key)
            PetWindowController.reloadOutfit()
            self?.refresh(Monitor.shared)
            return true
        }
    }

    @objc private func chooseVoice() {
        VoicePickerWindow.show()
    }

    @objc private func readAloud() {
        let text = readField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Monitor.shared.speak(text)
        Monitor.shared.toast("Читаю вслух")
    }
}
