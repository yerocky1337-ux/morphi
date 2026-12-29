import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class ChatActionButton: NSButton {
    var run: (() -> Void)?
    override var acceptsFirstResponder: Bool { isEnabled }
    @objc func performAction() { run?() }
}

private enum ConversationStyle {
    static var accent: NSColor { Theme.accent }
    static var panel: NSColor { Theme.card }
    static var userBubble: NSColor { Theme.selectionTint(Theme.isLight ? 0.12 : 0.17) }
}

// MARK: - Архив разговоров

/// Разговоры сайдбара: каждый — отдельный чат со своим названием и датой,
/// как в Claude. Хранятся в JSON рядом с прочими данными Норы.
private extension ChatRecord {
    init(archiving exchange: Monitor.VoiceExchange) {
        let stopped = exchange.pending || exchange.chatError == Self.interruption
        let partial = exchange.pending && exchange.reply == "Думаю…" ? "" : exchange.reply
        self.init(said: exchange.said,
                  reply: stopped || !partial.isEmpty ? partial : (exchange.chatError ?? ""),
                  date: exchange.date, steps: exchange.steps, attachments: exchange.attachments)
        branch = exchange.branch
        if stopped { interrupted = true }
    }

    func restored(failure: ChatSessionFailures.Failure?) -> Monitor.VoiceExchange {
        Monitor.VoiceExchange(said: said, reply: failure?.hadReply == false ? "" : reply,
                              date: date, steps: steps, attachments: attachments,
                              chatError: interrupted == true ? Self.interruption : failure?.message,
                              canRetryChat: interrupted != true && (failure?.canRetry ?? false), branch: branch)
    }
}

private struct ChatArchive {
    struct Entry: Codable {
        var id = UUID().uuidString
        var title: String = ""
        var date: Date = Date()
        var exchanges: [Ex] = []
    }

    typealias Ex = ChatRecord

    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nora/chats.json")
    }

    fileprivate static var didRecoverFromBackup = false
    static var sessionFailures = ChatSessionFailures()
    private static var lastSaveWarning = Date.distantPast

    static func load() -> [Entry] { load(from: fileURL) }

    fileprivate static func load(from url: URL) -> [Entry] {
        didRecoverFromBackup = false
        let backup = url.deletingLastPathComponent().appendingPathComponent("chats.backup.json")
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            // Если приложение закрылось между основной записью и копией,
            // выравниваем резерв по самой свежей целой истории.
            try? data.write(to: backup, options: .atomic)
            return list.sorted { $0.date > $1.date }
        }
        guard let recovered = read(backup) else { return [] }
        didRecoverFromBackup = true
        if let data = try? Data(contentsOf: backup) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        return recovered.sorted { $0.date > $1.date }
    }

    private static func read(_ url: URL) -> [Entry]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([Entry].self, from: data)
    }

    @discardableResult
    static func save(_ list: [Entry]) -> Bool { save(list, to: fileURL) }

    fileprivate static func save(_ list: [Entry], to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(list) else { return false }
        let backup = url.deletingLastPathComponent().appendingPathComponent("chats.backup.json")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // Основной файл и копия пишутся атомарно. Если приложение прервётся
            // между ними, load() обновит копию из целого основного файла.
            try data.write(to: url, options: .atomic)
            try data.write(to: backup, options: .atomic)
            return true
        } catch {
            NSLog("Не удалось сохранить архив чатов Nora: %@", error.localizedDescription)
            if Date().timeIntervalSince(lastSaveWarning) > 30 {
                lastSaveWarning = Date()
                Monitor.shared.toast("Не удалось сохранить историю чатов. Проверьте свободное место на диске.")
            }
            return false
        }
    }

    static func backupRecoveryCheck() -> Bool {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Nora-chat-backup-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("chats.json")
        let legacy = """
        [{"id":"legacy","title":"Ранний чат","date":0,"exchanges":[{"said":"Привет","reply":"Здравствуйте","date":0}]}]
        """
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(legacy.utf8).write(to: path)
        } catch { return false }
        guard let entry = load(from: path).first, entry.id == "legacy",
              let original = entry.exchanges.first, original.said == "Привет", original.reply == "Здравствуйте",
              original.steps.isEmpty, original.attachments.isEmpty else { return false }

        let attachment = folder.appendingPathComponent("example.png")
        let exchange = Ex(said: "Снимок", reply: "Готово", date: Date(), steps: ["Скриншот"], attachments: [attachment])
        let pending = Monitor.VoiceExchange(said: "Запрос", reply: "Начало ответа", date: Date(), pending: true,
                                            steps: ["Шаг"], attachments: [attachment])
        let waiting = Monitor.VoiceExchange(said: "Ещё запрос", reply: "Думаю…", date: Date(), pending: true)
        let sample = [Entry(title: "Проверка восстановления",
                            exchanges: [exchange, Ex(archiving: pending), Ex(archiving: waiting)])]
        guard save(sample, to: path) else { return false }
        do { try Data("повреждённый файл".utf8).write(to: path) } catch { return false }
        let restored = load(from: path)
        guard didRecoverFromBackup, restored.count == 1, restored[0].title == sample[0].title,
              restored[0].exchanges.count == 3, let reply = restored[0].exchanges.first else { return false }
        let partial = restored[0].exchanges[1].restored(failure: nil)
        let empty = restored[0].exchanges[2].restored(failure: nil)
        return reply.steps == exchange.steps && reply.attachments == exchange.attachments
            && partial.said == pending.said && partial.reply == pending.reply && partial.steps == pending.steps
            && partial.attachments == pending.attachments && partial.chatError != nil && !partial.pending && !partial.canRetryChat
            && empty.reply.isEmpty && empty.chatError != nil && !empty.pending && !empty.canRetryChat
            && read(path)?.first?.title == sample[0].title
    }
}

func chatArchiveBackupRecoveryCheck() -> Bool { ChatArchive.backupRecoveryCheck() }

// MARK: - Ассистент

/// Переписка с Норой, история разговоров и голосовой ввод.
final class AssistantScreen: ScreenView {

    private let modern = InterfaceLayout.active.usesWorkspace
    private let pistachio = InterfaceLayout.active == .pistachio
    private var chatTimers: [PistachioChatTimer] = []
    private var resultIDs: [UUID] = []
    private var orbitConsole: StudioVoicePanel?
    private let orbitPopover = NSPopover()
    private let conversationTitle = makeLabel("Новый разговор", font: DesignSystem.Text.heading.font)
    private let conversationMode = makeLabel("", font: DesignSystem.Text.heading.font)
    private var micButton: NSButton?
    private weak var composerMicrophone: NSButton?
    private var composerDictation = ComposerDictation()
    private weak var stopSpeechButton: NSButton?
    private let liveTranscript = makeFlowLabel("", font: DesignSystem.Text.body.font, color: Theme.text, lines: 2)
    private let inlineStatus = makeLabel("", font: Theme.text(12), color: Theme.textMuted)
    private let conversationRow = NSStackView.horizontal(spacing: DesignSystem.Spacing.control)
    private var historyPanel: NSView?
    private var historyHeight: NSLayoutConstraint?
    private var historyWidth: NSLayoutConstraint?
    private var historyDivider: WorkspaceColumnDivider?
    private let historyPopover = NSPopover()
    private var compactHistory = false
    private let historyModel = makeLabel("", font: DesignSystem.Text.caption.font, color: Theme.textMuted)
    private let settingsPopover = NSPopover()
    private let voicePopover = NSPopover()
    private let micHalo = NSView()
    private let statusTitle = makeLabel("", font: Theme.rounded(20, .bold), align: .center)
    private let statusNote = makeLabel("", font: Theme.text(12), color: Theme.textMuted, align: .center)
    private let levelBar = BarView(height: 6)
    private let heardLive = makeLabel("", font: Theme.text(13, .medium), color: Theme.text, align: .center)
    private let accessLabel = makeLabel("", font: Theme.text(11), color: Theme.textMuted)
    private let agentNote = makeFlowLabel("", font: Theme.text(11.5), color: Theme.textMuted, lines: 3)
    private let agentChip = NSStackView.horizontal(spacing: 0)
    private var agentKeyButton: NSButton?
    private let confirmPopup = NSPopUpButton()
    private var shownAgentState = ""

    private var chatScroll: NSScrollView?
    var chatViewportHeight: CGFloat { chatScroll?.contentView.bounds.height ?? 0 }
    private var chatScrollRequest = UUID()
    private var messageBubbles: [(mine: NSView, reply: NSView)] = []
    /// Горизонтальная панель кнопок под пузырём без Auto Layout ограничений.
private final class ChatControlsView: NSView {
    let spacing: CGFloat = 5
    private(set) var items: [NSView] = []
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func addButton(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = true
        items.append(view)
        addSubview(view)
    }

    @discardableResult
    func layoutAndMeasure(maxWidth: CGFloat) -> NSSize {
        let limit = max(DesignSystem.minimumTarget, maxWidth)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0
        for item in items where !item.isHidden {
            let intrinsic = item.intrinsicContentSize
            let w = max(DesignSystem.minimumTarget, ceil(intrinsic.width))
            let h = max(DesignSystem.minimumTarget, ceil(intrinsic.height))
            if x > 0 && x + w > limit {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let target = NSRect(x: x, y: y, width: w, height: h)
            if item.frame != target { item.frame = target }
            x += w + spacing
            maxUsedWidth = max(maxUsedWidth, x - spacing)
            rowHeight = max(rowHeight, h)
        }
        return NSSize(width: ceil(maxUsedWidth), height: ceil(y + rowHeight))
    }
}

/// Вертикальный пузырь сообщения с раскладкой по рамкам (0 Auto Layout ограничений).
private final class ChatBubbleView: NSView {
    var spacing: CGFloat = 3
    var edgeInsets: NSEdgeInsets = NSEdgeInsetsZero
    private(set) var arrangedSubviews: [NSView] = []
    private var customSpacingAfter: [ObjectIdentifier: CGFloat] = [:]
    private var fixedSizes: [ObjectIdentifier: NSSize] = [:]

    override var isFlipped: Bool { true }

    init(spacing: CGFloat = 3) {
        self.spacing = spacing
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func addArrangedSubview(_ view: NSView, fixedSize: NSSize? = nil) {
        let id = ObjectIdentifier(view)
        if !arrangedSubviews.contains(where: { $0 === view }) {
            arrangedSubviews.append(view)
        }
        if let fixedSize { fixedSizes[id] = fixedSize }
        view.translatesAutoresizingMaskIntoConstraints = true
        if view.superview !== self { addSubview(view) }
        needsLayout = true
    }

    func removeArrangedSubview(_ view: NSView) {
        let id = ObjectIdentifier(view)
        arrangedSubviews.removeAll { $0 === view }
        customSpacingAfter.removeValue(forKey: id)
        fixedSizes.removeValue(forKey: id)
        view.removeFromSuperview()
        needsLayout = true
    }

    func setCustomSpacing(_ value: CGFloat, after view: NSView) {
        customSpacingAfter[ObjectIdentifier(view)] = value
        needsLayout = true
    }

    @discardableResult
    func layoutAndMeasure(maxWidth: CGFloat) -> NSSize {
        let innerMax = max(1, maxWidth - edgeInsets.left - edgeInsets.right)
        var y = edgeInsets.top
        var maxChildWidth: CGFloat = 0
        var lastVisible: NSView?

        for sub in arrangedSubviews {
            if sub.isHidden { continue }
            if let prev = lastVisible {
                y += customSpacingAfter[ObjectIdentifier(prev)] ?? spacing
            }
            let id = ObjectIdentifier(sub)
            let size: NSSize
            if let fixed = fixedSizes[id] {
                size = fixed
            } else if let controls = sub as? ChatControlsView {
                size = controls.layoutAndMeasure(maxWidth: innerMax)
            } else if let nested = sub as? ChatBubbleView {
                size = nested.layoutAndMeasure(maxWidth: innerMax)
            } else if let field = sub as? NSTextField {
                if field.lineBreakMode == .byWordWrapping, let cell = field.cell {
                    if abs(field.preferredMaxLayoutWidth - innerMax) > 0.5 {
                        field.preferredMaxLayoutWidth = innerMax
                    }
                    let measured = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: innerMax, height: .greatestFiniteMagnitude))
                    let singleLine = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
                    let textWidth = measured.height > singleLine.height + 1 ? innerMax : min(innerMax, max(1, ceil(measured.width) + 2))
                    size = NSSize(width: textWidth,
                                  height: max(1, ceil(measured.height)))
                } else {
                    let intrinsic = field.intrinsicContentSize
                    size = NSSize(width: min(innerMax, max(1, ceil(intrinsic.width))),
                                  height: max(1, ceil(intrinsic.height)))
                }
            } else {
                let fit = sub.fittingSize
                size = NSSize(width: min(innerMax, max(1, ceil(fit.width))),
                              height: max(1, ceil(fit.height)))
            }
            let target = NSRect(x: edgeInsets.left, y: y, width: size.width, height: size.height)
            if sub.frame != target { sub.frame = target }
            maxChildWidth = max(maxChildWidth, size.width)
            y += size.height
            lastVisible = sub
        }

        let totalWidth = min(maxWidth, ceil(maxChildWidth + edgeInsets.left + edgeInsets.right))
        let totalHeight = ceil(y + edgeInsets.bottom)
        needsLayout = false
        return NSSize(width: totalWidth, height: totalHeight)
    }
}

/// Строка ленты чата (значок Норы + пузырь), без Auto Layout ограничений.
private final class ChatRowView: NSView {
    let mine: Bool
    let alignTop: Bool
    let spacing: CGFloat
    let badge: NSView?
    let badgeSize: CGFloat
    let bubble: ChatBubbleView
    let readableMaxBubbleWidth: CGFloat
    let maxBubbleMultiplier: CGFloat
    let maxBubbleConstant: CGFloat

    override var isFlipped: Bool { true }

    init(mine: Bool, alignTop: Bool, spacing: CGFloat, badge: NSView?, badgeSize: CGFloat = 26,
         bubble: ChatBubbleView, readableMaxBubbleWidth: CGFloat,
         maxBubbleMultiplier: CGFloat, maxBubbleConstant: CGFloat) {
        self.mine = mine
        self.alignTop = alignTop
        self.spacing = spacing
        self.badge = badge
        self.badgeSize = badge != nil ? badgeSize : 0
        self.bubble = bubble
        self.readableMaxBubbleWidth = readableMaxBubbleWidth
        self.maxBubbleMultiplier = maxBubbleMultiplier
        self.maxBubbleConstant = maxBubbleConstant
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        if let badge {
            NSLayoutConstraint.deactivate(badge.constraints)
            badge.translatesAutoresizingMaskIntoConstraints = true
            badge.frame = NSRect(x: 0, y: 0, width: self.badgeSize, height: self.badgeSize)
            for icon in badge.subviews {
                icon.translatesAutoresizingMaskIntoConstraints = true
                icon.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
                let s = icon.intrinsicContentSize
                let iw = s.width > 0 ? s.width : self.badgeSize * 0.6
                let ih = s.height > 0 ? s.height : self.badgeSize * 0.6
                icon.frame = NSRect(x: (self.badgeSize - iw) / 2, y: (self.badgeSize - ih) / 2, width: iw, height: ih)
            }
            addSubview(badge)
        }
        addSubview(bubble)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func layout(width: CGFloat) -> CGFloat {
        let reserved = mine ? 0 : (badgeSize + spacing)
        let maxBubble = max(1, min(readableMaxBubbleWidth,
                                   min(floor(width * maxBubbleMultiplier),
                                       min(width + maxBubbleConstant, width - reserved))))
        let bubbleSize = bubble.layoutAndMeasure(maxWidth: maxBubble)
        let rowHeight = max(bubbleSize.height, badgeSize)
        let bubbleX = mine ? max(0, width - bubbleSize.width) : reserved
        let bubbleY = alignTop ? 0 : (rowHeight - bubbleSize.height)
        let bubbleFrame = NSRect(x: bubbleX, y: bubbleY, width: bubbleSize.width, height: bubbleSize.height)
        if bubble.frame != bubbleFrame { bubble.frame = bubbleFrame }
        if let badge {
            let badgeY = alignTop ? 0 : (rowHeight - badgeSize)
            let badgeFrame = NSRect(x: 0, y: badgeY, width: badgeSize, height: badgeSize)
            if badge.frame != badgeFrame { badge.frame = badgeFrame }
        }
        needsLayout = false
        return rowHeight
    }
}

/// Вертикальная лента сообщений без сцепки всех строк в одну систему Auto Layout.
/// Каждая строка раскладывается по рамкам (0 ограничений в NSISEngine), поэтому
/// длинная история на 500–1000+ реплик работает линейно O(N).
private final class ChatListView: NSView {
    var spacing: CGFloat = 12 {
        didSet {
            guard spacing != oldValue else { return }
            needsLayout = true
        }
    }

    private(set) var arrangedSubviews: [NSView] = []
    private var customSpacingAfter: [ObjectIdentifier: CGFloat] = [:]
    private var fullWidthIDs: Set<ObjectIdentifier> = []
    private var cachedMetrics: [ObjectIdentifier: (width: CGFloat, height: CGFloat)] = [:]
    private var lastWidth: CGFloat = -1
    private var totalHeight: CGFloat = 0
    private lazy var heightConstraint: NSLayoutConstraint = {
        let c = heightAnchor.constraint(equalToConstant: 0)
        c.priority = .defaultHigh
        return c
    }()

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: totalHeight)
    }

    init(spacing: CGFloat = 12) {
        self.spacing = spacing
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint.isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    func addArrangedSubview(_ view: NSView, fullWidth: Bool = true) {
        insertArrangedSubview(view, at: arrangedSubviews.count, fullWidth: fullWidth)
    }

    func insertArrangedSubview(_ view: NSView, at index: Int, fullWidth: Bool = true) {
        let id = ObjectIdentifier(view)
        if let existing = arrangedSubviews.firstIndex(where: { $0 === view }) {
            arrangedSubviews.remove(at: existing)
        }
        let clamped = max(0, min(index, arrangedSubviews.count))
        arrangedSubviews.insert(view, at: clamped)
        if fullWidth { fullWidthIDs.insert(id) } else { fullWidthIDs.remove(id) }
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = fullWidth ? [.width] : []
        if view.superview !== self { addSubview(view) }
        cachedMetrics.removeValue(forKey: id)
        needsLayout = true
    }

    func setCustomSpacing(_ spacing: CGFloat, after view: NSView) {
        customSpacingAfter[ObjectIdentifier(view)] = spacing
        needsLayout = true
    }

    func removeAllArrangedSubviews() {
        let old = arrangedSubviews
        arrangedSubviews.removeAll(keepingCapacity: true)
        customSpacingAfter.removeAll(keepingCapacity: true)
        fullWidthIDs.removeAll(keepingCapacity: true)
        cachedMetrics.removeAll(keepingCapacity: true)
        for view in old {
            view.removeFromSuperview()
        }
        totalHeight = 0
        lastWidth = -1
        if heightConstraint.constant != 0 {
            heightConstraint.constant = 0
            invalidateIntrinsicContentSize()
        }
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - bounds.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        guard width > 1 else { return }
        let widthChanged = abs(width - lastWidth) > 0.5
        lastWidth = width

        var y: CGFloat = 0
        var lastVisible: NSView?
        for view in arrangedSubviews {
            if view.isHidden { continue }
            if let prev = lastVisible {
                y += customSpacingAfter[ObjectIdentifier(prev)] ?? spacing
            }
            let id = ObjectIdentifier(view)
            let isFull = fullWidthIDs.contains(id)
            let targetWidth: CGFloat
            let height: CGFloat
            if let row = view as? ChatRowView {
                targetWidth = width
                if !widthChanged, let cached = cachedMetrics[id], abs(cached.width - width) <= 0.5,
                   !row.needsLayout, !row.bubble.needsLayout {
                    height = cached.height
                } else {
                    height = row.layout(width: width)
                    cachedMetrics[id] = (width, height)
                }
            } else {
                targetWidth = isFull ? width : min(width, max(1, ceil(view.fittingSize.width)))
                if !widthChanged, let cached = cachedMetrics[id], abs(cached.width - targetWidth) <= 0.5, !view.needsLayout {
                    height = cached.height
                } else {
                    let initialHeight = max(cachedMetrics[id]?.height ?? 1, 1)
                    view.frame = NSRect(x: 0, y: y, width: targetWidth, height: initialHeight)
                    view.layoutSubtreeIfNeeded()
                    height = max(1, ceil(view.fittingSize.height))
                    cachedMetrics[id] = (targetWidth, height)
                }
            }
            if abs(view.frame.origin.x) > 0.5 || abs(view.frame.origin.y - y) > 0.5
                || abs(view.frame.size.width - targetWidth) > 0.5 || abs(view.frame.size.height - height) > 0.5 {
                view.frame = NSRect(x: 0, y: y, width: targetWidth, height: height)
            }
            y += height
            lastVisible = view
        }

        if abs(totalHeight - y) > 0.5 {
            totalHeight = y
            heightConstraint.constant = y
            invalidateIntrinsicContentSize()
        }
    }
}

private let chat = ChatListView(spacing: 12)
    private let stateBanner = AssistantStateBannerView()
    private let memorySummaryCard = MemorySummaryCardView()
    private var activeMemoryProposal: MemorySummaryProposal?
    private let field = GrowingTextInput(placeholder: "Напишите Норе…", heightPriority: .init(700))
    private weak var composerModeControl: NSSegmentedControl?
    private var renderedHistoryRevision: Int?
    private var archivedHistoryRevision: Int?
    private struct PendingReplyView {
        var stamp: ChatStreamStamp
        let bubble: ChatBubbleView
        let row: ChatRowView
        let label: FlowLabel
    }
    private var pendingReplyView: PendingReplyView?
    private struct ReplyBubble {
        let exchangeID: UUID
        let bubble: ChatBubbleView
        let row: ChatRowView
        let label: FlowLabel
        var steps: [String]
        var stepLabels: [NSView]
    }
    private var renderedExchangeIDs: [UUID] = []
    /// Служебно: NORA_CHAT_RENDER_FULL=1 — собирать ленту заново каждый раз, для замера «до/после».
    private let fullChatRebuildForced = ProcessInfo.processInfo.environment["NORA_CHAT_RENDER_FULL"] == "1"
    private var chatRenderCheckStage = 0
    private var lastReplyBubble: ReplyBubble?
    private lazy var chatClock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "ru_RU")
        clock.dateFormat = "HH:mm"
        return clock
    }()

    // Сайдбар разговоров.
    private var historyVisibilityKey: String {
        InterfaceLayout.active.appearanceKey("nora_hide_chat_history")
    }

    private var archive: [ChatArchive.Entry] = []
    private var currentChatID: String?
    private let searchField = CenteredSearchField()
    private let chatsStack = NSStackView.vertical(spacing: 2, alignment: .leading)

    struct Draft {
        fileprivate let chatID: String?
        fileprivate let drafts: ChatDrafts

        func flush() { drafts.flush() }
    }

    private let drafts: ChatDrafts
    private var draftID: String { currentChatID ?? drafts.newID }
    private var pending: [ChatAttachment] { drafts[draftID].attachments.map(ChatAttachment.init) }

    var draft: Draft {
        Draft(chatID: currentChatID, drafts: drafts)
    }

    init(restoring draft: Draft? = nil) {
        let loaded = Monitor.isDemo ? [] : ChatArchive.load()
        let file = Monitor.isDemo ? nil : ChatArchive.fileURL
            .deletingLastPathComponent().appendingPathComponent("chat-drafts.json")
        drafts = draft?.drafts ?? ChatDrafts(file: file, chatIDs: loaded.map(\.id))
        currentChatID = draft?.chatID
        archive = loaded
        super.init(title: "Ассистент", subtitle: "Текстовый чат и действия на Mac",
                   symbol: "mic", useScaffold: modern)
        if modern {
            configureScaffoldAction(title: "Новый чат", symbol: "plus") { [weak self] in
                self?.startChatFromShortcut()
            }
        }
        field.stringValue = drafts[draftID].text
        drafts.onWriteFailure = {
            Monitor.shared.toast("Не удалось сохранить черновик. Он доступен до закрытия Норы.")
        }
        drafts.onAttachmentsChanged = { [weak self] id in
            guard let self, self.draftID == id else { return }
            self.updateAttachments()
            self.window?.makeFirstResponder(self.field.editor)
        }
        if ChatArchive.didRecoverFromBackup {
            DispatchQueue.main.async { Monitor.shared.toast("История чатов восстановлена из резервной копии") }
        }

        // The conversation gets the available height. History and controls open on demand.
        if !modern || InterfaceLayout.active == .studio {
            for item in stack.arrangedSubviews.prefix(2) { item.isHidden = true }
        }
        if pistachio {
            preparePistachioPage()
            addRow(pistachioChatHeader())
        }
        let main = buildMain()
        main.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        fillsWindowHeight = true
        fitsViewportHeight = true
        conversationRow.alignment = .top
        conversationRow.addArrangedSubview(main)
        main.heightAnchor.constraint(equalTo: conversationRow.heightAnchor).isActive = true
        main.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let history = buildSidebar()
        let historyWidth = history.widthAnchor.constraint(equalToConstant: modern ? 230 : 246)
        historyWidth.isActive = true
        self.historyWidth = historyWidth
        historyDivider = WorkspaceColumnDivider(panel: history, width: historyWidth, key: "chatHistory", leading: true)
        historyPopover.behavior = .transient
        historyPanel = history
        historyHeight = history.heightAnchor.constraint(equalTo: conversationRow.heightAnchor)
        setHistoryVisible(!InterfaceLayout.active.hidesChatHistory())
        addRow(conversationRow)
        configurePopovers()
        updateAttachments()
        updateSidebar()
        renderChat(Monitor.shared)
        refresh(Monitor.shared)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func configurePopovers() {
        let insets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        let (scroll, _) = makePanelScroll(buildAgentCard(), insets: insets)
        let controller = NSViewController()
        controller.view = scroll
        settingsPopover.contentViewController = controller
        let settingsSize = scroll.documentView?.fittingSize ?? scroll.fittingSize
        settingsPopover.contentSize = NSSize(width: max(settingsSize.width, NoraUI.Space.page * 12),
                                            height: max(settingsSize.height, NoraUI.Space.page * 7))
        settingsPopover.behavior = .transient

        let (voiceScroll, _) = makePanelScroll(buildSide(), insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        let voiceController = NSViewController()
        voiceController.view = voiceScroll
        voicePopover.contentViewController = voiceController
        voicePopover.contentSize = NSSize(width: 312, height: 280)
        voicePopover.behavior = .transient
    }

    override func layout() {
        super.layout()
        // Сохраняем место для всех кнопок ввода и выбранную ширину истории при возврате к двум колонкам.
        let compact = bounds.width < 520 + (historyWidth?.constant ?? 0)
        guard bounds.width > 0, compact != compactHistory else { return }
        compactHistory = compact
        setHistoryVisible(!compact && !InterfaceLayout.active.hidesChatHistory())
    }

    @objc private func showHistory(_ sender: NSButton) {
        let visible = compactHistory ? !historyPopover.isShown : historyPanel?.superview == nil
        setHistoryVisible(visible)
        if compactHistory {
            if visible { historyPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY) }
        } else {
            UserDefaults.standard.set(!visible, forKey: historyVisibilityKey)
        }
    }

    private func setHistoryVisible(_ visible: Bool) {
        guard let panel = historyPanel else { return }
        historyPopover.close()
        historyPopover.contentViewController = nil
        historyHeight?.isActive = false
        if conversationRow.arrangedSubviews.contains(panel) { conversationRow.removeArrangedSubview(panel) }
        panel.removeFromSuperview()
        historyWidth?.isActive = !compactHistory
        historyDivider?.isHidden = compactHistory
        guard visible else { return }
        if compactHistory {
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 400))
            controller.view.addSubview(panel)
            panel.pin(to: controller.view)
            historyPopover.contentViewController = controller
            historyPopover.contentSize = controller.view.bounds.size
        } else {
            conversationRow.addArrangedSubview(panel)
            historyHeight?.isActive = true
        }
    }

    @objc private func showAssistantSettings(_ sender: NSButton) {
        if settingsPopover.isShown { settingsPopover.performClose(nil) }
        else { settingsPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY) }
    }

    @objc private func showChatActions(_ sender: NSButton) {
        let menu = NSMenu()
        let commands = NSMenu()
        for suggestion in AssistantSuggestion.allCases {
            let item = commands.addItem(withTitle: suggestion.title, action: #selector(insertCommandFromMenu(_:)),
                                        keyEquivalent: "")
            item.image = NSImage(compatSymbol: suggestion.symbol, accessibilityDescription: nil)
            item.representedObject = suggestion.rawValue
            item.target = self
        }
        if pistachio {
            menu.pistachioAction("Модель · " + historyModel.stringValue) { [weak self, weak sender] in
                if let sender { self?.showModels(sender) }
            }
            menu.pistachioAction("Голосовой режим") { NotificationCenter.default.post(name: .pistachioVoice, object: nil) }
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Быстрые команды", action: nil, keyEquivalent: "").submenu = commands
        menu.addItem(withTitle: "Экспорт разговора", action: nil, keyEquivalent: "").submenu = exportMenu()
        menu.addItem(withTitle: "Цвет сообщений", action: nil, keyEquivalent: "").submenu = chatColorsMenu()
        menu.addItem(.separator())
        for (title, action) in [("Жесты", #selector(openGestures)),
                                ("Настройки голоса", #selector(showVoiceFromMenu(_:))),
                                ("Голосовые команды", #selector(openVoiceGuide)),
                                ("Настройки ассистента", #selector(showSettingsFromMenu(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = sender
        }
        Localizer.shared.apply(to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func showVoiceFromMenu(_ item: NSMenuItem) {
        if let button = item.representedObject as? NSButton { showVoiceControls(button) }
    }

    @objc private func showSettingsFromMenu(_ item: NSMenuItem) {
        if let button = item.representedObject as? NSButton { showAssistantSettings(button) }
    }

    @objc private func showExport(_ sender: NSButton) {
        exportMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func exportMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, selector) in [("Экспорт в Markdown…", #selector(exportMarkdown)),
                                  ("Экспорт в PDF…", #selector(exportPDF))] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    private var exportMessages: [ExportKit.Message] {
        Monitor.shared.voiceHistory.map {
            ExportKit.Message(said: $0.said, reply: $0.reply, date: $0.date,
                              steps: $0.steps, attachments: $0.attachments)
        }
    }

    private var exportTitle: String {
        let title = conversationTitle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Разговор" : title
    }

    @objc private func exportMarkdown() {
        ExportKit.exportChat(title: exportTitle, messages: exportMessages, asPDF: false)
    }

    @objc private func exportPDF() {
        ExportKit.exportChat(title: exportTitle, messages: exportMessages, asPDF: true)
    }

    @objc private func showVoiceControls(_ sender: NSButton) {
        if voicePopover.isShown { voicePopover.performClose(nil) }
        else { voicePopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: sender.isFlipped ? .minY : .maxY) }
    }

    // MARK: Сайдбар разговоров

    private func buildConversationInspector() -> NSView {
        let column = NSStackView.vertical(spacing: NoraUI.Space.half, alignment: .leading)
        for (symbol, caption, value) in [("cpu", "Модель", historyModel),
                                         ("bubble.left.and.bubble.right", "Режим", conversationMode)] {
            let row = NSStackView.horizontal(spacing: NoraUI.Space.small)
            let label = makeLabel(caption, font: DesignSystem.Text.caption.font, color: Theme.textDim)
            value.font = DesignSystem.Text.caption.font
            value.textColor = Theme.text
            value.lineBreakMode = .byTruncatingTail
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            value.alignment = .right
            row.addArrangedSubview(makeSymbol(symbol, size: DesignSystem.IconSize.inline, color: Theme.textDim))
            row.addArrangedSubview(label)
            row.addArrangedSubview(value)
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        conversationMode.stringValue = taskMode ? "Действия" : "Чат"
        return column
    }

    private func buildSidebar() -> NSView {
        let panel = makeConversationPanel()
        let column = NSStackView.vertical(spacing: 12, alignment: .leading)
        panel.addSubview(column)
        column.pin(to: panel, insets: NSEdgeInsets(top: 16, left: 14, bottom: 14, right: 14))

        column.addArrangedSubview(makeLabel("История", font: DesignSystem.Text.heading.font))
        if !modern {
            historyModel.lineBreakMode = .byTruncatingTail
            column.addArrangedSubview(historyModel)
            historyModel.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }

        configurePanelSearch(searchField, placeholder: "Поиск", target: self, action: #selector(searchChanged))
        column.addArrangedSubview(searchField)
        searchField.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let (listScroll, _) = makePanelScroll(chatsStack, insets: NSEdgeInsetsZero)
        listScroll.hasVerticalScroller = true
        column.addArrangedSubview(listScroll)
        listScroll.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        // Список тянется на всю оставшуюся высоту сайдбара.
        listScroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        guard modern else { return panel }
        let inspector = buildConversationInspector()
        inspector.setContentHuggingPriority(.required, for: .vertical)
        let divider = makeDivider()
        column.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.addArrangedSubview(inspector)
        inspector.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return panel
    }

    /// Пересобирает список разговоров с учётом поиска и выбранного чата.
    private func updateSidebar() {
        conversationTitle.stringValue = archive.first(where: { $0.id == currentChatID })?.title ?? "Новый разговор"
        let focusedChat = (window?.firstResponder as? ChatRow)?.chatID
        chatsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = archive.filter { entry in
            guard !query.isEmpty else { return true }
            if entry.title.lowercased().contains(query) { return true }
            return entry.exchanges.contains {
                $0.said.lowercased().contains(query) || $0.reply.lowercased().contains(query)
            }
        }
        if visible.isEmpty {
            let note = makeLabel(query.isEmpty ? "Разговоров пока нет" : "Ничего не найдено",
                                 font: Theme.text(12), color: Theme.textMuted)
            chatsStack.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: chatsStack.widthAnchor).isActive = true
            return
        }
        for entry in visible {
            let row = ChatRow(entry: entry, selected: entry.id == currentChatID)
            row.onTap = { [weak self] in self?.openChat(entry) }
            row.deleteMenuTarget = self
            chatsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: chatsStack.widthAnchor).isActive = true
            if entry.id == focusedChat { window?.makeFirstResponder(row) }
        }
    }

    @objc private func searchChanged() { updateSidebar() }

    // Снимаем копию до смены ID и отмены запроса в clearVoiceHistory/loadVoiceHistory.
    private func archiveBeforeSwitch() -> Bool {
        let monitor = Monitor.shared
        guard monitor.voiceHistoryRevision != archivedHistoryRevision else { return true }
        if Monitor.isDemo && !monitor.voiceHistory.contains(where: \.pending) { return true }
        return syncArchive(monitor)
    }

    @objc private func newChat() {
        guard archiveBeforeSwitch() else { return }
        selectDraft(for: nil)
        Monitor.shared.clearVoiceHistory()
        renderChat(Monitor.shared)
        refresh(Monitor.shared)
        updateSidebar()
    }

    func startChatFromShortcut() {
        newChat()
        window?.makeFirstResponder(field.editor)
    }

    func searchHistory(for query: SearchContentQuery) -> [SearchHit] {
        var hits: [SearchHit] = []
        for entry in archive {
            let path = Localizer.shared.translate("История чатов") + " › " + entry.title
            for (index, exchange) in entry.exchanges.enumerated() {
                for (mine, text) in [(true, exchange.said), (false, exchange.reply)] {
                    guard let match = query.match(in: text) else { continue }
                    hits.append(SearchHit(title: match.preview, path: path, symbol: "bubble.left",
                                          target: .chat(entry.id, exchange: index, mine: mine), rank: match.rank + 1))
                }
            }
        }
        return hits
    }

    func revealHistoryResult(id: String, exchange: Int, mine: Bool) -> NSView? {
        guard let entry = archive.first(where: { $0.id == id }),
              entry.exchanges.indices.contains(exchange) else { return nil }
        guard openChat(entry), messageBubbles.indices.contains(exchange) else { return nil }
        return revealBubble(exchange, mine: mine)
    }

    private let pins = NSPopUpButton(frame: .zero, pullsDown: true)
    private var pinHeight: NSLayoutConstraint!

    private func installPins(in panel: NSView, below top: NSLayoutYAxisAnchor) -> NSLayoutYAxisAnchor {
        panel.addSubview(pins)
        pins.translatesAutoresizingMaskIntoConstraints = false
        pins.isHidden = true
        pins.setAccessibilityLabel("Закреплённые сообщения")
        pinHeight = pins.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([pins.topAnchor.constraint(equalTo: top),
            pins.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            pins.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12), pinHeight])
        return pins.bottomAnchor
    }

    private func updatePins(_ rows: [Monitor.VoiceExchange]) {
        pins.removeAllItems()
        pins.addItem(withTitle: "Закреплённые")
        var count = 0
        for (i, row) in rows.enumerated() {
            guard let state = row.branch else { continue }
            for mine in [true, false] where mine ? state.questionPinned : state.answerPinned {
                let text = (mine ? row.said : row.reply).replacingOccurrences(of: "\n", with: " ")
                let title = (mine ? "Вы · " : "Нора · ") + String(text.prefix(48))
                count += 1
                if count == 1 { pins.item(at: 0)?.title = "📌 " + title }
                for remove in [false, true] {
                    let item = NSMenuItem(title: remove ? "Открепить" : String(title),
                                          action: #selector(usePin(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = i * 4 + (mine ? 0 : 1) + (remove ? 2 : 0)
                    pins.menu?.addItem(item)
                }
            }
        }
        if count > 1 { pins.item(at: 0)?.title += "  (+\(count - 1))" }
        pins.isHidden = count == 0
        pinHeight?.constant = count == 0 ? 0 : DesignSystem.minimumTarget
    }

    @objc private func usePin(_ item: NSMenuItem) {
        let i = item.tag / 4, mine = item.tag % 2 == 0
        guard Monitor.shared.voiceHistory.indices.contains(i) else { return }
        if item.tag % 4 >= 2 { changeMessage(Monitor.shared.voiceHistory[i].id, .pin(mine)) }
        else { revealBubble(i, mine: mine) }
    }

    @discardableResult private func revealBubble(_ index: Int, mine: Bool) -> NSView? {
        guard messageBubbles.indices.contains(index) else { return nil }
        chatScrollRequest = UUID()
        let message = messageBubbles[index]
        let bubble = mine ? message.mine : message.reply
        layoutSubtreeIfNeeded()
        chatScroll?.documentView?.layoutSubtreeIfNeeded()
        bubble.scrollToVisible(bubble.bounds)
        return bubble
    }

    private enum MessageAction { case pin(Bool), edit(String), select(Int), regenerate }

    private func changeMessage(_ id: UUID, _ action: MessageAction) {
        let monitor = Monitor.shared
        let rows = monitor.voiceHistory
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        guard !monitor.agentRunning, !rows.contains(where: \.pending) else {
            monitor.toast("Дождитесь окончания ответа или остановите его.")
            return
        }
        let row = rows[i]
        var state = row.branch ?? ChatBranch()
        var replacement: [Monitor.VoiceExchange]
        var mine = false
        var generate = false
        switch action {
        case .pin(let question):
            mine = question
            if question { state.questionPinned.toggle() } else { state.answerPinned.toggle() }
            var pinned = row
            pinned.branch = state
            replacement = [pinned] + rows.dropFirst(i + 1)
        case .select(let index):
            guard let next = state.switching(rows[i...].map(ChatRecord.init(archiving:)), to: index) else { return }
            replacement = next.map { $0.restored(failure: nil) }
        case .edit(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                monitor.toast("Введите текст сообщения.")
                return
            }
            mine = true
            state.fork(rows[i...].map(ChatRecord.init(archiving:)), editing: true)
            replacement = [.init(said: text, reply: "", date: row.date, attachments: row.attachments, branch: state)]
        case .regenerate:
            guard AIProviders.isReady(draftProvider) else {
                monitor.toast("Подключите ИИ в разделе «Устройство».")
                return
            }
            if !state.needsAnswer || i != rows.count - 1 {
                state.fork(rows[i...].map(ChatRecord.init(archiving:)), editing: true)
            }
            generate = true
            replacement = [.init(said: row.said, reply: "", date: row.date, attachments: row.attachments, branch: state)]
        }
        renderedExchangeIDs = []
        monitor.replaceChatSuffix(at: i, with: replacement)
        if generate {
            monitor.startTextChat(row.said, attachments: row.attachments.map(ChatAttachment.init),
                                  retrying: replacement[0].id, provider: draftProvider)
        }
        refresh(monitor)
        revealBubble(i, mine: mine)
    }

    private func messageControls(_ row: Monitor.VoiceExchange, mine: Bool, label: FlowLabel) -> NSView {
        let bar = ChatControlsView()
        let id = row.id
        let state = row.branch ?? ChatBranch()
        func button(_ title: String, _ tip: String, _ run: @escaping () -> Void) -> ChatActionButton {
            let b = ChatActionButton(title: title, target: nil, action: nil)
            b.controlSize = .small
            b.bezelStyle = .roundRect
            b.toolTip = tip
            b.setAccessibilityLabel(tip)
            b.run = run
            b.target = b
            b.action = #selector(ChatActionButton.performAction)
            bar.addButton(b)
            return b
        }
        if mine {
            let edit = button("Изменить", "Изменить сообщение") {}
            let save = button("Сохранить", "Сохранить правку") { [weak self, weak label] in
                guard let label else { return }
                self?.changeMessage(id, .edit(label.currentEditor()?.string ?? label.stringValue))
            }
            let original = row.said
            let cancel = button("Отмена", "Отменить правку") {}
            cancel.run = { [weak label, weak edit, weak save, weak cancel, weak bar] in
                label?.abortEditing()
                label?.stringValue = original
                label?.isEditable = false
                label?.isSelectable = true
                label?.setAccessibilityLabel(nil)
                edit?.isHidden = false
                save?.isHidden = true
                cancel?.isHidden = true
                bar?.superview?.needsLayout = true
                bar?.superview?.superview?.needsLayout = true
                if let edit { edit.window?.makeFirstResponder(edit) }
            }
            save.isHidden = true
            cancel.isHidden = true
            edit.run = { [weak edit, weak save, weak cancel, weak label, weak bar] in
                edit?.isHidden = true
                save?.isHidden = false
                cancel?.isHidden = false
                label?.isEditable = true
                label?.setAccessibilityLabel("Текст сообщения")
                bar?.superview?.needsLayout = true
                bar?.superview?.superview?.needsLayout = true
                label?.selectText(nil)
            }
        } else {
            let title = state.needsAnswer ? "Получить ответ заново" : "Перегенерировать"
            _ = button(title, title) { [weak self] in self?.changeMessage(id, .regenerate) }
        }
        if mine || !state.needsAnswer {
            let pinned = mine ? state.questionPinned : state.answerPinned
            _ = button(pinned ? "Открепить" : "Закрепить",
                       (pinned ? "Открепить" : "Закрепить") + (mine ? " сообщение" : " ответ")) { [weak self] in
                self?.changeMessage(id, .pin(mine))
            }
        }
        if !mine && !state.others.isEmpty {
            let stack = ChatBubbleView(spacing: 3)
            stack.addArrangedSubview(bar)
            let nav = ChatControlsView()
            let current = state.selected, total = state.others.count + 1
            for delta in [-1, 1] {
                let b = ChatActionButton(title: delta < 0 ? "‹" : "›", target: nil, action: nil)
                b.controlSize = .small
                b.bezelStyle = .roundRect
                let tip = delta < 0 ? "Предыдущая ветка" : "Следующая ветка"
                b.toolTip = tip
                b.setAccessibilityLabel(tip)
                b.run = { [weak self] in self?.changeMessage(id, .select(current + delta)) }
                b.target = b
                b.action = #selector(ChatActionButton.performAction)
                b.isEnabled = (0..<total).contains(current + delta)
                nav.addButton(b)
                if delta < 0 { nav.addButton(NSTextField(labelWithString: "\(current + 1)/\(total)")) }
            }
            stack.addArrangedSubview(nav)
            return stack
        }
        return bar
    }

    static func contentSearchCheck() -> Bool {
        let assistant = AssistantScreen()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 963, height: 620))
        host.addSubview(assistant)
        assistant.pin(to: host)
        host.layoutSubtreeIfNeeded()

        let text = "Согласовать с командой, затем встречаемся у моста."
        let exchanges = (0..<14).map { index in
            ChatArchive.Ex(said: "Вопрос \(index)", reply: index == 9 ? text : "Ответ \(index)", date: Date())
        }
        let entry = ChatArchive.Entry(title: "Архив", exchanges: exchanges)
        assistant.archive = [entry]
        let query = SearchContentQuery("у моста")
        let hits = assistant.searchHistory(for: query)
        guard hits.count == 1, hits[0].title.contains("у моста"),
              case .chat(let id, let exchange, let mine) = hits[0].target, id == entry.id, exchange == 9, !mine,
              let bubble = assistant.revealHistoryResult(id: id, exchange: exchange, mine: mine) as? ChatBubbleView,
              let clip = assistant.chatScroll?.contentView,
              bubble.arrangedSubviews.contains(where: { ($0 as? NSTextField)?.stringValue == text }) else { return false }
        let visible = clip.bounds.intersects(clip.convert(bubble.bounds, from: bubble))
        assistant.archive.removeAll()
        return visible && assistant.searchHistory(for: query).isEmpty
            && assistant.revealHistoryResult(id: id, exchange: exchange, mine: mine) == nil
    }

    static func draftIsolationCheck() -> Bool {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("chat-drafts.json")
        let first = ChatArchive.Entry(title: "Первый разговор")
        let second = ChatArchive.Entry(title: "Второй разговор")
        let ids = [first.id, second.id]
        let stored = ChatDrafts(file: file, chatIDs: ids)
        let screen = AssistantScreen(restoring: Draft(chatID: nil, drafts: stored))
        screen.archive = [first, second]
        screen.openChat(first)
        screen.field.stringValue = "Неотправленный текст"
        screen.saveDraftText()
        screen.saveProvider(AIProvider(id: "ollama", baseURL: "", model: "first-model", slot: "first-slot"), for: first.id)
        screen.openChat(second)
        let attachment = temporary.appendingPathComponent("тест.txt")
        guard stored.attach([attachment], to: first.id), screen.field.stringValue.isEmpty,
              screen.pending.isEmpty, stored[second.id].model == nil else { return false }

        screen.newChat()
        screen.field.stringValue = "Новый разговор"
        screen.saveDraftText()
        screen.draft.flush()
        let reloaded = ChatDrafts(file: file, chatIDs: ids)
        let reopened = AssistantScreen(restoring: Draft(chatID: nil, drafts: reloaded))
        reopened.archive = [first, second]
        guard reopened.field.stringValue == "Новый разговор" else { return false }
        reopened.openChat(first)
        guard reopened.field.stringValue == "Неотправленный текст", reopened.pending.map(\.url) == [attachment],
              reloaded[first.id].model?.slot == "first-slot" else { return false }
        var undoDeletion: (() -> Void)?
        let previousToast = Monitor.shared.onToast
        defer { Monitor.shared.onToast = previousToast }
        Monitor.shared.onToast = { _, undo in undoDeletion = undo }
        let delete = NSMenuItem()
        delete.representedObject = first.id
        reopened.deleteChatAction(delete)
        guard !reopened.archive.contains(where: { $0.id == first.id }), let undoDeletion else { return false }
        undoDeletion()
        guard reopened.archive.contains(where: { $0.id == first.id }) else { return false }
        reopened.openChat(first)
        guard reopened.field.stringValue == "Неотправленный текст", reopened.pending.map(\.url) == [attachment] else { return false }
        reopened.clearDraftContent()
        reopened.openChat(second)
        let final = ChatDrafts(file: file, chatIDs: ids)
        return final[first.id].text.isEmpty && final[first.id].attachments.isEmpty
            && final[first.id].model?.name == "first-model" && final[final.newID].text == "Новый разговор"
    }

    private func selectDraft(for chatID: String?) {
        Monitor.shared.cancelComposerDictation()
        composerDictation.reset()
        drafts.flush()
        currentChatID = chatID
        field.stringValue = drafts[draftID].text
        updateAttachments()
    }

    private func saveDraftText() {
        let text = field.stringValue
        let model = Self.modelReference(for: draftProvider)
        drafts.update(draftID, flushImmediately: false) { entry in
            entry.text = text
            if !text.isEmpty, entry.model == nil { entry.model = model }
        }
    }

    /// Открыть разговор из сайдбара: поднимаем его в ленту.
    @discardableResult
    private func openChat(_ entry: ChatArchive.Entry) -> Bool {
        if historyPopover.isShown { historyPopover.close() }
        guard entry.id != currentChatID else { return true }
        guard archiveBeforeSwitch() else { return false }
        selectDraft(for: entry.id)
        let exchanges = entry.exchanges.enumerated().map { index, ex in
            ex.restored(failure: ChatArchive.sessionFailures.failure(in: entry.id, at: index, date: ex.date))
        }
        Monitor.shared.loadVoiceHistory(exchanges)
        renderChat(Monitor.shared)
        refresh(Monitor.shared)
        updateSidebar()
        return true
    }

    /// Внутренний, чтобы строка сайдбара могла указать на него через #selector.
    @objc func deleteChatAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let removed = archive.first(where: { $0.id == id }) else { return }
        let remaining = archive.filter { $0.id != id }
        let draft = drafts[id]
        var pictures: [URL: Data] = [:]
        do {
            for url in draft.screenshots where ChatAttachmentInput.isManaged(url) && FileManager.default.fileExists(atPath: url.path) {
                pictures[url] = try Data(contentsOf: url, options: .mappedIfSafe)
            }
        } catch {
            Monitor.shared.toast("Не удалось подготовить вложения к удалению. Разговор сохранён.")
            return
        }
        guard Monitor.isDemo || ChatArchive.save(remaining) else { return }
        let failures = removed.exchanges.enumerated().reduce(into: [Int: ChatSessionFailures.Failure]()) { result, pair in
            result[pair.offset] = ChatArchive.sessionFailures.failure(in: id, at: pair.offset, date: pair.element.date)
        }
        archive = remaining
        drafts.delete(id)
        for url in pictures.keys { ChatAttachmentInput.removeManaged(url) }
        ChatArchive.sessionFailures.replace([:], for: id)
        if id == currentChatID {
            selectDraft(for: nil)
            Monitor.shared.clearVoiceHistory()
            renderChat(Monitor.shared)
            refresh(Monitor.shared)
        }
        updateSidebar()
        Monitor.shared.onToast?("Разговор удалён", { [weak self] in
            guard let self, !AppLock.shared.isLocked, !self.archive.contains(where: { $0.id == id }) else { return }
            do {
                for (url, data) in pictures where !FileManager.default.fileExists(atPath: url.path) {
                    try data.write(to: url, options: [.atomic])
                }
            } catch {
                Monitor.shared.toast("Не удалось восстановить снимок разговора.")
                return
            }
            let restored = (self.archive + [removed]).sorted { $0.date > $1.date }
            guard Monitor.isDemo || ChatArchive.save(restored) else { return }
            self.archive = restored
            self.drafts.restore(draft, for: id)
            ChatArchive.sessionFailures.replace(failures, for: id)
            self.updateSidebar()
            Monitor.shared.toast("Разговор восстановлен")
        })
    }

    /// Разговор из ленты уходит в архив: создаём запись или обновляем текущую.
    @discardableResult
    private func syncArchive(_ monitor: Monitor) -> Bool {
        let history = monitor.voiceHistory
        let revision = monitor.voiceHistoryRevision
        guard let first = history.first, let last = history.last else { return true }
        let id = draftID
        let exchanges = history.map { ChatArchive.Ex(archiving: $0) }
        var updated = archive
        if let index = updated.firstIndex(where: { $0.id == id }) {
            updated[index].exchanges = exchanges
            updated[index].date = last.date
        } else {
            updated.insert(ChatArchive.Entry(id: id, title: Self.title(from: first.said),
                                             date: last.date, exchanges: exchanges), at: 0)
        }
        // При сбое записи не теряем активный запрос и не меняем принадлежность черновика.
        guard Monitor.isDemo || ChatArchive.save(updated) else { return false }
        archive = updated
        archivedHistoryRevision = revision
        var failures: [Int: ChatSessionFailures.Failure] = [:]
        for (index, exchange) in history.enumerated() {
            if let message = exchange.chatError {
                failures[index] = .init(date: exchange.date, message: message, hadReply: !exchange.reply.isEmpty,
                                        canRetry: exchange.canRetryChat)
            }
        }
        ChatArchive.sessionFailures.replace(failures, for: id)
        if currentChatID == nil {
            currentChatID = id
            drafts.archiveNewChat()
        }
        updateSidebar()
        return true
    }

    private static func title(from text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 40 else { return clean.isEmpty ? "Без названия" : clean }
        return String(clean.prefix(40)) + "…"
    }

    // MARK: Сборка

    /// Чат — рабочая область, поэтому её поверхности остаются спокойными и читаемыми
    /// поверх любого фонового фото. Стекло оставляем навигации и системным контролам.
    private func makeConversationPanel() -> NSView {
        makePanel(radius: modern ? NoraUI.Radius.panel : Theme.radius, fill: ConversationStyle.panel)
    }

    /// Голосовое управление и состояние микрофона.
    private func buildSide() -> NSView {
        let column = NSStackView.vertical(spacing: 8, alignment: .leading)

        heardLive.lineBreakMode = .byWordWrapping
        heardLive.maximumNumberOfLines = 2
        heardLive.font = Theme.text(14, .medium)
        heardLive.alignment = .left
        column.addArrangedSubview(heardLive)
        heardLive.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        let stage = NSStackView.horizontal(spacing: 10)
        stage.alignment = .centerY
        stage.translatesAutoresizingMaskIntoConstraints = false

        micHalo.translatesAutoresizingMaskIntoConstraints = false
        micHalo.wantsLayer = true
        micHalo.layer?.cornerRadius = 22
        let button = RoundButton()
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.layer?.cornerRadius = 18
        button.image = NSImage(compatSymbol: "mic.fill", accessibilityDescription: "Слушать")
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggleListen)
        micHalo.addSubview(button)
        NSLayoutConstraint.activate([
            micHalo.widthAnchor.constraint(equalToConstant: 44),
            micHalo.heightAnchor.constraint(equalToConstant: 44),
            button.widthAnchor.constraint(equalToConstant: 36),
            button.heightAnchor.constraint(equalToConstant: 36),
            button.centerXAnchor.constraint(equalTo: micHalo.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: micHalo.centerYAnchor),
        ])
        micButton = button

        let words = NSStackView.vertical(spacing: 2, alignment: .leading)
        statusTitle.font = Theme.text(14, .semibold)
        statusTitle.alignment = .left
        statusNote.lineBreakMode = .byWordWrapping
        statusNote.maximumNumberOfLines = 2
        statusNote.alignment = .left
        words.addArrangedSubview(statusTitle)
        words.addArrangedSubview(statusNote)
        levelBar.tint = Theme.accent
        words.addArrangedSubview(levelBar)
        levelBar.widthAnchor.constraint(equalToConstant: 140).isActive = true

        stage.addArrangedSubview(micHalo)
        stage.addArrangedSubview(words)
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        stage.addArrangedSubview(flex)
        let voicePill = makePillButton("Голос Норы…", symbol: "waveform", height: 26,
                                       target: self, action: #selector(openVoicePicker))
        column.addArrangedSubview(stage)
        stage.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let voiceActions = NSStackView.horizontal(spacing: 8)
        voiceActions.addArrangedSubview(voicePill)
        voiceActions.addArrangedSubview(makePillButton("Доступ…", symbol: "lock.shield", style: .ghost, height: 26,
                                                       target: self, action: #selector(openAccessMenu(_:))))
        column.addArrangedSubview(voiceActions)
        if !modern {
            column.addArrangedSubview(makePillButton("Голосовые команды", symbol: "list.bullet", style: .ghost,
                                                     target: self, action: #selector(openVoiceGuide)))
        }

        let toggles = NSStackView.vertical(spacing: 2, alignment: .leading)
        let always = ToggleRow(title: "Слушать «Нора»", symbol: "ear",
                               isOn: Monitor.shared.alwaysListening) { on in
            Monitor.shared.alwaysListening = on
            Monitor.shared.toast(on ? "Скажите «Нора, …», и я сделаю" : "Слушаю только по кнопке")
        }
        always.toolTip = "Нора слушает в фоне и выполняет фразы со своим именем: «Нора, открой ютуб»."
            + " Распознавание идёт на этом Mac."
        let voice = ToggleRow(title: "Отвечать голосом", symbol: "speaker.wave.2",
                              isOn: Monitor.shared.voiceAnswers) { on in
            Monitor.shared.voiceAnswers = on
        }
        let conversation = ToggleRow(title: "Разговор", symbol: "waveform",
                                     isOn: Monitor.shared.conversationMode) { on in
            Monitor.shared.setConversationMode(on)
        }
        conversation.toolTip = "После ответа Нора снова включает микрофон. Выключите режим, чтобы закончить разговор."
        toggles.addArrangedSubview(conversation)
        toggles.addArrangedSubview(always)
        toggles.addArrangedSubview(voice)
        for toggle in [conversation, always, voice] {
            toggle.widthAnchor.constraint(equalTo: toggles.widthAnchor).isActive = true
        }
        let divider = makeDivider()
        column.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.addArrangedSubview(toggles)
        toggles.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        accessLabel.lineBreakMode = .byTruncatingTail
        accessLabel.maximumNumberOfLines = 1
        accessLabel.alignment = .left
        column.addArrangedSubview(accessLabel)
        accessLabel.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return column
    }

    /// Карточка ИИ-помощника: ключ Claude, когда спрашивать разрешение, включён ли.
    private func buildAgentCard() -> NSView {
        let card = NSStackView.vertical(spacing: 10, alignment: .leading)
        card.wantsLayer = true
        card.styleAsCard(radius: NoraUI.Radius.card, fill: Theme.cardStrong)
        card.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        card.translatesAutoresizingMaskIntoConstraints = false

        let head = NSStackView.horizontal(spacing: 8)
        head.alignment = .centerY
        head.addArrangedSubview(makeRoundIcon("sparkles", tint: ConversationStyle.accent, size: 24))
        head.addArrangedSubview(makeLabel("ИИ-помощник", font: Theme.text(13.5, .bold)))
        head.addArrangedSubview(agentChip)
        card.addArrangedSubview(head)
        agentNote.lineBreakMode = .byWordWrapping
        agentNote.maximumNumberOfLines = 3
        card.addArrangedSubview(agentNote)
        agentNote.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -28).isActive = true

        let key = makePillButton("ИИ и ключ", symbol: "key.fill", height: 28,
                                 target: self, action: #selector(editKey))
        agentKeyButton = key
        card.addArrangedSubview(key)
        confirmPopup.removeAllItems()
        for mode in AgentConfirm.allCases { confirmPopup.addItem(withTitle: mode.title) }
        confirmPopup.selectItem(at: Monitor.shared.agentConfirmMode.rawValue)
        confirmPopup.controlSize = .small
        confirmPopup.font = Theme.text(11.5)
        confirmPopup.target = self
        confirmPopup.action = #selector(confirmChanged)
        confirmPopup.toolTip = "Когда спрашивать разрешение перед действием на Mac"
        confirmPopup.setAccessibilityLabel("Подтверждение действий на Mac")
        confirmPopup.translatesAutoresizingMaskIntoConstraints = false
        card.addArrangedSubview(confirmPopup)
        return card
    }

    private var accessCheckedAt = Date.distantPast

    private func updateAgentCard(_ monitor: Monitor, ready: Bool) {
        let state = "\(ready)\(monitor.agentEnabled)\(monitor.agentRunning)\(AIProviders.current.title)"
        guard state != shownAgentState else { return }
        shownAgentState = state
        agentChip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let chip: NSView
        if !ready {
            chip = makeChip("Локальный режим", tint: Theme.good)
            agentNote.stringValue = "Локальные команды работают. Для сложных просьб можно подключить ИИ."
            agentNote.toolTip = "Подключите Claude, OpenAI, Gemini или другую модель, чтобы Нора могла выполнять сложные просьбы."
        } else if monitor.agentRunning {
            chip = makeChip("работает", tint: Theme.accent, symbol: "bolt.fill")
            agentNote.stringValue = "Выполняю просьбу · опасные действия спрошу"
            agentNote.toolTip = "Выполняю просьбу. Опасные действия спрошу заранее."
        } else {
            chip = makeChip("включён", tint: Theme.good)
            agentNote.stringValue = "Сложные просьбы · подтверждение действий ниже"
            agentNote.toolTip = "Сложные просьбы выполняет \(AIProviders.current.title). Настройте подтверждение действий в меню справа."
        }
        agentChip.addArrangedSubview(chip)
        confirmPopup.isHidden = !ready
        agentKeyButton?.title = ready ? "ИИ и ключ" : "Подключить ИИ"
    }

    private func configureComposerActions() {
        field.onChange = { [weak self] in
            guard let self else { return }
            if self.field.stringValue.isEmpty { self.composerDictation.reset() }
            self.saveDraftText()
            self.updateComposerMicrophone(Monitor.shared)
            self.updateSendButton()
        }
        field.onSubmit = { [weak self] in
            if !Monitor.shared.agentRunning { self?.send() }
        }
        field.onCancel = { [weak self] in
            guard let self else { return false }
            if Monitor.shared.cancelComposerDictation() || self.interruptSpeech() { return true }
            guard Monitor.shared.agentRunning else { return false }
            self.stopAgent()
            return true
        }
    }

    private func makeModeSelector() -> NSSegmentedControl {
        let modeControl = NSSegmentedControl(labels: ["Чат", "Действия"], trackingMode: .selectOne,
                                             target: self, action: #selector(modeChanged(_:)))
        modeControl.controlSize = .small
        sizeWorkspaceControl(modeControl)
        modeControl.font = DesignSystem.Text.caption.font
        modeControl.segmentStyle = .capsule
        modeControl.setAccessibilityLabel("Режим ассистента")
        modeControl.selectedSegment = UserDefaults.standard.bool(forKey: "nora_govorilka_task_mode") ? 1 : 0
        modeControl.setToolTip("Спросите Нору или дайте команду, например «Поставь будильник на 17:30». Шаги ИИ на Mac потребуют подтверждения.", forSegment: 0)
        modeControl.setToolTip("Выполнить поручение на Mac с подключённой моделью ИИ", forSegment: 1)
        composerModeControl = modeControl
        modeControl.translatesAutoresizingMaskIntoConstraints = false
        if !modern { modeControl.heightAnchor.constraint(equalToConstant: 24).isActive = true }
        modeControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        return modeControl
    }

    private func buildMain() -> NSView {
        let dropTarget = ChatAttachmentDropView()
        let panel = pistachio ? NSView() : makeConversationPanel()
        panel.translatesAutoresizingMaskIntoConstraints = false
        dropTarget.addSubview(panel)
        panel.pin(to: dropTarget)
        dropTarget.onAttachments = { [weak self] urls, imported in self?.addAttachments(urls, imported: imported) ?? false }
        let normalBorder = panel.layer?.borderColor
        dropTarget.onTargeted = { [weak panel] active in panel?.layer?.borderColor = active ? Theme.accent.cgColor : normalBorder }
        field.editor.onPasteAttachments = { [weak self] board in
            guard let self, ChatAttachmentInput.canRead(board) else { return false }
            let attached = ChatAttachmentInput.read(board) { self.addAttachments($0, imported: $1) }
            if !attached, self.pending.count < ChatAttachmentInput.maximum { Monitor.shared.toast("Не удалось вставить вложение.") }
            return true
        }

        if pistachio {
            buildPistachioChat(in: panel, dropTarget: dropTarget)
            return dropTarget
        }

        // Шапка: название разговора слева, дополнительные действия справа.
        let header = NSStackView.horizontal(spacing: 12)
        header.alignment = .centerY
        let title = makeLabel("Ассистент", font: DesignSystem.Text.heading.font, color: Theme.text)
        let heading = NSStackView.vertical(spacing: 2, alignment: .leading)
        heading.addArrangedSubview(modern ? conversationTitle : title)
        conversationTitle.lineBreakMode = .byTruncatingTail
        conversationTitle.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        inlineStatus.lineBreakMode = .byTruncatingTail
        inlineStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.addArrangedSubview(inlineStatus)
        if modern {
            heading.addArrangedSubview(liveTranscript)
            liveTranscript.widthAnchor.constraint(equalTo: heading.widthAnchor).isActive = true
            liveTranscript.isHidden = true
        }
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        header.addArrangedSubview(heading)
        if InterfaceLayout.active == .studio {
            header.addArrangedSubview(makeCircleButton("square.and.pencil", diameter: DesignSystem.primaryTarget,
                                                       title: "Новый чат", style: .ghost, target: self,
                                                       action: #selector(newChat)))
            header.addArrangedSubview(makeCircleButton("waveform", diameter: DesignSystem.primaryTarget,
                                                       title: "Орбита и быстрые действия", style: .ghost, target: self,
                                                       action: #selector(showStudioOrbit(_:))))
        }
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        header.addArrangedSubview(headerSpacer)
        let stopSpeech = makeCircleButton("speaker.slash", diameter: modern ? DesignSystem.primaryTarget : 30,
                                          title: Localizer.shared.translate("Остановить озвучку"), style: .ghost,
                                          target: self, action: #selector(stopSpeechFromButton))
        stopSpeech.isHidden = true
        stopSpeechButton = stopSpeech
        header.addArrangedSubview(stopSpeech)
        header.addArrangedSubview(makePillButton("История", symbol: "clock", style: .ghost,
                                                  height: modern ? DesignSystem.primaryTarget : 30,
                                                  target: self, action: #selector(showHistory(_:))))
        if modern {
            header.addArrangedSubview(makeCircleButton("ellipsis", diameter: DesignSystem.primaryTarget,
                                                      title: "Действия чата", style: .ghost,
                                                      target: self, action: #selector(showChatActions(_:))))
        } else {
            header.addArrangedSubview(makeCircleButton("square.and.arrow.up", diameter: 30,
                                                      title: "Экспорт разговора", style: .ghost,
                                                      target: self, action: #selector(showExport(_:))))
            header.addArrangedSubview(makePillButton("Новый чат", symbol: "plus", style: .accent, height: 30,
                                                     target: self, action: #selector(newChat)))
            header.addArrangedSubview(makeCircleButton("ellipsis", diameter: 30,
                                                      title: "Настройки ассистента", style: .ghost,
                                                      target: self, action: #selector(showAssistantSettings(_:))))
        }
        header.translatesAutoresizingMaskIntoConstraints = false

        let (scroll, _) = makePanelScroll(chat, insets: NSEdgeInsets(top: 14, left: 24, bottom: 16, right: 24))
        chatScroll = scroll
        // В низком окне сначала включается прокрутка внутри длинного черновика.
        let readingSpace = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240)
        readingSpace.priority = .defaultHigh
        readingSpace.isActive = true
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true

        // Строка ввода — карточка в духе Claude: сверху поле, снизу скрепка,
        // «Чат / Задача», модель, микрофон и терракотовая кнопка «отправить».
        let composer = NSStackView.vertical(spacing: NoraUI.Space.small)
        composer.alignment = .leading
        let inset = DesignSystem.Spacing.control
        composer.edgeInsets = NSEdgeInsets(top: NoraUI.Space.small, left: inset,
                                          bottom: NoraUI.Space.small, right: inset)
        composer.translatesAutoresizingMaskIntoConstraints = false

        configureComposerActions()
        let attachmentScroll = makeAttachmentScroll()
        composer.addArrangedSubview(attachmentScroll)
        attachmentScroll.widthAnchor.constraint(equalTo: composer.widthAnchor, constant: -2 * inset).isActive = true
        composer.addArrangedSubview(field)
        field.widthAnchor.constraint(equalTo: composer.widthAnchor, constant: -2 * inset).isActive = true

        let bar = NSStackView.horizontal(spacing: NoraUI.Space.small)
        bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false
        // Скрепка — прикрепить фото, аудио, видео или любой файл.
        bar.addArrangedSubview(makeCircleButton("plus", diameter: modern ? DesignSystem.primaryTarget : 30, title: "Добавить вложение",
                                                tint: Theme.textDim, style: .ghost,
                                                target: self, action: #selector(showAttachmentMenu(_:))))
        // Режим, как «Чат / Cowork» у Claude: болтаем или даём поручение помощнику.
        let modeControl = makeModeSelector()
        bar.addArrangedSubview(modeControl)
        let flex = NSView()
        flex.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        flex.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        bar.addArrangedSubview(flex)
        // Выбор модели — прямо в строке ввода: значок, короткое имя, стрелка.
        modelButton.bezelStyle = .regularSquare
        modelButton.isBordered = false
        modelButton.wantsLayer = true
        modelButton.layer?.cornerRadius = NoraUI.Radius.control
        modelButton.layer?.cornerCurve = .continuous
        modelButton.layer?.backgroundColor = Theme.veil(0.07).cgColor
        modelButton.layer?.borderWidth = 1
        modelButton.layer?.borderColor = Theme.hairline.cgColor
        modelButton.font = Theme.text(12, .medium)
        modelButton.contentTintColor = Theme.textDim
        modelButton.image = NSImage(compatSymbol: "sparkles", accessibilityDescription: nil)
        modelButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        modelButton.imagePosition = .imageLeading
        modelButton.imageHugsTitle = true
        modelButton.target = self
        modelButton.action = #selector(showModels(_:))
        modelButton.toolTip = "Модель ИИ. Нажмите, чтобы сменить"
        modelButton.translatesAutoresizingMaskIntoConstraints = false
        modelButton.heightAnchor.constraint(equalToConstant: modern ? DesignSystem.minimumTarget : 30).isActive = true
        modelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.minimumTarget).isActive = true
        modelButton.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        modelButton.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
        bar.addArrangedSubview(modelButton)
        let microphone = makeCircleButton("mic.fill", diameter: modern ? DesignSystem.primaryTarget : 30,
                                          title: "Диктовать черновик", tint: modern ? Theme.accentInk : Theme.textDim,
                                          style: modern ? .accent : .ghost, target: self,
                                          action: #selector(toggleComposerDictation))
        composerMicrophone = microphone
        bar.addArrangedSubview(microphone)
        let sendButton = makeCircleButton("arrow.up", diameter: modern ? DesignSystem.primaryTarget : 32,
                                          title: "Отправить", style: modern ? .plain : .accent,
                                          target: self, action: #selector(send))
        sendButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: (13 * ButtonSize.scale).rounded(), weight: .bold)
        self.sendButton = sendButton
        bar.addArrangedSubview(sendButton)
        composer.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalTo: composer.widthAnchor, constant: -2 * inset).isActive = true

        updateSendButton()

        let material = DesignSystem.glassPanel(radius: NoraUI.Radius.toolbar, interactive: true,
                                              content: composer, role: .composer)
        material.translatesAutoresizingMaskIntoConstraints = false
        for view in [header, scroll, material] as [NSView] { panel.addSubview(view) }
        let composerWidth = material.widthAnchor.constraint(equalToConstant: 960)
        composerWidth.priority = .defaultHigh
        var chatTop = header.bottomAnchor
        if modern {
            let divider = makeDivider()
            panel.addSubview(divider)
            NSLayoutConstraint.activate([
                divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
                divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            ])
            chatTop = divider.bottomAnchor
        }
        if InterfaceLayout.active == .studio {
            let orbit = StudioVoicePanel(
                target: self, voice: #selector(toggleListen), overview: #selector(openStudioOverview),
                timer: #selector(startStudioTimer), tasks: #selector(openStudioTasks), notes: #selector(openStudioNotes)
            )
            let controller = NSViewController()
            let fit = orbit.fittingSize
            let size = NSSize(width: max(680, ceil(fit.width) + 20), height: max(264, ceil(fit.height) + 20))
            controller.view = NSView(frame: NSRect(origin: .zero, size: size))
            controller.view.addSubview(orbit)
            orbit.pin(to: controller.view, insets: .init(top: 10, left: 10, bottom: 10, right: 10))
            orbitPopover.contentViewController = controller
            orbitPopover.contentSize = size
            orbitPopover.behavior = .transient
            orbitConsole = orbit
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            scroll.topAnchor.constraint(equalTo: installPins(in: panel, below: chatTop), constant: NoraUI.Space.small),
            scroll.bottomAnchor.constraint(equalTo: material.topAnchor, constant: -NoraUI.Space.small),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            material.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            material.leadingAnchor.constraint(greaterThanOrEqualTo: panel.leadingAnchor, constant: 18),
            material.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -18),
            composerWidth,
        ])
        if modern {
            material.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -NoraUI.Space.control).isActive = true
        } else {
            let footer = NSStackView.horizontal(spacing: 8)
            footer.addArrangedSubview(makePillButton("Жесты", symbol: "hand.raised", style: .ghost,
                                                    height: 28,
                                                    target: self, action: #selector(openGestures)))
            footer.addArrangedSubview(makePillButton("Цвет сообщений", symbol: "paintpalette", style: .ghost,
                                                    height: 28,
                                                    target: self, action: #selector(showChatColors(_:))))
            let footerSpacer = NSView()
            footerSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
            footer.addArrangedSubview(footerSpacer)
            footer.addArrangedSubview(makePillButton("Голос",
                                                    symbol: "mic.fill", height: 28,
                                                    target: self, action: #selector(showVoiceControls(_:))))
            panel.addSubview(footer)
            NSLayoutConstraint.activate([
                material.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
                footer.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
                footer.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
                footer.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
            ])
        }
        return dropTarget
    }

    // MARK: Режим «Чат / Задача»

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        UserDefaults.standard.set(sender.selectedSegment == 1, forKey: "nora_govorilka_task_mode")
        conversationMode.stringValue = taskMode ? "Действия" : "Чат"
    }

    private var taskMode: Bool { UserDefaults.standard.bool(forKey: "nora_govorilka_task_mode") }

    // MARK: Цвет сообщений

    @objc private func showChatColors(_ sender: NSButton) {
        chatColorsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func chatColorsMenu() -> NSMenu {
        let menu = NSMenu()
        for (mine, title) in [(true, "Мои сообщения"), (false, "Сообщения Норы")] {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let current = ChatColors.storedHex(mine: mine)
            for preset in ChatColors.presets {
                let item = NSMenuItem(title: preset.title, action: #selector(pickChatColor(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [mine ? "mine" : "nora", preset.hex]
                item.state = current == preset.hex ? .on : .off
                item.image = ChatColors.swatch(ChatColors.color(hex: preset.hex))
                sub.addItem(item)
            }
            sub.addItem(.separator())
            let custom = NSMenuItem(title: "Свой цвет…", action: #selector(customChatColor(_:)), keyEquivalent: "")
            custom.target = self
            custom.representedObject = mine ? "mine" : "nora"
            sub.addItem(custom)
            let reset = NSMenuItem(title: "По умолчанию", action: #selector(pickChatColor(_:)), keyEquivalent: "")
            reset.target = self
            reset.representedObject = [mine ? "mine" : "nora", ""]
            reset.state = current == nil ? .on : .off
            sub.addItem(reset)
            parent.submenu = sub
            menu.addItem(parent)
        }
        // Значок Норы у её сообщений: из набора или своя картинка.
        let badge = NSMenuItem(title: "Значок Норы", action: nil, keyEquivalent: "")
        let badges = NSMenu()
        for option in ChatColors.badges {
            let item = NSMenuItem(title: option.title, action: #selector(pickBadge(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.symbol
            item.image = NSImage(compatSymbol: option.symbol, accessibilityDescription: nil)
            item.state = ChatColors.badgeKey == option.symbol ? .on : .off
            badges.addItem(item)
        }
        badges.addItem(.separator())
        let picture = NSMenuItem(title: "Своя картинка…", action: #selector(pickBadgePicture), keyEquivalent: "")
        picture.target = self
        picture.state = ChatColors.badgeKey.hasPrefix("file:") ? .on : .off
        badges.addItem(picture)
        badge.submenu = badges
        menu.addItem(.separator())
        menu.addItem(badge)
        return menu
    }

    @objc private func pickBadge(_ sender: NSMenuItem) {
        guard let symbol = sender.representedObject as? String else { return }
        ChatColors.badgeKey = symbol
        repaintChat()
    }

    @objc private func pickBadgePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Картинка для значка Норы в разговоре"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        if ChatColors.setBadgePicture(file) { repaintChat() } else { Monitor.shared.toast("Это не похоже на картинку") }
    }

    @objc private func pickChatColor(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        ChatColors.store(pair[1].isEmpty ? nil : pair[1], mine: pair[0] == "mine")
        repaintChat()
    }

    /// Палитра macOS: цвет меняется сразу, пока его выбирают.
    @objc private func customChatColor(_ sender: NSMenuItem) {
        let mine = (sender.representedObject as? String) == "mine"
        colorTargetMine = mine
        let panel = NSColorPanel.shared
        // Начальная установка цвета не должна отправлять действие предыдущему получателю.
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.color = ChatColors.fill(mine: mine)
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.makeKeyAndOrderFront(nil)
    }

    private var colorTargetMine = true
    private var colorRepaint: DispatchWorkItem?

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        guard let color = sender.color.usingColorSpace(.sRGB) else { return }
        let hex = ChatColors.hex(color)
        guard hex != ChatColors.storedHex(mine: colorTargetMine) else { return }
        ChatColors.store(hex, mine: colorTargetMine)
        // Пока движется ползунок палитры, не перечитываем все вложения на каждом событии.
        colorRepaint?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.repaintChat() }
        colorRepaint = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
    }

    private func repaintChat() {
        colorRepaint?.cancel()
        colorRepaint = nil
        let monitor = Monitor.shared
        let origin = chatScroll?.contentView.bounds.origin
        // Оформление затрагивает все реплики, но не меняет историю и позицию чтения.
        rebuildChat(monitor.voiceHistory, monitor: monitor)
        guard let scroll = chatScroll, let origin else { return }
        scroll.documentView?.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Модель ИИ

    private let modelButton = NSButton(title: "", target: nil, action: nil)
    private var sendButton: NSButton?

    private func updateSendButton() {
        let running = Monitor.shared.agentRunning
        let ready = !Monitor.shared.isComposerDictating
            && (running || !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty)
        guard let sendButton else { return }
        let title = running ? "Остановить" : "Отправить"
        if sendButton.toolTip != title {
            if let sendButton = sendButton as? PistachioButton { sendButton.glyph = running ? "stop.fill" : "ArrowUp" }
            else { sendButton.image = NSImage(compatSymbol: running ? "stop.fill" : "arrow.up", accessibilityDescription: nil) }
            sendButton.toolTip = title
            sendButton.setAccessibilityLabel(title)
        }
        sendButton.isEnabled = ready
        let opacity: CGFloat = ready || pistachio ? 1 : NSColor.disabledControlTextColor.alphaComponent
        guard sendButton.alphaValue != opacity else { return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = DesignSystem.duration
            sendButton.animator().alphaValue = opacity
        }
    }

    /// Короткая подпись модели: «gemini-3.8-flash», «Claude …».
    private var draftProvider: AIProvider {
        guard let model = drafts[draftID].model else { return AIProviders.current }
        return AIProviders.saved.first { provider in
            if let slot = model.slot { return slot == provider.slot }
            return provider.slot == nil && model.provider == provider.id && model.name == provider.model
        } ?? AIProviders.current
    }

    private func updateModelButton() {
        let current = draftProvider
        let ready = AIProviders.isReady(current)
        let name = current.modelDisplayName
        let title = ready ? (name.split(separator: "/").last.map(String.init) ?? name) : "Подключить ИИ"
        let paddedTitle = " " + title + " "
        historyModel.stringValue = ready ? title : "ИИ не подключён"
        guard modelButton.title != paddedTitle else { return }
        modelButton.title = paddedTitle
        modelButton.setAccessibilityLabel(title)
        modelButton.toolTip = ready ? "Выбрать модель ИИ" : "Открыть инструкцию по подключению ИИ"
    }

    @objc private func showModels(_ sender: NSButton) {
        let providers = AIProviders.saved
        guard AIProviders.isReady(draftProvider) || providers.contains(where: AIProviders.isReady) else {
            openAIGuide()
            return
        }
        let menu = NSMenu()
        let current = draftProvider
        for (index, provider) in providers.enumerated() {
            let item = NSMenuItem(title: AIProviders.listTitle(provider), action: #selector(pickModel(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = provider == current ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let add = NSMenuItem(title: "Добавить модель…", action: #selector(addModel), keyEquivalent: "")
        add.target = self
        menu.addItem(add)
        // Удалить любую модель из списка. Последнюю не удаляем: без модели помощник не работает.
        let saved = AIProviders.saved
        let remove = NSMenuItem(title: "Удалить модель", action: nil, keyEquivalent: "")
        remove.image = NSImage(compatSymbol: "trash", accessibilityDescription: nil)
        let removeMenu = NSMenu()
        for (index, provider) in saved.enumerated() {
            let item = NSMenuItem(title: AIProviders.listTitle(provider), action: #selector(removeModel(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.isEnabled = saved.count > 1
            removeMenu.addItem(item)
        }
        if saved.count <= 1 {
            removeMenu.addItem(.separator())
            let note = NSMenuItem(title: "Последнюю модель удалить нельзя", action: nil, keyEquivalent: "")
            note.isEnabled = false
            removeMenu.addItem(note)
        }
        removeMenu.autoenablesItems = false
        remove.submenu = removeMenu
        menu.addItem(remove)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func removeModel(_ sender: NSMenuItem) {
        let saved = AIProviders.saved
        guard saved.indices.contains(sender.tag), saved.count > 1 else { return }
        let provider = saved[sender.tag]
        let alert = NSAlert()
        alert.messageText = "Удалить модель?"
        alert.informativeText = "«\(AIProviders.listTitle(provider))» и её ключ уберутся из списка. Модель можно добавить снова."
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AIProviders.remove(provider)
        updateModelButton()
        Monitor.shared.toast("Модель удалена. Сейчас работает \(AIProviders.listTitle(AIProviders.current))")
    }

    @objc private func pickModel(_ sender: NSMenuItem) {
        let saved = AIProviders.saved
        guard saved.indices.contains(sender.tag) else { return }
        let provider = saved[sender.tag]
        saveProvider(provider, for: draftID)
        updateModelButton()
        Monitor.shared.toast(AIProviders.isReady(provider)
            ? "Модель чата: " + AIProviders.listTitle(provider)
            : "Модель выбрана. Добавьте ключ, чтобы отправить сообщение.")
    }

    private static func modelReference(for provider: AIProvider) -> ChatDrafts.Model {
        .init(provider: provider.id, name: provider.model, slot: provider.slot)
    }

    private func saveProvider(_ provider: AIProvider, for id: String) {
        drafts.update(id) { $0.model = Self.modelReference(for: provider) }
    }

    @objc private func addModel() {
        let id = draftID
        let previous = AIProviders.current
        AIProviders.showSettings(adding: true) { [weak self] in
            guard let self else { return }
            let current = AIProviders.current
            if current != previous { self.saveProvider(current, for: id) }
            self.updateModelButton()
        }
    }

    // MARK: Отрисовка

    override func refresh(_ monitor: Monitor) {
        super.refresh(monitor)
        orbitConsole?.refresh(monitor)
        if stopSpeechButton?.isHidden == monitor.canInterruptSpeech {
            stopSpeechButton?.isHidden = !monitor.canInterruptSpeech
            stopSpeechButton?.superview?.needsLayout = true
        }
        for timer in chatTimers { timer.refresh(monitor) }
        // Фоновое слушание — спокойный вид: Нора ждёт своё имя, а не записывает разговор.
        let background = monitor.wakeMode && monitor.isListening && !monitor.conversationMode
        let active = monitor.isListening && !background
        if background {
            statusTitle.stringValue = "Скажите «Нора, …»"
            statusNote.stringValue = monitor.voiceStatus.capitalizedSentence
        } else {
            statusTitle.stringValue = active ? "Слушаю…" : (monitor.conversationMode ? "Разговор включён" : "Нажмите и говорите")
            statusNote.stringValue = active
                ? (monitor.inputLevel > 0.02 ? "Микрофон слышит, говорите спокойно" : "Тишина на входе: проверьте микрофон")
                : monitor.voiceStatus.capitalizedSentence
        }
        let status = monitor.isSpeaking ? "Нора отвечает"
            : (monitor.conversationMode ? "Разговор включён · " + monitor.voiceStatus : monitor.voiceStatus.capitalizedSentence)
        let previousStatus = inlineStatus.stringValue
        Localizer.shared.setText(modern && active ? "Слушаю…" : status, on: inlineStatus)
        if window?.isKeyWindow == true, inlineStatus.stringValue != previousStatus {
            NSAccessibility.post(element: inlineStatus, notification: .valueChanged)
        }
        levelBar.isHidden = !active
        levelBar.ratio = active ? monitor.inputLevel : 0
        heardLive.stringValue = active && !monitor.heardText.isEmpty ? "«\(monitor.heardText)»" : ""
        heardLive.isHidden = heardLive.stringValue.isEmpty
        if modern {
            let transcribing = active || monitor.isFinalizingSpeech
            let transcript = transcribing ? monitor.heardText : ""
            liveTranscript.stringValue = transcript.isEmpty ? "" : "«\(transcript)»"
            liveTranscript.isHidden = transcript.isEmpty
        }
        updateComposerMicrophone(monitor)
        // Разрешения спрашиваются у системы (~30 мс) — для подсказки хватит раза в 15 секунд.
        if Date().timeIntervalSince(accessCheckedAt) > 15 {
            accessCheckedAt = Date()
            accessLabel.stringValue = "Микрофон: " + monitor.micInputName
            accessLabel.toolTip = monitor.speechAccessText + " · " + monitor.micAccessText
        }

        let tint = active ? Theme.bad : (background ? Theme.good : ConversationStyle.accent)
        refreshAssistantStateBanner(monitor)
        let voiceHint = StudioVoicePanel.voiceHint(monitor)
        if micButton?.toolTip != voiceHint {
            micButton?.toolTip = voiceHint
            micButton?.setAccessibilityLabel(voiceHint)
        }
        micButton?.layer?.backgroundColor = tint.cgColor
        micButton?.contentTintColor = Theme.luminance(tint) > 0.179 ? .black : .white
        micButton?.image = NSImage(compatSymbol: active ? "stop.fill" : (background ? "ear" : "mic.fill"),
                                   accessibilityDescription: nil)
        // Ореол только пока Нора слушает: он показывает громкость голоса. В покое — просто кнопка.
        micHalo.layer?.backgroundColor = active ? tint.withAlphaComponent(0.10 + 0.25 * monitor.inputLevel).cgColor
                                                : NSColor.clear.cgColor

        if monitor.voiceHistoryRevision != renderedHistoryRevision,
           !updatePendingReply(monitor) {
            renderChat(monitor)
        }
        let ready = monitor.hasClaudeKey
        updateAgentCard(monitor, ready: ready)
        if confirmPopup.indexOfSelectedItem != monitor.agentConfirmMode.rawValue {
            confirmPopup.selectItem(at: monitor.agentConfirmMode.rawValue)
        }
        updateModelButton()
        updateSendButton()
    }

    private func chatStamp(_ exchange: Monitor.VoiceExchange, monitor: Monitor) -> ChatStreamStamp {
        ChatStreamStamp(revision: monitor.voiceHistoryRevision, count: monitor.voiceHistory.count,
                        exchangeID: exchange.id, steps: exchange.steps)
    }

    private func isNearChatBottom() -> Bool {
        guard let scroll = chatScroll, let document = scroll.documentView else { return true }
        return document.frame.height - scroll.contentView.bounds.maxY <= 32
    }

    private func updatePendingReply(_ monitor: Monitor) -> Bool {
        guard let exchange = monitor.voiceHistory.last, exchange.pending, exchange.chatError == nil,
              !exchange.canRetryChat, !exchange.reply.isEmpty, var pending = pendingReplyView,
              pending.label.stringValue != exchange.reply else { return false }
        let stamp = chatStamp(exchange, monitor: monitor)
        guard pending.stamp.canUpdate(with: stamp) else { return false }
        let follow = isNearChatBottom()
        let attributes = pending.label.attributedStringValue.attributes(at: 0, effectiveRange: nil)
        pending.label.attributedStringValue = NSAttributedString(string: exchange.reply, attributes: attributes)
        pending.bubble.needsLayout = true
        pending.row.needsLayout = true
        chat.needsLayout = true
        pending.stamp = stamp
        pendingReplyView = pending
        renderedHistoryRevision = stamp.revision
        if follow { scrollChatBottom(after: 0, revision: stamp.revision) }
        return true
    }

    private func scrollChatBottom(after delay: TimeInterval, revision: Int) {
        let origin = chatScroll?.contentView.bounds.origin.y
        let request = chatScrollRequest
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.chatScrollRequest == request,
                  self.renderedHistoryRevision == revision, let scroll = self.chatScroll,
                  let document = scroll.documentView, let origin,
                  abs(scroll.contentView.bounds.origin.y - origin) < 1 else { return }
            document.layoutSubtreeIfNeeded()
            let bottom = max(0, document.frame.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    // Верхняя граница длины строки масштабируется вместе со шрифтом.
    private static let messageInset: CGFloat = 14
    private static var readableTextWidth: CGFloat { Theme.text(14).pointSize * 48 }

    private func bubbleTextWidth(_ text: String, font override: NSFont? = nil) -> CGFloat {
        let font = override ?? (pistachio ? Pistachio.font(16) : Theme.text(14))
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        return min(Self.readableTextWidth, ceil(width) + 4)
    }

    private func renderChat(_ monitor: Monitor) {
        let history = monitor.voiceHistory
        let follow = pendingReplyView?.stamp.exchangeID != history.last?.id || isNearChatBottom()
        renderedHistoryRevision = monitor.voiceHistoryRevision
        updatePins(history)
        renderBubbles(history, monitor: monitor)
        refreshAssistantStateBanner(monitor)
        refreshMemorySummaryCard(monitor)
        // Разговор уходит в архив сайдбара (в демо-режиме — нет).
        if !history.isEmpty, !Monitor.isDemo, !history.contains(where: \.pending) { syncArchive(monitor) }
        if follow { scrollChatBottom(after: 0, revision: monitor.voiceHistoryRevision) }
        if chatRenderClock() != nil, Monitor.isDemo { runChatRenderCheck(monitor) }
    }

    private func renderBubbles(_ history: [Monitor.VoiceExchange], monitor: Monitor) {
        let ids = history.map(\.id)
        // Ленту целиком собираем только когда показанное разошлось с историей
        // (загрузка чата, повтор). Иначе дописываем новые реплики, а последний
        // ответ правим на месте.
        // Пустой префикс совпадает с любой историей, но на экране ещё стартовые подсказки.
        let sameFileCards = !pistachio || resultIDs.isEmpty ||
            resultIDs == history.prefix(renderedExchangeIDs.count).filter { !$0.fileResults.isEmpty }.map(\.id)
        let continues = !fullChatRebuildForced && !renderedExchangeIDs.isEmpty && sameFileCards
            && ids.starts(with: renderedExchangeIDs)
        if !continues {
            let started = chatRenderClock()
            rebuildChat(history, monitor: monitor)
            reportChatRender("пересборка", rows: ids.count, started: started)
        } else if renderedExchangeIDs.count < ids.count {
            let added = history.count - renderedExchangeIDs.count
            let started = chatRenderClock()
            for exchange in history[renderedExchangeIDs.count...] { appendBubbles(exchange, monitor: monitor) }
            renderedExchangeIDs = ids
            reportChatRender("дописывание", rows: added, started: started)
        } else {
            let started = chatRenderClock()
            if updateLastReply(history[history.count - 1], monitor: monitor) {
                reportChatRender("обновление ответа", rows: 1, started: started)
            } else {
                rebuildChat(history, monitor: monitor)
                reportChatRender("пересборка", rows: ids.count, started: started)
            }
        }
    }

    /// Служебно: NORA_CHAT_RENDER_CHECK=1 — после первой отрисовки дописывает реплику
    /// и меняет её ответ, чтобы видеть цену потока на большой ленте.
    private func runChatRenderCheck(_ monitor: Monitor) {
        chatRenderCheckStage += 1
        switch chatRenderCheckStage {
        case 1:
            monitor.appendDemoExchange()
            refresh(monitor)
        case 2:
            monitor.editLastDemoReply()
            refresh(monitor)
        default:
            break
        }
    }

    private func rebuildChat(_ history: [Monitor.VoiceExchange], monitor: Monitor) {
        pendingReplyView = nil
        lastReplyBubble = nil
        renderedExchangeIDs = []
        messageBubbles.removeAll(keepingCapacity: true)
        resultIDs.removeAll(keepingCapacity: true)
        chatTimers.removeAll(keepingCapacity: true)
        chat.removeAllArrangedSubviews()
        guard !history.isEmpty else {
            let empty: NSView
            if modern {
                let starter = AssistantStarterActions(glassEnabled: !Glass.prefersSolid) { [weak self] suggestion in
                    self?.insertExample(suggestion)
                }
                empty = NSHostingView(rootView: starter)
                empty.translatesAutoresizingMaskIntoConstraints = false
            } else {
                let content = NSStackView.vertical(spacing: NoraUI.Space.medium, alignment: .centerX)
                content.edgeInsets = NSEdgeInsets(top: NoraUI.Space.page, left: 0, bottom: 0, right: 0)
                content.addArrangedSubview(makeLabel("Чем займёмся?", font: DesignSystem.Text.title.font,
                                                      align: .center))
                let examples = NSStackView.horizontal(spacing: NoraUI.Space.small)
                for suggestion in AssistantSuggestion.allCases {
                    let example = makePillButton(suggestion.title, symbol: suggestion.symbol,
                                                 height: DesignSystem.ControlSize.regular.rawValue,
                                                 target: self, action: #selector(insertCommandFromButton(_:)))
                    example.identifier = NSUserInterfaceItemIdentifier(suggestion.rawValue)
                    example.toolTip = suggestion.command
                    examples.addArrangedSubview(example)
                }
                content.addArrangedSubview(examples)
                empty = content
            }
            chat.addArrangedSubview(empty)
            return
        }
        if pistachio, let initial = history.first { addChatDate(initial.date) }
        for exchange in history { appendBubbles(exchange, monitor: monitor) }
        renderedExchangeIDs = history.map(\.id)
    }

    /// Дописать пузыри одной реплики в конец ленты.
    private func appendBubbles(_ exchange: Monitor.VoiceExchange, monitor: Monitor) {
        let mine = addBubble(exchange.said, mine: true, time: chatClock.string(from: exchange.date),
                             files: exchange.attachments)
        let reply = exchange.pending && exchange.reply.isEmpty ? "Думаю…" : exchange.reply
        let view = addBubble(reply, mine: false, time: nil, steps: exchange.steps,
                             error: exchange.chatError, retry: exchange.canRetryChat ? exchange.id : nil)
        if pistachio { addResults(exchange, to: view.bubble) }
        mine.bubble.addArrangedSubview(messageControls(exchange, mine: true, label: mine.label))
        view.bubble.addArrangedSubview(messageControls(exchange, mine: false, label: view.label))
        messageBubbles.append((mine.bubble, view.bubble))
        lastReplyBubble = ReplyBubble(exchangeID: exchange.id, bubble: view.bubble, row: view.row,
                                      label: view.label, steps: exchange.steps, stepLabels: view.stepLabels)
        pendingReplyView = exchange.pending && exchange.id == monitor.voiceHistory.last?.id
            ? PendingReplyView(stamp: chatStamp(exchange, monitor: monitor), bubble: view.bubble,
                               row: view.row, label: view.label)
            : nil
    }

    /// Обновить последний ответ на месте. false — проще собрать ленту заново.
    private func updateLastReply(_ exchange: Monitor.VoiceExchange, monitor: Monitor) -> Bool {
        guard var shown = lastReplyBubble, shown.exchangeID == exchange.id else { return false }
        if pistachio && !exchange.fileResults.isEmpty && !resultIDs.contains(exchange.id) { return false }
        // Ошибка и кнопка «Повторить» вставляют в пузырь новые виды.
        guard exchange.chatError == nil, !exchange.canRetryChat else { return false }
        let reply = exchange.pending && exchange.reply.isEmpty ? "Думаю…" : exchange.reply
        if shown.label.stringValue != reply {
            guard shown.label.attributedStringValue.length > 0 else { return false }
            let attributes = shown.label.attributedStringValue.attributes(at: 0, effectiveRange: nil)
            shown.label.attributedStringValue = NSAttributedString(string: reply, attributes: attributes)
            shown.bubble.needsLayout = true
            shown.row.needsLayout = true
            chat.needsLayout = true
        }
        if shown.steps != exchange.steps {
            shown.stepLabels.forEach { shown.bubble.removeArrangedSubview($0) }
            shown.steps = exchange.steps
            shown.stepLabels = exchange.steps.suffix(8).map { step in
                let line = makeStepLabel(step)
                shown.bubble.addArrangedSubview(line)
                return line
            }
            shown.row.needsLayout = true
            chat.needsLayout = true
        }
        lastReplyBubble = shown
        pendingReplyView = exchange.pending
            ? PendingReplyView(stamp: chatStamp(exchange, monitor: monitor), bubble: shown.bubble,
                               row: shown.row, label: shown.label)
            : nil
        return true
    }

    /// Замер отрисовки ленты: NORA_CHAT_RENDER_CHECK=1 печатает длительность.
    private func chatRenderClock() -> CFTimeInterval? {
        ProcessInfo.processInfo.environment["NORA_CHAT_RENDER_CHECK"] == "1" ? CFAbsoluteTimeGetCurrent() : nil
    }

    private func reportChatRender(_ kind: String, rows: Int, started: CFTimeInterval?) {
        guard let started else { return }
        let ms = (CFAbsoluteTimeGetCurrent() - started) * 1000
        print("chat render: \(kind), \(rows) реплик, \(String(format: "%.1f", ms)) мс")
    }

    private func makeStepLabel(_ step: String) -> NSView {
        let fill = ChatColors.fill(mine: false)
        let ink = fill.alphaComponent >= 0.99 ? ChatColors.text(on: fill) : Theme.textMuted
        let line = makeLabel("• " + step, font: Theme.text(11.5), color: ink)
        line.lineBreakMode = .byTruncatingTail
        line.toolTip = step
        return line
    }

    /// Пузыри разговора. Текст текущего ответа можно обновить на месте.
    @discardableResult
    private func addBubble(_ text: String, mine: Bool, time: String?, steps: [String] = [],
                           files: [URL] = [], error: String? = nil, retry: UUID? = nil)
        -> (label: FlowLabel, bubble: ChatBubbleView, row: ChatRowView, stepLabels: [NSView]) {
        let bubble = ChatBubbleView(spacing: 3)
        bubble.wantsLayer = true
        bubble.layer?.cornerRadius = 18
        let custom = ChatColors.storedHex(mine: mine) != nil
        let fill = pistachio && mine && !custom ? Pistachio.bubble : ChatColors.fill(mine: mine)
        let ink = pistachio && !custom ? Pistachio.ink : ChatColors.text(on: fill)
        let inset: CGFloat = pistachio ? (mine || custom ? 18 : 0) : Self.messageInset
        if fill.alphaComponent > 0.02 { bubble.layer?.backgroundColor = fill.cgColor }
        let pad: CGFloat = pistachio ? (mine ? 12 : 4) : 9
        bubble.edgeInsets = NSEdgeInsets(top: pad, left: inset, bottom: pad, right: inset)
        if modern && !mine {
            let name = makeLabel("Нора", font: pistachio ? Pistachio.font(15, .semibold) : Theme.text(14, .semibold), color: ink)
            bubble.addArrangedSubview(name)
            if pistachio { bubble.setCustomSpacing(11, after: name) }
        }
        let label = makeFlowLabel(text, font: pistachio ? Pistachio.font(16) : Theme.text(14), color: ink)
        // Реплики можно выделить и скопировать (⌘C или правый щелчок → «Копировать»).
        label.isSelectable = true
        if mine || !text.isEmpty {
            bubble.addArrangedSubview(label)
        }
        // Прикреплённые файлы: картинка — миниатюрой, остальное — значком и именем.
        for url in files.prefix(6) {
            let file = ChatAttachment(url: url)
            if file.kind == .image, let picture = NSImage(contentsOf: url) {
                let thumb = NSImageView(image: picture)
                thumb.imageScaling = .scaleProportionallyUpOrDown
                thumb.wantsLayer = true
                thumb.layer?.cornerRadius = 10
                thumb.layer?.masksToBounds = true
                let ratio = picture.size.width > 0 ? picture.size.height / picture.size.width : 1
                bubble.addArrangedSubview(thumb, fixedSize: NSSize(width: 220, height: min(260, 220 * ratio)))
            } else {
                let line = NSStackView.horizontal(spacing: 6)
                line.addArrangedSubview(makeSymbol(file.symbol, size: 12, color: ink))
                let name = makeLabel(file.name, font: Theme.text(12.5, .medium), color: ink)
                name.lineBreakMode = .byTruncatingMiddle
                name.toolTip = file.name
                line.addArrangedSubview(name)
                bubble.addArrangedSubview(line)
            }
        }
        // Ход работы помощника: что он делал на Mac, по шагам.
        var stepLabels: [NSView] = []
        for step in steps.suffix(8) {
            let line = makeStepLabel(step)
            bubble.addArrangedSubview(line)
            stepLabels.append(line)
        }
        if let error {
            let font = Theme.text(12)
            let note = makeFlowLabel(error, font: font, color: fill.alphaComponent >= 0.99 ? ink : Theme.bad)
            bubble.addArrangedSubview(note)
        }
        if let retry {
            let button = makePillButton("Повторить", symbol: "arrow.clockwise", height: 24,
                                        target: self, action: #selector(retryTextChat(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(retry.uuidString)
            bubble.addArrangedSubview(button)
        }
        if let time, !pistachio {
            let color = fill.alphaComponent >= 0.99 ? ink : ink.withAlphaComponent(0.7)
            bubble.addArrangedSubview(makeLabel(time, font: Theme.text(10.5), color: color))
        }
        let badge: NSView?
        let badgeSize: CGFloat
        let rowSpacing: CGFloat
        if mine {
            badge = nil
            badgeSize = 0
            rowSpacing = 8
        } else if pistachio && UserDefaults.standard.object(forKey: "nora_chat_badge") == nil {
            badge = PistachioBadge(frame: .zero)
            badgeSize = 32
            rowSpacing = 12
        } else {
            badge = ChatColors.noraBadge(size: 26)
            badgeSize = 26
            rowSpacing = 8
        }
        let row = ChatRowView(mine: mine, alignTop: modern, spacing: rowSpacing, badge: badge, badgeSize: badgeSize,
                              bubble: bubble, readableMaxBubbleWidth: Self.readableTextWidth + 2 * inset,
                              maxBubbleMultiplier: mine ? 0.84 : 0.92,
                              maxBubbleConstant: mine ? -8 : -42)
        chat.addArrangedSubview(row)
        if pistachio && !mine { chat.setCustomSpacing(29, after: row) }
        return (label, bubble, row, stepLabels)
    }

    // MARK: Действия

    @objc private func openAIGuide() { DeviceScreen.open(.keys) }

    @objc private func insertCommandFromButton(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let suggestion = AssistantSuggestion(rawValue: raw) else { return }
        insertExample(suggestion)
    }

    @objc private func insertCommandFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let suggestion = AssistantSuggestion(rawValue: raw) else { return }
        insertExample(suggestion)
    }

    private func insertExample(_ suggestion: AssistantSuggestion) {
        guard !Monitor.shared.isComposerDictating else { return }
        let existing = field.stringValue
        guard existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || existing == suggestion.command else {
            window?.makeFirstResponder(field.editor)
            Monitor.shared.toast("В поле ввода уже есть черновик.")
            return
        }
        if let mode = composerModeControl, mode.selectedSegment != 0 {
            mode.selectedSegment = 0
            modeChanged(mode)
        }
        field.stringValue = suggestion.command
        composerDictation.reset()
        saveDraftText()
        updateSendButton()
        window?.makeFirstResponder(field.editor)
    }

    private func updateComposerMicrophone(_ monitor: Monitor) {
        guard let microphone = composerMicrophone else { return }
        let recording = monitor.isComposerDictating && monitor.isListening
        let title: String
        if recording {
            title = "Закончить диктовку"
        } else if monitor.isComposerDictating {
            title = "Подготовка черновика"
        } else {
            title = composerDictation.hasTranscript ? "Записать черновик заново" : "Диктовать черновик"
        }
        microphone.isEnabled = !monitor.isComposerDictating || recording
        guard microphone.toolTip != title else { return }
        microphone.toolTip = title
        microphone.setAccessibilityLabel(title)
        if let mic = microphone as? PistachioButton {
            mic.glyph = recording ? "stop.fill" : "Mic"
            mic.foreground = recording ? Theme.bad : Pistachio.ink
            return
        }
        microphone.image = NSImage(compatSymbol: recording ? "stop.fill" : "mic.fill", accessibilityDescription: nil)
        if modern {
            microphone.layer?.backgroundColor = (recording ? Theme.bad : Theme.accentFill).cgColor
            microphone.contentTintColor = recording ? (Theme.isLight ? .white : .black) : Theme.accentInk
        }
    }

    private func dictationReceiver() -> (String) -> Void {
        let id = draftID
        return { [weak self] transcript in
            guard let self, self.draftID == id else { return }
            self.field.stringValue = self.composerDictation.apply(transcript, to: self.field.stringValue)
            self.saveDraftText()
            self.drafts.flush()
            self.window?.makeFirstResponder(self.field.editor)
        }
    }

    @objc private func toggleComposerDictation() {
        let monitor = Monitor.shared
        if monitor.isComposerDictating {
            monitor.stopComposerDictation()
        } else {
            let reply = monitor.startComposerDictation(dictationReceiver())
            if !reply.isEmpty { monitor.toast(reply) }
            if monitor.isComposerDictating { window?.makeFirstResponder(field.editor) }
        }
        refresh(monitor)
    }

    /// В изолированном предпросмотре нет ключей ИИ. Проверяем путь от кнопки
    /// отправки до данных экранов, включая повторную отправку и смену чата.
    static func localCommandCheck() -> Bool {
        guard Monitor.isDemo else { return false }
        let monitor = Monitor.shared
        let screen = AssistantScreen()
        monitor.quietReplies = true
        monitor.clearVoiceHistory()
        screen.refresh(monitor)
        let starter = screen.chat.arrangedSubviews.first
        let modeKey = "nora_govorilka_task_mode"
        let mode = UserDefaults.standard.object(forKey: modeKey)
        defer { UserDefaults.standard.set(mode, forKey: modeKey) }
        func send(_ text: String) -> Bool {
            let count = monitor.voiceHistory.count
            screen.field.stringValue = text
            screen.send()
            return screen.field.stringValue.isEmpty && monitor.voiceHistory.count == count + 1
                && monitor.voiceHistory.last?.said == text && !monitor.agentRunning
        }
        let count = monitor.alarms.count
        UserDefaults.standard.set(false, forKey: modeKey)
        let phrase = "Нора, поставь будильник во вкладке «Будильник» на 17.30."
        guard send(phrase), monitor.alarms.count == count + 1,
              let item = monitor.alarms.first(where: { !$0.id.hasPrefix("demo-") }),
              item.enabled, !item.repeatDaily, item.time > Date(),
              Calendar.current.component(.hour, from: item.time) == 17,
              Calendar.current.component(.minute, from: item.time) == 30,
              monitor.voiceHistory.last?.reply.contains("17:30") == true,
              starter?.superview == nil, screen.messageBubbles.count == 1 else {
            print("FAIL: chat did not create and display the 17:30 alarm"); return false
        }
        UserDefaults.standard.set(true, forKey: modeKey)
        guard send("Поставь будильник на 17:30"), monitor.alarms.count == count + 1,
              monitor.voiceHistory.last?.reply.contains("уже") == true,
              send("Покажи будильники"), monitor.voiceHistory.last?.reply.contains("17:30") == true else {
            print("FAIL: action mode duplicated or lost the alarm"); return false
        }
        UserDefaults.standard.set(false, forKey: modeKey)
        guard send("Поставь будильник"), monitor.alarms.count == count + 1,
              send("завтра в 6:21"), monitor.alarms.count == count + 2,
              send("Поставь будильник на 25:90"), monitor.alarms.count == count + 2 else {
            print("FAIL: missing or invalid alarm time"); return false
        }
        let archived = monitor.voiceHistory
        monitor.loadVoiceHistory(archived)
        guard !monitor.handleTypedLocalCommand("14:12"),
              !monitor.handleTypedLocalCommand("Не ставь будильник на 07:25"),
              !monitor.handleTypedLocalCommand("Как поставить будильник на 22:30?"),
              monitor.alarms.count == count + 2 else {
            print("FAIL: stale or unintended alarm command"); return false
        }
        guard monitor.handleTranscript("Нора, разбуди меня в шесть сорок пять утра").contains("06:45"),
              monitor.alarms.count == count + 3, monitor.handlesLocally(phrase),
              monitor.handlesLocally("открой вкладку Будильник") else {
            print("FAIL: voice and screen commands"); return false
        }
        let timers = monitor.timers.count
        _ = monitor.answer(for: "расскажи про таймер")
        guard monitor.timers.count == timers, send("Нора, поставь таймер"),
              send("две минуты и пять секунд"), monitor.timers.count == timers + 1,
              monitor.timers.last?.total == 125, monitor.timers.last?.running == true,
              send("Создай заметку: Письмо в 17:30"), monitor.notes.first == "Письмо в 17:30",
              send("Добавь дело Сверить отчёт"), monitor.todos.contains(where: { $0.text == "Сверить отчёт" }),
              send("Добавь в покупки Сыр"), monitor.shopping.last?.name == "Сыр" else {
            print("FAIL: timers, notes, tasks or shopping list"); return false
        }
        guard monitor.chatIntent("Нора, открой музыку") == .openMusic(nil),
              monitor.chatIntent("Найди в Finder отчёт") == .finderSearch("отчет"),
              monitor.chatIntent("Включи музыку") == .musicPlay, monitor.chatIntent("продолжи") == nil,
              monitor.chatIntent("«включи музыку»") == nil, monitor.chatIntent("сделай скриншот") == nil,
              monitor.chatIntent("найди ошибку в тексте") == nil, monitor.chatIntent("Что такое музыка?") == nil else {
            print("FAIL: chat treated ordinary text as a command"); return false
        }
        print("PASS: Chat + Actions + voice → alarm 17:30, duplicate, list, clarification, chat isolation, timer, note, task, shopping")
        return true
    }

    static func composerDictationCheck() -> Bool {
        let screen = AssistantScreen()
        let monitor = Monitor.shared
        let revision = monitor.voiceHistoryRevision
        screen.field.stringValue = "Префикс пользователя"
        monitor.setComposerDictationForTesting(screen.dictationReceiver())
        screen.send()
        guard screen.field.stringValue == "Префикс пользователя", monitor.voiceHistoryRevision == revision else { return false }
        monitor.handleTranscript("Нора, сохрани напоминание")
        guard screen.field.stringValue == "Префикс пользователя\nНора, сохрани напоминание",
              monitor.voiceHistoryRevision == revision, !monitor.agentRunning else { return false }

        monitor.setComposerDictationForTesting(screen.dictationReceiver())
        monitor.handleTranscript("Новая фраза")
        guard screen.field.stringValue == "Префикс пользователя\nНовая фраза" else { return false }

        monitor.setComposerDictationForTesting(screen.dictationReceiver())
        guard screen.field.onCancel?() == true, !monitor.isComposerDictating else { return false }
        let other = ChatArchive.Entry(title: "Другой чат")
        let stale = screen.dictationReceiver()
        monitor.setComposerDictationForTesting(stale)
        screen.openChat(other)
        stale("Поздний результат")
        guard screen.field.stringValue.isEmpty, !monitor.isComposerDictating else { return false }

        screen.field.stringValue = "Черновик"
        screen.insertExample(.clock)
        guard screen.field.stringValue == "Черновик" else { return false }
        let historyCount = monitor.voiceHistory.count
        screen.field.stringValue = ""
        screen.insertExample(.clock)
        screen.send()
        return screen.field.stringValue.isEmpty && monitor.voiceHistory.count == historyCount + 1
            && monitor.voiceHistory.last?.reply.hasPrefix("Сейчас ") == true
    }

    @objc private func showStudioOrbit(_ sender: NSButton) {
        if orbitPopover.isShown {
            orbitPopover.performClose(nil)
        } else {
            orbitConsole?.refresh(Monitor.shared)
            orbitPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: sender.isFlipped ? .minY : .maxY)
        }
    }

    @objc private func openStudioOverview() { openStudioSection(0) }
    @objc private func openStudioTasks() { openStudioSection(14) }
    @objc private func openStudioNotes() { openStudioSection(2) }

    private func openStudioSection(_ id: Int) {
        orbitPopover.performClose(nil)
        NotificationCenter.default.post(name: .noraOpenScreen, object: id)
    }

    @objc private func startStudioTimer() {
        Monitor.shared.addTimer(title: "Таймер на 5 минут", seconds: 300)
    }

    @objc private func toggleListen() {
        let reply = Monitor.shared.toggleListening()
        if !reply.isEmpty { Monitor.shared.toast(reply) }
        refresh(Monitor.shared)
    }

    /// A dashboard request has no attachments. The current chat draft must
    /// survive, including a model override and any unsent files.
    func sendFromOverview(_ text: String) -> Bool {
        let monitor = Monitor.shared
        guard !text.isEmpty, !AppLock.shared.isLocked else { return false }
        guard !monitor.agentRunning, !monitor.isComposerDictating, monitor.conversation != .listening else {
            monitor.toast("Завершите текущий запрос или запись.")
            return false
        }
        if monitor.handleFileConversation(text) || monitor.handleTypedLocalCommand(text) { return true }
        let provider = draftProvider
        guard AIProviders.isReady(provider) else {
            monitor.toast("Подключите модель в разделе «Устройство». Текст остался на Обзоре.")
            return false
        }
        monitor.startTextChat(text, provider: provider)
        return true
    }

    @objc private func send() {
        let monitor = Monitor.shared
        guard !monitor.isComposerDictating else { return }
        if monitor.agentRunning {
            stopAgent()
            return
        }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !pending.isEmpty else { return }
        if pending.isEmpty, monitor.handleFileConversation(text) || monitor.handleTypedLocalCommand(text) {
            clearDraftContent()
            refresh(monitor)
            return
        }
        let provider = draftProvider
        guard AIProviders.isReady(provider) else {
            monitor.toast("Подключите ИИ в разделе «Устройство». Черновик остался в поле ввода.")
            return
        }
        let files = pending
        clearDraftContent()
        let request = text.isEmpty ? "Посмотри, что я прикрепил" : text
        if taskMode {
            monitor.startAgent(request, attachments: files, forceTools: true, provider: provider)
        } else {
            monitor.startTextChat(request, attachments: files, provider: provider)
        }
        refresh(monitor)
    }

    private func clearDraftContent() {
        composerDictation.reset()
        drafts.update(draftID) { entry in
            entry.text = ""
            entry.attachments.removeAll()
            entry.screenshots.removeAll()
        }
        field.stringValue = ""
        updateAttachments()
    }

    @objc private func retryTextChat(_ sender: NSButton) {
        let monitor = Monitor.shared
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw),
              let exchange = monitor.voiceHistory.first(where: { $0.id == id }),
              !monitor.agentRunning else { return }
        let provider = draftProvider
        guard AIProviders.isReady(provider) else {
            monitor.toast("Подключите ИИ в разделе «Устройство».")
            return
        }
        monitor.startTextChat(exchange.said, attachments: exchange.attachments.map(ChatAttachment.init), retrying: id, provider: provider)
        refresh(monitor)
    }

    // MARK: Вложения

    private let attachmentsRow = NSStackView.horizontal(spacing: 6)
    private var attachmentsHeight: NSLayoutConstraint?
    private weak var attachmentStrip: NSScrollView?
    private var captureProcess: Process?

    private func makeAttachmentScroll() -> NSScrollView {
        let scroll = ChatAttachmentInput.strip(for: attachmentsRow)
        let height = scroll.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true
        attachmentsHeight = height
        attachmentStrip = scroll
        return scroll
    }

    @objc private func showAttachmentMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, action) in [("Выбрать файлы…", #selector(attachFiles)), ("Снимок области экрана…", #selector(captureAttachment))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func captureAttachment() {
        guard captureProcess == nil else { return }
        guard pending.count < ChatAttachmentInput.maximum else {
            Monitor.shared.toast("Можно прикрепить до 10 файлов.")
            return
        }
        let id = draftID
        let model = Self.modelReference(for: draftProvider)
        let drafts = self.drafts
        let folder = ChatAttachmentInput.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("Снимок экрана.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-t", "png", file.path]
        process.terminationHandler = { [weak self] finished in
            let exists = FileManager.default.fileExists(atPath: file.path)
            DispatchQueue.main.async {
                self?.captureProcess = nil
                guard finished.terminationStatus == 0, exists, drafts.attach([file], to: id, screenshot: file, model: model) else {
                    try? FileManager.default.removeItem(at: folder)
                    return
                }
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try process.run()
            captureProcess = process
        } catch {
            try? FileManager.default.removeItem(at: folder)
            Monitor.shared.toast("Не удалось открыть инструмент снимков экрана.")
        }
    }

    @objc private func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Прикрепите фото, аудио, видео, PDF или текст, и Нора посмотрит"
        let id = draftID
        let model = Self.modelReference(for: draftProvider)
        let drafts = self.drafts
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            drafts.attach(panel.urls, to: id, model: model)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    /// Ждущие отправки файлы — плашками над строкой ввода, у каждой крестик.
    private func updateAttachments() {
        defer { updateSendButton() }
        attachmentsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let chips = pending.enumerated().map { index, file in
            let chip = makePillButton(file.name, symbol: file.symbol, height: 26, target: self,
                                      action: #selector(removeAttachment(_:)))
            chip.tag = index
            chip.toolTip = "Убрать «\(file.name)»"
            chip.setAccessibilityLabel(chip.toolTip)
            chip.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
            return chip
        }
        attachmentsHeight?.constant = chips.map { $0.intrinsicContentSize.height }.max() ?? 0
        attachmentStrip?.isHidden = chips.isEmpty
        for chip in chips { attachmentsRow.addArrangedSubview(chip) }
        if !chips.isEmpty { attachmentsRow.addArrangedSubview(NSView()) }
    }

    @objc private func removeAttachment(_ sender: NSButton) {
        let id = draftID
        let entry = drafts[id]
        guard entry.attachments.indices.contains(sender.tag) else { return }
        let url = entry.attachments[sender.tag]
        drafts.update(id) { draft in
            draft.attachments.remove(at: sender.tag)
            if !draft.attachments.contains(url), draft.screenshots.remove(url) != nil {
                ChatAttachmentInput.removeManaged(url)
            }
        }
        updateAttachments()
    }

    private func addAttachments(_ urls: [URL], imported: URL?) -> Bool {
        let available = ChatAttachmentInput.maximum - pending.count
        if urls.count > available { Monitor.shared.toast("Можно прикрепить до 10 файлов.") }
        return drafts.attach(urls, to: draftID, screenshot: imported, model: Self.modelReference(for: draftProvider))
    }

    @objc private func stopSpeechFromButton() {
        interruptSpeech()
    }

    @discardableResult
    private func interruptSpeech() -> Bool {
        let monitor = Monitor.shared
        guard monitor.interruptSpeech() else { return false }
        refresh(monitor)
        return true
    }

    @objc private func stopAgent() {
        Monitor.shared.cancelAgent()
        Monitor.shared.toast("Останавливаю…")
    }

    private func configureStateAndMemoryBanners() {
        stateBanner.translatesAutoresizingMaskIntoConstraints = false
        stateBanner.isHidden = true
        stateBanner.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .focusComposer:
                self.window?.makeFirstResponder(self.field)
            case .openKeys:
                AIProviders.showSettings(adding: true) { [weak self] in
                    if let self { self.refresh(Monitor.shared) }
                }
            case .retry:
                if let last = Monitor.shared.voiceHistory.last, last.canRetryChat {
                    Monitor.shared.startTextChat(
                        last.said,
                        attachments: last.attachments.map(ChatAttachment.init),
                        retrying: last.id,
                        provider: self.draftProvider
                    )
                } else {
                    self.refresh(Monitor.shared)
                }
            case .switchModel:
                AIProviders.showSettings { [weak self] in
                    if let self { self.refresh(Monitor.shared) }
                }
            case .stop:
                self.stopAgent()
            }
        }
        stateBanner.onSelectExample = { [weak self] example in
            guard let self else { return }
            self.field.stringValue = example
            self.window?.makeFirstResponder(self.field)
        }

        memorySummaryCard.translatesAutoresizingMaskIntoConstraints = false
        memorySummaryCard.isHidden = true
        memorySummaryCard.onApply = { [weak self] in
            guard let self, let current = self.activeMemoryProposal else { return }
            Monitor.shared.applyMemorySummary(current)
            Monitor.shared.toast("Факты добавлены в память")
            self.memorySummaryCard.isHidden = true
            self.activeMemoryProposal = nil
        }
        memorySummaryCard.onSnooze = { [weak self] in
            guard let self else { return }
            Monitor.shared.memorySummaryEngine.snooze(chatID: self.currentChatID ?? "current")
            self.memorySummaryCard.isHidden = true
            self.activeMemoryProposal = nil
        }
        memorySummaryCard.onDismiss = { [weak self] in
            guard let self else { return }
            Monitor.shared.memorySummaryEngine.dismiss(chatID: self.currentChatID ?? "current")
            self.memorySummaryCard.isHidden = true
            self.activeMemoryProposal = nil
        }
    }

    private func refreshAssistantStateBanner(_ monitor: Monitor) {
        if stateBanner.onAction == nil { configureStateAndMemoryBanners() }
        let lastExchange = monitor.voiceHistory.last
        let elapsed = lastExchange.map { Date().timeIntervalSince($0.date) } ?? 0
        let resolvedState = AssistantStateResolver.resolve(
            hasMessages: !monitor.voiceHistory.isEmpty,
            hasKey: Monitor.isDemo ? true : AIProviders.isReady(draftProvider),
            providerName: draftProvider.title,
            isWaiting: monitor.agentRunning || (lastExchange?.pending == true),
            elapsedSeconds: elapsed,
            lastFailure: nil,
            lastVerdict: nil,
            lastErrorText: lastExchange?.chatError
        )
        stateBanner.apply(resolvedState)
        guard !stateBanner.isHidden else { return }
        if stateBanner.superview !== chat {
            chat.insertArrangedSubview(stateBanner, at: 0, fullWidth: false)
        }
    }

    private func refreshMemorySummaryCard(_ monitor: Monitor) {
        if memorySummaryCard.onApply == nil { configureStateAndMemoryBanners() }
        guard !monitor.agentRunning, !monitor.voiceHistory.contains(where: \.pending) else {
            memorySummaryCard.isHidden = true
            return
        }
        let turns = monitor.voiceHistory.map { MemorySummaryTurn(said: $0.said, reply: $0.reply) }
        guard let proposal = monitor.proposeMemorySummaryIfNeeded(chatID: currentChatID ?? "current", turns: turns) else {
            memorySummaryCard.isHidden = true
            activeMemoryProposal = nil
            return
        }
        activeMemoryProposal = proposal
        memorySummaryCard.configure(with: proposal)
        memorySummaryCard.isHidden = false
        if memorySummaryCard.superview !== chat {
            chat.addArrangedSubview(memorySummaryCard, fullWidth: false)
        }
    }

    @objc private func confirmChanged() {
        Monitor.shared.agentConfirmMode = AgentConfirm(rawValue: confirmPopup.indexOfSelectedItem) ?? .risky
    }

    /// Кто разбирает просьбы: Claude, OpenAI, Gemini, локальная модель… и ключ к нему.
    @objc private func editKey() {
        let refresh = { [weak self] in
            self?.shownAgentState = ""
            self?.refresh(Monitor.shared)
        }
        // Есть ключ — сразу настройки (сменить модель или сервис); нет — просто вставить ключ.
        if Monitor.shared.hasClaudeKey {
            AIProviders.showSettings(completion: refresh)
        } else {
            KeyPaste.show(manual: { _ in AIProviders.showSettings(completion: refresh) }, done: refresh)
        }
    }

    /* Системные настройки открываем сразу на нужной панели: разрешение
       выдаётся в два клика, а не поиском по разделам. */
    @objc private func openGestures() {
        GesturesWindow.show()
    }

    @objc private func openVoiceGuide() { ShortcutSheetWindow.show(.voice) }

    @objc private func openVoicePicker() {
        VoicePickerWindow.show()
    }

    /// Разрешения в системных настройках: микрофон и распознавание речи.
    @objc private func openAccessMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, action) in [("Доступ к микрофону…", #selector(openMicSettings)),
                                ("Распознавание речи…", #selector(openSpeechSettings))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func openMicSettings() {
        openPane("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    @objc private func openSpeechSettings() {
        openPane("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    }

    private func openPane(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

extension AssistantScreen {
    /// Выполняется после снимка только на демо-экране. Не отправляет запросов и не меняет настройки.
    func conversationLayoutIssues(in host: NSView) -> [String] {
        guard Monitor.isDemo else { return [] }
        var issues: [String] = []
        let text = String(repeating: "Длинная строка для проверки переноса слов. ", count: 16)
        var sample = Monitor.VoiceExchange(said: text, reply: "Начало", date: Date())
        renderBubbles([], monitor: .shared)
        renderBubbles([sample], monitor: .shared)
        if chat.arrangedSubviews.count != (pistachio ? 3 : 2) { issues.append("Подсказки остались после первого сообщения") }
        sample.reply = text
        renderBubbles([sample], monitor: .shared)
        guard let pair = messageBubbles.first, let mine = pair.mine as? ChatBubbleView,
              let question = mine.arrangedSubviews.compactMap({ $0 as? FlowLabel }).first,
              let answer = lastReplyBubble?.label else { return ["Нет длинных реплик для проверки"] }

        field.stringValue = String(repeating: "Строка черновика\n", count: 15)
        let file = URL(fileURLWithPath: "/tmp/nora-layout-example.txt")
        guard drafts.attach([file], to: draftID), let strip = attachmentStrip,
              let chip = attachmentsRow.arrangedSubviews.first as? NSButton else { return ["Нет полосы вложений"] }

        for visible in [true, false] {
            setHistoryVisible(visible)
            host.layoutSubtreeIfNeeded()
            chatScroll?.documentView?.layoutSubtreeIfNeeded()
            let width = chat.bounds.width
            let minimum = min(Self.readableTextWidth, width * 0.75) - 2
            for label in [question, answer] {
                let frame = chat.convert(label.bounds, from: label)
                if frame.width <= 0 || frame.width < minimum || frame.minX < -1 || frame.maxX > width + 1 {
                    issues.append("Ширина сообщения \(Int(frame.width)) при ширине ленты \(Int(width))")
                }
            }
            if strip.isHidden || chip.frame.height < DesignSystem.workspaceTarget
                || strip.contentView.bounds.height + 1 < chip.frame.height {
                issues.append("Вложение не помещается в полосу")
            }
            if field.bounds.width < min(900, width - 24) {
                issues.append("Поле ввода не расширилось вместе с перепиской")
            }
            if field.bounds.height < 35 || field.bounds.height > 117 || bounds.height > host.bounds.height + 1 {
                issues.append("Поле ввода или экран не помещаются по высоте")
            }
            if (InterfaceLayout.active == .studio || pistachio) && chatViewportHeight < 239 {
                issues.append("С черновиком и вложением для переписки осталось \(Int(chatViewportHeight)) точек")
            }
        }
        if let orbitConsole {
            orbitPopover.contentViewController?.view.layoutSubtreeIfNeeded()
            let fit = orbitConsole.fittingSize
            if fit.width > orbitConsole.bounds.width + 1 || fit.height > orbitConsole.bounds.height + 1 {
                issues.append("Содержимое «Орбиты» не помещается в окно")
            }
        }
        return issues
    }
}

// MARK: - Строка разговора в сайдбаре

/// Кликабельная строка списка: название разговора и дата. Правый щелчок — удалить.
private final class ChatRow: InstrumentActionView {
    weak var deleteMenuTarget: AnyObject? { didSet { updateMenu() } }

    let chatID: String

    init(entry: ChatArchive.Entry, selected: Bool) {
        chatID = entry.id
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = selected ? Theme.veil(0.10).cgColor : NSColor.clear.cgColor

        let title = makeLabel(entry.title.isEmpty ? "Без названия" : entry.title, font: Theme.text(12.5, .medium))
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.toolTip = entry.title
        let preview = makeLabel(entry.exchanges.last?.said ?? "Разговор",
                                font: Theme.text(10.5), color: Theme.textMuted)
        preview.lineBreakMode = .byTruncatingTail
        preview.maximumNumberOfLines = 1
        let meta = makeLabel(Self.metaText(entry.date), font: Theme.text(10.5), color: Theme.textMuted)
        let column = NSStackView.vertical(spacing: 2, alignment: .leading)
        column.addArrangedSubview(title)
        column.addArrangedSubview(preview)
        column.addArrangedSubview(meta)
        addSubview(column)
        column.pin(to: self, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title.stringValue)
        setAccessibilityHelp(meta.stringValue)
        if selected { setAccessibilityValue("Выбрано") }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    private func updateMenu() {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Удалить", action: #selector(AssistantScreen.deleteChatAction(_:)), keyEquivalent: "")
        item.target = deleteMenuTarget
        item.representedObject = chatID
        menu.addItem(item)
        self.menu = menu
    }

    /// «14:32» для сегодняшних разговоров, «3 ноя» для остальных.
    private static func metaText(_ date: Date) -> String {
        let calendar = Calendar.current
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "ru_RU")
        if calendar.isDateInToday(date) {
            clock.dateFormat = "HH:mm"
            return clock.string(from: date)
        }
        clock.dateFormat = "d MMM"
        return clock.string(from: date)
    }
}

/// Круглая кнопка без системных полей: у обычной кнопки рамка выравнивания
/// меньше её настоящей рамки, и круг вытягивался в овал.
private final class RoundButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }
}

private extension String {
    /// «готова слушать» → «Готова слушать».
    var capitalizedSentence: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Цвета сообщений в разговоре

/// Свои цвета пузырей: мои сообщения и ответы Норы. Текст подбирается сам — светлый или тёмный.
enum ChatColors {
    static let presets: [(title: String, hex: String)] = [
        ("Терракота", "D97757"), ("Синий", "2F6FEB"), ("Голубой", "1E9BD7"), ("Бирюзовый", "14A39A"), ("Зелёный", "2E9E57"),
        ("Жёлтый", "E0A800"), ("Оранжевый", "E8742A"), ("Красный", "D9363E"), ("Розовый", "E0457B"),
        ("Графит", "3A3A3F"), ("Белый", "F2F2F2"),
    ]

    private static func key(_ mine: Bool) -> String {
        InterfaceLayout.active.appearanceKey(mine ? "nora_chat_color_mine" : "nora_chat_color_nora")
    }

    static func storedHex(mine: Bool) -> String? { UserDefaults.standard.string(forKey: key(mine)) }

    static func store(_ hex: String?, mine: Bool) {
        if let hex { UserDefaults.standard.set(hex, forKey: key(mine)) } else { UserDefaults.standard.removeObject(forKey: key(mine)) }
    }

    /// Цвет пузыря: свой или как было. По умолчанию в стиле Claude: мои — бежевая
    /// плашка, ответы Норы — без подложки, прямо на панели.
    static func fill(mine: Bool) -> NSColor {
        if let hex = storedHex(mine: mine) { return color(hex: hex) }
        return mine ? ConversationStyle.userBubble : NSColor.clear
    }

    /// Текст на пузыре: по яркости подложки — светлый или тёмный. Без подложки — обычный текст.
    static func text(on fill: NSColor) -> NSColor {
        guard fill.alphaComponent >= 0.99 else { return Theme.text }
        return Theme.luminance(fill) > 0.179 ? .black : .white
    }

    static func color(hex: String) -> NSColor {
        let value = UInt32(hex, radix: 16) ?? 0x2F6FEB
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "2F6FEB" }
        return String(format: "%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255),
                      Int(rgb.blueComponent * 255))
    }

    // MARK: Значок Норы

    static let badges: [(title: String, symbol: String)] = [
        ("Искры", "sparkles"), ("Улыбка", "face.smiling"), ("Сердце", "heart.fill"), ("Звезда", "star.fill"),
        ("Молния", "bolt.fill"), ("Луна", "moon.fill"), ("Лапка", "pawprint.fill"), ("Мозг", "brain.head.profile"),
        ("Облачко", "bubble.left.fill"), ("Корона", "crown.fill"), ("Огонь", "flame.fill"), ("Листик", "leaf.fill"),
    ]

    /// Символ из набора или «file:путь» своей картинки.
    static var badgeKey: String {
        get { UserDefaults.standard.string(forKey: "nora_chat_badge") ?? "sparkles" }
        set { UserDefaults.standard.set(newValue, forKey: "nora_chat_badge") }
    }

    static var badgeURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nora/chat-badge.png")
    }

    static func setBadgePicture(_ file: URL) -> Bool {
        guard let image = NSImage(contentsOf: file), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return false }
        try? FileManager.default.createDirectory(at: badgeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? png.write(to: badgeURL, options: .atomic)) != nil else { return false }
        badgeKey = "file:" + badgeURL.path
        return true
    }

    /// Кружок у сообщений Норы.
    static func noraBadge(size: CGFloat) -> NSView {
        if badgeKey.hasPrefix("file:"), let picture = NSImage(contentsOfFile: String(badgeKey.dropFirst(5))) {
            let view = NSImageView(image: picture)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.imageScaling = .scaleProportionallyUpOrDown
            view.wantsLayer = true
            view.layer?.cornerRadius = size / 2
            view.layer?.masksToBounds = true
            NSLayoutConstraint.activate([view.widthAnchor.constraint(equalToConstant: size),
                                         view.heightAnchor.constraint(equalToConstant: size)])
            return view
        }
        let symbol = badges.contains { $0.symbol == badgeKey } ? badgeKey : "sparkles"
        return makeRoundIcon(symbol, tint: ConversationStyle.accent, size: size)
    }

    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            NSColor(calibratedWhite: 0.5, alpha: 0.6).setStroke()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke()
            return true
        }
    }
}

private enum AssistantSuggestion: String, CaseIterable {
    case clock, timer, note

    var title: String {
        switch self {
        case .clock: "Который час"
        case .timer: "Таймер"
        case .note: "Заметка"
        }
    }

    var symbol: String {
        switch self {
        case .clock: "clock"
        case .timer: "timer"
        case .note: "note.text"
        }
    }

    var command: String {
        switch self {
        case .clock: "Который час"
        case .timer: "Таймер на 5 минут"
        case .note: "Запиши заметку "
        }
    }
}

private struct AssistantStarterActions: View {
    let glassEnabled: Bool
    let select: (AssistantSuggestion) -> Void

    var body: some View {
        VStack(spacing: NoraUI.Space.control) {
            Text("Чем займёмся?")
                .font(NoraUI.title)
                .accessibilityAddTraits(.isHeader)
            GlassToolbar {
                HStack(spacing: NoraUI.Space.small) {
                    ForEach(AssistantSuggestion.allCases, id: \.self) { suggestion in
                        ChipButton(title: suggestion.title, symbol: suggestion.symbol,
                                   help: suggestion.command.trimmingCharacters(in: .whitespaces)) {
                            select(suggestion)
                        }
                    }
                }
            }
        }
        .environment(\.noraGlassEnabled, glassEnabled)
        .padding(.vertical, NoraUI.Space.page)
        .frame(maxWidth: .infinity)
    }
}

private struct AssistantStarterActionsPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            starter.preferredColorScheme(.light).previewDisplayName("Ассистент — светлая")
            starter.preferredColorScheme(.dark).previewDisplayName("Ассистент — тёмная")
        }
    }

    private static let starter = AssistantStarterActions(glassEnabled: true) { _ in }
}

private extension AssistantScreen {
    func pistachioChatHeader() -> PistachioHeader {
        let history = PistachioButton("История", icon: "History", kind: .action) { [weak self] in self?.showHistory($0) }
        history.glyphColor = Pistachio.muted
        let more = PistachioButton("Действия чата", icon: "Ellipsis") { [weak self] in self?.showChatActions($0) }
        let add = PistachioButton("Новый чат", icon: "Plus", kind: .primary) { [weak self] _ in self?.startChatFromShortcut() }
        let stop = PistachioButton("Остановить озвучку", icon: "speaker.slash") { [weak self] _ in self?.stopSpeechFromButton() }
        stop.isHidden = true
        stopSpeechButton = stop
        return PistachioHeader("Ассистент", actions: [stop, history, more, add])
    }

    func buildPistachioChat(in panel: NSView, dropTarget: ChatAttachmentDropView) {
        chat.spacing = 18
        let (scroll, _) = makePanelScroll(chat, insets: .init(top: 25, left: 0, bottom: 12, right: 0))
        chatScroll = scroll
        let readingSpace = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240)
        readingSpace.priority = .defaultHigh
        readingSpace.isActive = true
        let composer = NSStackView.vertical(spacing: 10, alignment: .leading)
        composer.edgeInsets = NSEdgeInsets(top: 14, left: 12, bottom: 12, right: 12)
        composer.wantsLayer = true
        composer.layer?.cornerRadius = 22
        composer.layer?.cornerCurve = .continuous
        composer.layer?.borderColor = Pistachio.line.cgColor
        composer.layer?.borderWidth = 1
        composer.layer?.backgroundColor = Pistachio.surface.cgColor
        dropTarget.onTargeted = { [weak composer] active in
            composer?.layer?.borderColor = active ? Pistachio.green.cgColor : Pistachio.line.cgColor
            composer?.layer?.borderWidth = active ? 2 : 1
        }
        configureComposerActions()
        field.styleForPistachio()
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
        liveTranscript.isHidden = true
        let attachments = makeAttachmentScroll()
        for row in [liveTranscript, attachments, field] as [NSView] {
            composer.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: composer.widthAnchor, constant: -24).isActive = true
        }
        let bar = NSStackView.horizontal(spacing: 6)
        bar.alignment = .centerY
        let attach = PistachioButton("Добавить вложение", icon: "Paperclip") { [weak self] button in
            self?.showAttachmentMenu(button)
        }
        attach.foreground = Pistachio.muted
        let mode = makeModeSelector()
        mode.segmentStyle = .rounded
        mode.font = Pistachio.font(13)
        mode.selectedSegmentBezelColor = Pistachio.selection
        mode.widthAnchor.constraint(equalToConstant: 155).isActive = true
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let mic = PistachioButton("Диктовать черновик", icon: "Mic") { [weak self] _ in self?.toggleComposerDictation() }
        composerMicrophone = mic
        let send = PistachioButton("Отправить", icon: "ArrowUp", kind: .round) { [weak self] _ in self?.send() }
        send.glyphSize = 23
        sendButton = send
        for item in [attach, mode, gap, mic, send] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            if item is PistachioButton {
                item.widthAnchor.constraint(equalToConstant: 44).isActive = true
                item.heightAnchor.constraint(equalToConstant: 44).isActive = true
            }
            bar.addArrangedSubview(item)
        }
        composer.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalTo: composer.widthAnchor, constant: -24).isActive = true
        panel.addSubview(scroll)
        panel.addSubview(composer)
        let width = composer.widthAnchor.constraint(equalToConstant: 720)
        width.priority = .init(800)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: installPins(in: panel, below: panel.topAnchor)),
            scroll.widthAnchor.constraint(equalTo: composer.widthAnchor),
            scroll.centerXAnchor.constraint(equalTo: composer.centerXAnchor),
            scroll.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -12),
            composer.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            composer.leadingAnchor.constraint(greaterThanOrEqualTo: panel.leadingAnchor, constant: 24),
            composer.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -24),
            composer.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -32),
            width
        ])
        updateSendButton()
    }

    func addChatDate(_ value: Date) {
        let date = Calendar.current.isDateInToday(value) ? "Сегодня" : PistachioDate.day(value)
        let line = Pistachio.label(date + ", " + chatClock.string(from: value), 12, .regular, Pistachio.muted, alignment: .center)
        line.translatesAutoresizingMaskIntoConstraints = false
        chat.addArrangedSubview(line)
        chat.setCustomSpacing(24, after: line)
    }

    private func addResults(_ exchange: Monitor.VoiceExchange, to bubble: ChatBubbleView) {
        if let id = exchange.timerID {
            let time = PistachioChatTimer(id: id)
            chatTimers.append(time)
            bubble.addArrangedSubview(time)
        }
        guard !exchange.fileResults.isEmpty else { return }
        resultIDs.append(exchange.id)
        let card = NSStackView.vertical(spacing: 0, alignment: .leading)
        card.wantsLayer = true
        card.layer?.cornerRadius = 16
        card.layer?.backgroundColor = Pistachio.surface.cgColor
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Pistachio.line.cgColor
        for (i, result) in exchange.fileResults.enumerated() {
            let button = PistachioFileButton(result: result, last: i == exchange.fileResults.count - 1)
            card.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: card.widthAnchor).isActive = true
        }
        if let last = bubble.arrangedSubviews.last { bubble.setCustomSpacing(14, after: last) }
        bubble.addArrangedSubview(card)
        let preferred = card.widthAnchor.constraint(equalToConstant: 540)
        preferred.priority = .defaultHigh
        preferred.isActive = true
    }
}

extension AssistantScreen {
    static func pistachioPreviewCheck(file: URL) -> Bool {
        guard Monitor.isDemo, InterfaceLayout.active == .pistachio else { return false }
        let monitor = Monitor.shared
        let screen = AssistantScreen()
        screen.refresh(monitor)
        let draft = "Не отправлять этот текст"
        screen.field.stringValue = draft
        screen.saveDraftText()
        guard screen.drafts.attach([file], to: screen.draftID),
              case .finderSearch(let term) = monitor.chatIntent("Нора, найди последний макет в Finder"),
              PistachioFileRequest.query(term) == "макет" else { return false }
        let prior = monitor.voiceHistory.count
        guard screen.sendFromOverview("Нора, который час?") else { return false }
        screen.refresh(monitor)
        guard monitor.voiceHistory.count == prior + 1,
              let sent = monitor.voiceHistory.last, sent.attachments.isEmpty, sent.said == "Нора, который час?",
              !sent.reply.isEmpty, !sent.pending,
              screen.field.stringValue == draft, screen.drafts[screen.draftID].text == draft,
              screen.drafts[screen.draftID].attachments == [file] else { return false }
        let timerCount = screen.chatTimers.count
        guard screen.sendFromOverview("Поставь таймер на 25 минут") else { return false }
        screen.refresh(monitor)
        guard let timer = monitor.timers.last, monitor.voiceHistory.last?.timerID == timer.id,
              screen.chatTimers.count == timerCount + 1 else { return false }
        guard !screen.resultIDs.isEmpty else { return false }
        let history = monitor.voiceHistory
        monitor.clearLocalFileResults()
        screen.refresh(monitor)
        guard screen.resultIDs.isEmpty, screen.pending.count == 1, screen.field.stringValue == draft else { return false }
        monitor.loadVoiceHistory(history)
        return monitor.voiceHistory.allSatisfy { $0.fileResults.isEmpty && $0.timerID == nil }
    }
}
