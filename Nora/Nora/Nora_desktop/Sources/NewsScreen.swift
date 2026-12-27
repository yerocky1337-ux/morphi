import AppKit
import SwiftUI

// MARK: - Новости

/// «Новости» в раскладке читалки: слева издания, добавленные по ссылке,
/// справа заголовки выбранного издания за день (или «Главное» — все вместе).
/// Нажатие на заголовок раскрывает полную статью прямо здесь.
final class NewsScreen: ScreenView {

    private static let selectionKey = "nora_news_selected_outlet"
    private var selection = "all"
    private var query = ""
    private var signature = ""
    private var requested = false
    /// Открытая статья. nil — список заголовков.
    private var reading: Monitor.NewsItem?
    private var feedOrigin = NSPoint.zero
    private var feedAnchor: (link: String, offset: CGFloat)?
    private var imageCache: [String: NSImage] = [:]

    private let sources = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
    private let addField = NSTextField()

    private var mainScroll: NSScrollView?
    private var document: PanelDocumentView?
    private let headerTitle = makeFlowLabel("", font: DesignSystem.Text.title.font, lines: 2)
    private let headerNote = makeFlowLabel("", font: DesignSystem.Text.body.font, color: Theme.textDim, lines: 2)
    private let search = CenteredSearchField()
    private let body = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)

    init() {
        super.init(title: "Новости", subtitle: "Лента ваших изданий",
                   symbol: "newspaper", useScaffold: true)
        configureScaffoldAction(title: "Добавить источник", symbol: "plus") { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.addField)
        }
        let split = NSStackView.horizontal(spacing: NoraUI.Space.control)
        split.alignment = .top
        let side = buildSide()
        let main = buildMain()
        split.addArrangedSubview(side)
        split.addArrangedSubview(main)
        main.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: Theme.sideColumnWidth),
            side.heightAnchor.constraint(equalTo: split.heightAnchor),
            main.heightAnchor.constraint(equalTo: split.heightAnchor),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        fillsWindowHeight = true
        addRow(split)
        // Служебно: NORA_NEWS_SELECT=<id> и NORA_NEWS_READ=<номер> — для снимков экрана.
        let env = ProcessInfo.processInfo.environment
        if Monitor.isDemo {
            selection = env["NORA_NEWS_SELECT"] ?? "all"
        } else {
            selection = UserDefaults.standard.string(forKey: Self.selectionKey) ?? "all"
        }
        if let raw = env["NORA_NEWS_READ"], let index = Int(raw) {
            let items = currentItems(Monitor.shared)
            if items.indices.contains(index) { openArticle(items[index]) }
        }
        render(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    // MARK: Сборка

    private func buildSide() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.card)
        let column = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: NoraUI.Space.medium, left: NoraUI.Space.medium,
                                                  bottom: NoraUI.Space.medium, right: NoraUI.Space.medium))

        let head = NSStackView.horizontal(spacing: NoraUI.Space.small)
        head.alignment = .centerY
        head.addArrangedSubview(makeLabel("Издания", font: DesignSystem.Text.heading.font))
        head.addArrangedSubview(NSView())
        head.addArrangedSubview(makeCircleButton("arrow.clockwise", diameter: NoraUI.controlHeight, title: "Обновить все издания",
                                                 tint: Theme.textDim, style: .ghost,
                                                 target: self, action: #selector(reload)))
        column.addArrangedSubview(head)
        head.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let (scroll, _) = makePanelScroll(sources)
        column.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        scroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)

        configureFormInput(addField, name: "Ссылка на издание", placeholder: "Например, lenta.ru")
        sizeWorkspaceControl(addField)
        addField.target = self
        addField.action = #selector(addSource)
        let add = makeCircleButton("plus", diameter: NoraUI.controlHeight, title: "Добавить издание",
                                   style: .accent, target: self, action: #selector(addSource))
        let composer = NSStackView.horizontal(spacing: NoraUI.Space.small)
        composer.alignment = .centerY
        composer.addArrangedSubview(addField)
        composer.addArrangedSubview(add)
        column.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    private func buildMain() -> NSView {
        let panel = makePanel(radius: NoraUI.Radius.card)
        let content = NSStackView.vertical(spacing: 0, alignment: .leading)
        let inset = NoraUI.Space.control
        let (scroll, document) = makePanelScroll(content, insets: NSEdgeInsets(top: inset, left: inset,
                                                                              bottom: inset, right: inset),
                                                 backdrop: true)
        document.backdropHeight = 200
        self.document = document
        mainScroll = scroll
        panel.addSubview(scroll)
        scroll.pin(to: panel)

        configurePanelSearch(search, placeholder: "Поиск по заголовкам", target: self, action: #selector(searchChanged))
        let preferredSearchHeight = search.heightAnchor.constraint(greaterThanOrEqualToConstant: NoraUI.controlHeight)
        preferredSearchHeight.isActive = true
        search.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        let titles = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
        titles.addArrangedSubview(headerTitle)
        titles.addArrangedSubview(headerNote)
        headerTitle.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        headerNote.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        content.addArrangedSubview(titles)
        titles.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(NoraUI.Space.medium, after: titles)
        content.addArrangedSubview(search)
        search.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.setCustomSpacing(NoraUI.Space.control, after: search)

        content.addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return panel
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        if !requested && monitor.news.isEmpty && !monitor.newsLoading {
            requested = true
            monitor.refreshNews()
        }
        // Только что добавленное издание открываем сразу.
        if let added = monitor.lastAddedOutlet {
            monitor.lastAddedOutlet = nil
            chooseSource(added)
            clearSearch()
            scrollToTop()
        }
        if makeSignature(monitor) != signature { render(monitor) }
    }

    private func makeSignature(_ monitor: Monitor) -> String {
        var parts = [selection, query, "\(monitor.newsLoading)", "\(monitor.newsUpdated?.timeIntervalSince1970 ?? 0)"]
        parts += monitor.news.map { $0.title }
        for outlet in monitor.newsOutlets {
            parts.append("\(outlet.id)\(outlet.name)\(outlet.pinned)\(monitor.outletLoading.contains(outlet.id))"
                + "\(monitor.outletHeadlines[outlet.id]?.count ?? -1)\(monitor.outletErrors[outlet.id] ?? "")")
        }
        if let reading {
            parts.append(reading.link)
            parts.append(monitor.articles[reading.link] == nil ? "loading" : "ready")
        }
        return parts.joined(separator: "|")
    }

    private func render(_ monitor: Monitor) {
        if selection != "all", !monitor.newsOutlets.contains(where: { $0.id == selection }) {
            chooseSource("all")
        }
        signature = makeSignature(monitor)
        renderSources(monitor)
        if let reading {
            renderArticle(reading, monitor: monitor)
        } else {
            renderHeadlines(monitor)
        }
    }

    private func outletColor(_ name: String) -> NSColor {
        let palette = [Theme.accentAlt, Theme.warn, Theme.good, Theme.accent, Theme.bad,
                       NSColor(srgbRed: 0.20, green: 0.70, blue: 0.80, alpha: 1)]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    private func renderSources(_ monitor: Monitor) {
        let focusedID = (window?.firstResponder as? PanelActionRow)?.identifier
        sources.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let all = PanelActionRow(label: "Главное за сегодня", selected: selection == "all")
        all.identifier = NSUserInterfaceItemIdentifier("all")
        all.onTap = { [weak self] in self?.select("all") }
        let main = NSStackView.horizontal(spacing: NoraUI.Space.small)
        main.alignment = .centerY
        main.addArrangedSubview(makeRoundIcon("flame.fill", tint: Theme.accentAlt, size: 28))
        main.addArrangedSubview(makeLabel("Главное за сегодня", font: DesignSystem.Text.body.font))
        main.addArrangedSubview(NSView())
        if !monitor.news.isEmpty {
            let count = monitor.news.count
            main.addArrangedSubview(makeLabel("\(count)", font: Theme.digits(12, .semibold), color: Theme.textDim))
            all.setAccessibilityHelp(headlineCount(count))
        }
        all.addSubview(main)
        main.pin(to: all, insets: NSEdgeInsets(top: NoraUI.Space.half, left: NoraUI.Space.small,
                                              bottom: NoraUI.Space.half, right: NoraUI.Space.small))
        appendSource(all)

        addCaption("Мои издания")
        if monitor.newsOutlets.isEmpty {
            let note = makeLabel("Лента, Хабр и Google News", font: DesignSystem.Text.caption.font, color: Theme.textDim)
            let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
            holder.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)
            holder.addArrangedSubview(note)
            sources.addArrangedSubview(holder)
        }
        for outlet in monitor.newsOutlets {
            let row = PanelActionRow(label: outlet.name, selected: selection == outlet.id)
            row.identifier = NSUserInterfaceItemIdentifier(outlet.id)
            let avatar = GradientTile(radius: 14, colors: [outletColor(outlet.name).highlighted,
                                                           outletColor(outlet.name).shaded])
            let letter = makeLabel(String(outlet.name.prefix(1)).uppercased(), font: Theme.rounded(13, .bold),
                                   color: .white, align: .center)
            avatar.addSubview(letter)
            NSLayoutConstraint.activate([
                avatar.widthAnchor.constraint(equalToConstant: 28),
                avatar.heightAnchor.constraint(equalToConstant: 28),
                letter.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
                letter.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            ])
            let title = makeLabel(outlet.name, font: Theme.text(13, .semibold))
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let status = outletStatus(outlet, monitor)
            let sub = makeLabel(status, font: DesignSystem.Text.caption.font, color: Theme.textDim)
            row.setAccessibilityHelp(status)
            sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let text = NSStackView.vertical(spacing: 1, alignment: .leading)
            text.addArrangedSubview(title)
            text.addArrangedSubview(sub)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = makeCircleButton("xmark", diameter: 22, title: "Убрать издание",
                                          tint: Theme.textDim, style: .ghost,
                                          target: self, action: #selector(removeOutletButton(_:)))
            remove.identifier = NSUserInterfaceItemIdentifier(outlet.id)
            row.revealOnHover = [remove]
            let line = NSStackView.horizontal(spacing: NoraUI.Space.small)
            line.alignment = .centerY
            line.addArrangedSubview(avatar)
            line.addArrangedSubview(text)
            line.addArrangedSubview(NSView())
            if outlet.pinned { line.addArrangedSubview(makeSymbol("pin.fill", size: 9, color: Theme.accent)) }
            line.addArrangedSubview(remove)
            row.addSubview(line)
            line.pin(to: row, insets: NSEdgeInsets(top: NoraUI.Space.half, left: NoraUI.Space.small,
                                                   bottom: NoraUI.Space.half, right: NoraUI.Space.small))
            row.toolTip = outlet.feed.map { "\(outlet.site)\nЛента: \($0)" } ?? outlet.site
            let id = outlet.id
            row.onTap = { [weak self] in self?.select(id) }
            row.menuProvider = { [weak self] in self?.outletMenu(id) }
            appendSource(row)
        }
        if let focusedID, let row = sources.arrangedSubviews.first(where: { $0.identifier == focusedID }) {
            window?.makeFirstResponder(row)
        }
    }

    private func outletStatus(_ outlet: NewsOutlet, _ monitor: Monitor) -> String {
        if monitor.outletLoading.contains(outlet.id) {
            return monitor.outletHeadlines[outlet.id] == nil ? "Ищу заголовки…" : "Обновляю…"
        }
        if let error = monitor.outletErrors[outlet.id], monitor.outletHeadlines[outlet.id]?.isEmpty ?? true {
            return error
        }
        guard monitor.outletHeadlines[outlet.id] != nil else { return outlet.host }
        let today = monitor.todayHeadlines(outlet.id)
        return today.fresh ? headlineCount(today.items.count) + " за день" : "За сутки нового нет"
    }

    private func headlineCount(_ n: Int) -> String {
        let word = n % 10 == 1 && n % 100 != 11 ? "заголовок"
            : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? "заголовка" : "заголовков")
        return "\(n) \(word)"
    }

    private func appendSource(_ view: NSView) {
        sources.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: sources.widthAnchor).isActive = true
    }

    private func addCaption(_ text: String) {
        let holder = NSStackView.vertical(spacing: 0, alignment: .leading)
        holder.edgeInsets = NSEdgeInsets(top: 12, left: 10, bottom: 4, right: 10)
        holder.addArrangedSubview(makeLabel(text, font: DesignSystem.Text.caption.font, color: Theme.textDim))
        sources.addArrangedSubview(holder)
    }

    /// Заголовки, которые сейчас видны справа (без учёта поиска).
    private func currentItems(_ monitor: Monitor) -> [Monitor.NewsItem] {
        selection == "all" ? monitor.news : monitor.todayHeadlines(selection).items
    }

    /// Заголовки: первый крупно, остальные строками со временем и анонсом.
    private func renderHeadlines(_ monitor: Monitor) {
        let outlet = monitor.newsOutlets.first { $0.id == selection }
        let loading = outlet.map { monitor.outletLoading.contains($0.id) } ?? monitor.newsLoading
        let tint = outlet.map { outletColor($0.name) } ?? Theme.accentAlt
        document?.backdropColor = tint
        search.isHidden = false
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let all = currentItems(monitor)
        let fresh = outlet.map { monitor.todayHeadlines($0.id).fresh } ?? true
        headerTitle.stringValue = outlet?.name ?? "Все публикации"
        if loading {
            headerNote.stringValue = all.isEmpty ? "" : "Обновляем заголовки…"
        } else if all.isEmpty {
            headerNote.stringValue = ""
        } else if !fresh {
            headerNote.stringValue = "За сутки нового нет. Показаны последние заголовки."
        } else {
            var note = headlineCount(all.count) + " за день"
            let updated = outlet.flatMap { monitor.outletUpdated[$0.id] } ?? monitor.newsUpdated
            if let updated { note += " · обновлено " + friendlyDate(updated).lowercased() }
            headerNote.stringValue = note
        }
        headerNote.isHidden = headerNote.stringValue.isEmpty

        if let outlet {
            let actions = NSStackView.horizontal(spacing: NoraUI.Space.small)
            actions.addArrangedSubview(makePillButton("Обновить", symbol: "arrow.clockwise", height: NoraUI.controlHeight,
                                                      target: self, action: #selector(refreshSelected)))
            actions.addArrangedSubview(makePillButton("Открыть сайт", symbol: "safari", height: NoraUI.controlHeight,
                                                      target: self, action: #selector(openSelectedSite)))
            actions.addArrangedSubview(makePillButton(outlet.pinned ? "Открепить" : "Закрепить", symbol: "pin",
                                                      height: NoraUI.controlHeight, target: self, action: #selector(pinSelected)))
            body.addArrangedSubview(actions)
            body.setCustomSpacing(NoraUI.Space.small, after: actions)
            let kind = outlet.feed == nil ? "Заголовки со страницы сайта" : "Заголовки из RSS-ленты"
            body.addArrangedSubview(makeLabel(kind, font: DesignSystem.Text.caption.font, color: Theme.textDim))
        }

        let items = all.filter {
            query.isEmpty || [$0.title, $0.summary, $0.source].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        if items.isEmpty {
            if loading && all.isEmpty {
                addStatus(LoadingState(title: "Загружаем заголовки…"))
            } else if !all.isEmpty {
                addStatus(EmptyState(title: "Ничего не нашлось", message: "Попробуйте другой запрос.",
                                     symbol: "magnifyingglass", actionTitle: "Очистить поиск") { [weak self] in
                    self?.resetSearch()
                })
            } else if let outlet, let error = monitor.outletErrors[outlet.id] {
                addStatus(ErrorState(title: "Не удалось загрузить заголовки", message: error) { [weak self] in
                    self?.refreshSelected()
                })
            } else if outlet == nil, !monitor.newsOutlets.isEmpty,
                      monitor.newsOutlets.allSatisfy({ monitor.outletErrors[$0.id] != nil }) {
                addStatus(ErrorState(title: "Не удалось загрузить новости", message: "Проверьте подключение к интернету.") { [weak self] in
                    self?.reload()
                })
            } else {
                addStatus(EmptyState(title: "Заголовков пока нет", message: "Обновите ленту, чтобы проверить новые публикации.",
                                     symbol: "newspaper", actionTitle: "Обновить") { [weak self] in
                    guard let self else { return }
                    if self.selection == "all" { self.reload() } else { self.refreshSelected() }
                })
            }
            return
        }

        let calendar = Calendar.current
        var previousDay: Date?
        var needsDay = true
        for item in items {
            let day = item.date.map(calendar.startOfDay(for:))
            if needsDay || day != previousDay {
                let caption = makeLabel(feedDay(day), font: DesignSystem.Text.caption.font, color: Theme.textDim)
                let section = NSStackView.horizontal(spacing: NoraUI.Space.small)
                section.alignment = .centerY
                section.edgeInsets = NSEdgeInsets(top: 14, left: 3, bottom: 4, right: 3)
                let rule = makeDivider()
                rule.setContentHuggingPriority(.init(1), for: .horizontal)
                section.addArrangedSubview(caption)
                section.addArrangedSubview(rule)
                body.addArrangedSubview(section)
                section.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
                previousDay = day
                needsDay = false
            }
            let row = feedPost(item, outletName: outlet?.name)
            body.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            body.setCustomSpacing(NoraUI.Space.small, after: row)
        }
    }

    private func feedDay(_ date: Date?) -> String {
        guard let date else { return "Без даты" }
        if Calendar.current.isDateInToday(date) { return "Сегодня" }
        if Calendar.current.isDateInYesterday(date) { return "Вчера" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: date)
    }

    private func feedPost(_ item: Monitor.NewsItem, outletName: String?) -> NSView {
        let name = item.source.isEmpty ? (outletName ?? "Источник") : item.source
        let tint = outletColor(name)
        let row = PanelActionRow(label: item.title, fill: Theme.cardStrong)
        if !item.link.isEmpty { row.identifier = NSUserInterfaceItemIdentifier(item.link) }
        row.onTap = { [weak self] in self?.openArticle(item) }
        row.toolTip = "Открыть публикацию"
        if !item.link.isEmpty { row.menuProvider = { [weak self] in self?.articleMenu(item.link) } }
        let emblem = makeRoundIcon("newspaper", tint: tint, size: 26)
        emblem.setAccessibilityElement(false)
        let source = makeLabel(name, font: Theme.text(12, .semibold), color: tint)
        source.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = NSStackView.horizontal(spacing: NoraUI.Space.small)
        header.alignment = .centerY
        [emblem, source, NSView()].forEach(header.addArrangedSubview)
        if let date = item.date {
            header.addArrangedSubview(makeLabel(Self.clock.string(from: date), font: Theme.digits(11), color: Theme.textDim))
        }
        let column = NSStackView.vertical(spacing: NoraUI.Space.small, alignment: .leading)
        column.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let title = makeFlowLabel(item.title, font: Theme.text(15, .semibold), lines: 4)
        column.addArrangedSubview(title)
        title.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        if !item.summary.isEmpty {
            let summary = makeFlowLabel(item.summary, font: DesignSystem.Text.body.font, color: Theme.textDim, lines: 4)
            column.addArrangedSubview(summary)
            summary.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        row.setAccessibilityHelp(name + (item.date.map { " · " + clockText($0) } ?? ""))
        row.addSubview(column)
        column.pin(to: row, insets: NSEdgeInsets(top: 13, left: 14, bottom: 14, right: 14))
        return row
    }

    /// Статья целиком: назад, издание и время, заголовок, картинка и абзацы.
    private func renderArticle(_ item: Monitor.NewsItem, monitor: Monitor) {
        let article = monitor.articles[item.link]
        let tint = outletColor(item.source.isEmpty ? (article?.source ?? "") : item.source)
        document?.backdropColor = tint
        search.isHidden = true
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let source = item.source.isEmpty ? (article?.source ?? "") : item.source
        headerTitle.stringValue = source.isEmpty ? "Статья" : source
        headerNote.isHidden = true

        let actions = NSStackView.horizontal(spacing: NoraUI.Space.small)
        actions.addArrangedSubview(makePillButton("Назад", symbol: "chevron.left", height: NoraUI.controlHeight,
                                                  target: self, action: #selector(closeArticle)))
        actions.addArrangedSubview(NSView())
        actions.addArrangedSubview(makePillButton("Открыть на сайте", symbol: "safari", style: .accent, height: NoraUI.controlHeight,
                                                  target: self, action: #selector(openArticleSite)))
        body.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        body.setCustomSpacing(NoraUI.Space.control, after: actions)

        var meta: [String] = []
        if let date = article?.date ?? item.date { meta.append(friendlyDate(date)) }
        if let host = URL(string: item.link)?.host { meta.append(host.replacingOccurrences(of: "www.", with: "")) }
        if !meta.isEmpty {
            let chip = makeChip(meta.joined(separator: " · "), tint: tint, symbol: "clock")
            body.addArrangedSubview(chip)
            body.setCustomSpacing(NoraUI.Space.small, after: chip)
        }
        let title = makeFlowLabel(item.title, font: Theme.reading(27, .bold))
        title.isSelectable = true
        body.addArrangedSubview(title)
        title.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        body.setCustomSpacing(NoraUI.Space.control, after: title)

        guard let article else {
            addStatus(LoadingState(title: "Загружаем статью…"))
            return
        }

        if let image = article.image ?? item.image {
            let picture = ArticleImageView()
            body.addArrangedSubview(picture)
            picture.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            picture.heightAnchor.constraint(equalToConstant: 260).isActive = true
            body.setCustomSpacing(NoraUI.Space.control, after: picture)
            loadImage(image) { [weak picture] loaded in
                if let loaded { picture?.image = loaded } else { picture?.isHidden = true }
            }
        }

        if article.failed && !article.paragraphs.isEmpty {
            let note = makeFlowLabel("Полный текст недоступен. Ниже показан анонс из ленты.",
                                     font: DesignSystem.Text.body.font, color: Theme.textDim)
            body.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            body.setCustomSpacing(NoraUI.Space.medium, after: note)
        }

        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.lineBreakMode = .byWordWrapping
        for paragraph in article.paragraphs {
            let label = makeFlowLabel("", font: Theme.reading(15), color: Theme.text)
            label.isSelectable = true
            label.attributedStringValue = NSAttributedString(string: paragraph, attributes: [
                .font: Theme.reading(15), .foregroundColor: Theme.text, .paragraphStyle: style,
            ])
            body.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
            body.setCustomSpacing(NoraUI.Space.medium, after: label)
        }
        if article.paragraphs.isEmpty {
            addStatus(EmptyState(title: "Текст статьи недоступен", message: "Статья может быть доступна на сайте издания.",
                                 symbol: "doc.text"))
        }
    }

    private func addStatus<Content: View>(_ content: Content) {
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        body.addArrangedSubview(host)
        host.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    /// «14:05» за сегодня, иначе «вчера» или дата.
    private func clockText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? Self.clock.string(from: date)
            : (Calendar.current.isDateInYesterday(date) ? "вчера" : friendlyDate(date, withTime: false))
    }

    private func timeText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? Self.clock.string(from: date) : friendlyDate(date).lowercased()
    }

    private func loadImage(_ link: String, completion: @escaping (NSImage?) -> Void) {
        if let cached = imageCache[link] { completion(cached); return }
        guard let url = URL(string: link), !Monitor.isDemo else { completion(nil); return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap(NSImage.init(data:))
            DispatchQueue.main.async {
                if let image { self?.imageCache[link] = image }
                completion(image)
            }
        }.resume()
    }

    private func scrollToTop() {
        guard let scroll = mainScroll else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Действия

    private func chooseSource(_ id: String) {
        selection = id
        reading = nil
        feedOrigin = .zero
        feedAnchor = nil
        if !Monitor.isDemo { UserDefaults.standard.set(id, forKey: Self.selectionKey) }
    }

    private func select(_ id: String) {
        guard selection != id || reading != nil else { return }
        chooseSource(id)
        clearSearch()
        DispatchQueue.main.async { [weak self] in
            self?.render(Monitor.shared)
            self?.scrollToTop()
        }
    }

    private func openArticle(_ item: Monitor.NewsItem) {
        guard !item.link.isEmpty else {
            Monitor.shared.toast("У этой новости нет ссылки")
            return
        }
        if reading == nil {
            feedOrigin = mainScroll?.contentView.bounds.origin ?? .zero
            if let document, let row = body.arrangedSubviews.first(where: { $0.identifier?.rawValue == item.link }) {
                feedAnchor = (item.link, row.convert(row.bounds, to: document).minY - feedOrigin.y)
            }
        }
        reading = item
        Monitor.shared.loadArticle(item)
        // Перестраиваем после клика: строка, по которой щёлкнули, ещё обрабатывает событие.
        DispatchQueue.main.async { [weak self] in
            self?.render(Monitor.shared)
            self?.scrollToTop()
        }
    }

    @objc private func closeArticle() {
        reading = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.reading == nil, let scroll = self.mainScroll else { return }
            self.render(Monitor.shared)
            scroll.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            var point = self.feedOrigin
            if let anchor = self.feedAnchor, let document = self.document,
               let row = self.body.arrangedSubviews.first(where: { $0.identifier?.rawValue == anchor.link }) {
                point.y = row.convert(row.bounds, to: document).minY - anchor.offset
            }
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: point, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            self.feedAnchor = nil
        }
    }

    @objc private func openArticleSite() {
        guard let reading, let url = URL(string: reading.link) else { return }
        NSWorkspace.shared.open(url)
    }

    private func articleMenu(_ link: String) -> NSMenu {
        let menu = NSMenu()
        let open = NSMenuItem(title: "Открыть на сайте", action: #selector(menuOpenArticle(_:)), keyEquivalent: "")
        let copy = NSMenuItem(title: "Скопировать ссылку", action: #selector(menuCopyArticle(_:)), keyEquivalent: "")
        for item in [open, copy] {
            item.target = self
            item.representedObject = link
            menu.addItem(item)
        }
        return menu
    }

    @objc private func menuOpenArticle(_ sender: NSMenuItem) {
        guard let link = sender.representedObject as? String, let url = URL(string: link) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func menuCopyArticle(_ sender: NSMenuItem) {
        guard let link = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }

    private func outletMenu(_ id: String) -> NSMenu {
        let menu = NSMenu()
        let pinned = Monitor.shared.newsOutlets.first { $0.id == id }?.pinned ?? false
        for (title, action) in [("Обновить", #selector(menuRefresh(_:))),
                                (pinned ? "Открепить" : "Закрепить", #selector(menuPin(_:))),
                                ("Открыть сайт", #selector(menuOpenSite(_:))),
                                ("Убрать издание", #selector(menuRemove(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        return menu
    }

    @objc private func menuRefresh(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Monitor.shared.refreshOutlet(id)
        render(Monitor.shared)
    }

    @objc private func menuPin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Monitor.shared.togglePinNewsOutlet(id)
        render(Monitor.shared)
    }

    @objc private func menuOpenSite(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let outlet = Monitor.shared.newsOutlets.first(where: { $0.id == id }),
              let url = URL(string: outlet.site) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func menuRemove(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        removeOutlet(id)
    }

    @objc private func removeOutletButton(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        removeOutlet(id)
    }

    private func removeOutlet(_ id: String) {
        Monitor.shared.removeNewsOutlet(id, undoable: true)
        if selection == id {
            chooseSource("all")
            clearSearch()
        }
        DispatchQueue.main.async { [weak self] in self?.render(Monitor.shared) }
    }

    @objc private func refreshSelected() {
        Monitor.shared.refreshOutlet(selection)
        render(Monitor.shared)
    }

    @objc private func openSelectedSite() {
        guard let outlet = Monitor.shared.newsOutlets.first(where: { $0.id == selection }),
              let url = URL(string: outlet.site) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func pinSelected() {
        Monitor.shared.togglePinNewsOutlet(selection)
        render(Monitor.shared)
    }

    @objc private func addSource() {
        let text = addField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let monitor = Monitor.shared
        let result = monitor.addNewsSource(text)
        if monitor.lastAddedOutlet != nil { addField.stringValue = "" }
        monitor.toast(result)
        refresh(monitor)
    }

    @objc private func searchChanged() {
        query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        signature = makeSignature(Monitor.shared)
        renderHeadlines(Monitor.shared)
    }

    private func clearSearch() {
        query = ""
        search.stringValue = ""
    }

    private func resetSearch() {
        clearSearch()
        searchChanged()
        window?.makeFirstResponder(search)
    }

    @objc private func reload() {
        Monitor.shared.refreshNews()
        render(Monitor.shared)
    }
}

// Строки новостей и погоды работают мышью, клавиатурой и через VoiceOver.
final class PanelActionRow: HoverRowView {
    init(label: String, selected: Bool = false, fill: NSColor = .clear) {
        super.init()
        layer?.cornerRadius = NoraUI.Radius.control
        layer?.backgroundColor = fill.cgColor
        selectionColor = Theme.selectionTint(0.16)
        isSelected = selected
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        if selected { setAccessibilityValue("Выбрано") }
        focusRingType = .exterior
        heightAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.workspaceTarget).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }
    override var acceptsFirstResponder: Bool { onTap != nil }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius = NoraUI.Radius.control
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if [" ", "\r"].contains(event.charactersIgnoringModifiers ?? ""), accessibilityPerformPress() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }
}

// MARK: - Подписи и картинка статьи

/// Многострочная подпись, которая сама подстраивает ширину переноса под себя:
/// общая подгонка экрана срабатывает только при смене ширины окна,
/// а новости перерисовываются чаще.
final class FlowLabel: NSTextField {
    override func layout() {
        super.layout()
        let width = bounds.width
        if width > 0, abs(preferredMaxLayoutWidth - width) > 0.5 {
            preferredMaxLayoutWidth = width
            invalidateIntrinsicContentSize()
        }
    }
}

func makeFlowLabel(_ text: String, font: NSFont, color: NSColor = Theme.text, lines: Int = 0) -> FlowLabel {
    let label = FlowLabel(wrappingLabelWithString: text)
    label.font = font
    label.textColor = color
    label.lineBreakMode = .byWordWrapping
    // Перенос задаём и в самом тексте: без этого крупный заголовок
    // иногда считал себя однострочным и обрезался многоточием.
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byWordWrapping
    label.attributedStringValue = NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: color, .paragraphStyle: style,
    ])
    label.maximumNumberOfLines = lines
    label.cell?.truncatesLastVisibleLine = true
    label.isSelectable = false
    label.translatesAutoresizingMaskIntoConstraints = false
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

/// Картинка статьи: заполняет рамку без полей, скругление как у карточек.
private final class ArticleImageView: NSView {

    private let imageLayer = CALayer()

    var image: NSImage? {
        didSet { imageLayer.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = Theme.veil(0.06).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }
}
