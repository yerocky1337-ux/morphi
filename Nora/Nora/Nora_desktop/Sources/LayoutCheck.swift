import AppKit
import SwiftUI

private protocol SwiftUILayoutBoundary {}
extension NSHostingView: SwiftUILayoutBoundary {}

/// Служебная проверка раскладки без оконного сервера.
///
/// В окружении без подключения к WindowServer приложение не запускается,
/// поэтому снять экраны в PNG нельзя. Но дерево видов и ограничения
/// раскладываются и без окна: проверка собирает каждый экран в подложке
/// нужного размера, вызывает раскладку и печатает реальные рамки,
/// наложения соседних блоков, обрезанный текст и выход за границы.
///
/// Запуск: `NORA_LAYOUT_CHECK=1 "Nora Desktop.app/Contents/MacOS/NoraDesktop"`.
@MainActor
enum LayoutCheck {

    /// Размер области контента при окне 1200 точек.
    static let contentWidth = ProcessInfo.processInfo.environment["NORA_LAYOUT_WIDTH"].flatMap(Double.init)
        .map { CGFloat($0) } ?? (1200 - SidebarView.expandedWidth - 1)
    static let contentHeight = ProcessInfo.processInfo.environment["NORA_LAYOUT_HEIGHT"].flatMap(Double.init)
        .map { CGFloat($0) } ?? 775

    static func run() {
        // Тема для проверки: NORA_THEME=light|dark, по умолчанию тёмная.
        Theme.mode = Theme.Mode(rawValue: ProcessInfo.processInfo.environment["NORA_THEME"] ?? "") ?? .dark

        let appearance = NSAppearance(named: Theme.isLight ? .aqua : .darkAqua)
        if InterfaceLayout.active == .pistachio, Monitor.isDemo,
           let folder = ProcessInfo.processInfo.environment["NORA_PISTACHIO_GALLERY"] {
            gallery(in: folder, appearance: appearance)
            return
        }
        var problems = 0
        for (index, make) in NoraWindowController.screenMakers.enumerated() {
            let screen = make()
            let host = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
            host.translatesAutoresizingMaskIntoConstraints = false
            host.appearance = appearance

            /* Фон окна рисует AuroraBackgroundView, а он живёт вне экрана.
               Без него снимок получается на прозрачной (чёрной) основе, и
               цвета темы в картинке не читаются вовсе. */
            let background = AuroraBackgroundView()
            background.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(background)
            NSLayoutConstraint.activate([
                background.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                background.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                background.topAnchor.constraint(equalTo: host.topAnchor),
                background.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])

            let document = FlippedContainerView()
            let viewport = ScreenViewport(document: document)
            host.addSubview(viewport)
            viewport.pin(to: host)
            host.layoutSubtreeIfNeeded()
            viewport.syncDocumentWidth()
            document.addSubview(screen)
            screen.pin(to: document)
            host.layoutSubtreeIfNeeded()

            let name = String(describing: type(of: screen))
            let height = screen.fittingSize.height
            print("\n=== \(index): \(name) — содержимое \(Int(height)) при окне \(Int(contentHeight)) ===")
            printRows(screen)

            if InterfaceLayout.active == .studio, let assistant = screen as? AssistantScreen {
                let viewportHeight = Int(assistant.chatViewportHeight)
                print("   высота переписки: \(viewportHeight)")
                if viewportHeight < 240 {
                    print("   [чат] меньше 240 точек для переписки")
                    problems += 1
                }
            }
            problems += report(screen, depth: 0, maxDepth: 8)
            problems += overlaps(in: screen)
            if ProcessInfo.processInfo.environment["NORA_LAYOUT_TARGETS"] != nil {
                let smallTargets = reportTargets(in: screen)
                if InterfaceLayout.active.usesWorkspace { problems += smallTargets }
            }

            // Снимок экрана без окна: если система отдаёт битмап, получаем
            // настоящую картинку для проверки вида.
            if let pngDir = ProcessInfo.processInfo.environment["NORA_LAYOUT_PNG"] {
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        let path = pngDir + "/screen-\(index).png"
                        try? data.write(to: URL(fileURLWithPath: path))
                        print("   снимок: \(path) (\(data.count) байт, \(Int(contentWidth))×\(Int(contentHeight)))")
                    }
                }
            }

            // Проверяем длинные сообщения и черновик после снимка обычного экрана.
            if let assistant = screen as? AssistantScreen {
                let issues = assistant.conversationLayoutIssues(in: host)
                for issue in issues { print("   [чат] \(issue)") }
                problems += issues.count
            }
        }

        // Панель живёт вне экранов, поэтому проверяем её отдельно — и на
        // низком окне: именно там список разделов наезжал на футер.
        var iconWidthsByMode: [String: [CGFloat]] = [:]
        for height in [620.0, 775.0] {
            for compact in [false, true] {
                let sidebar = SidebarView(interfaceLayout: .active) { _ in }
                if compact { sidebar.setCompact(true) }
                let host = NSView(frame: NSRect(x: 0, y: 0, width: SidebarView.expandedWidth, height: height))
                host.translatesAutoresizingMaskIntoConstraints = false
                host.appearance = appearance
                host.addSubview(sidebar)
                let sideWidth: CGFloat = compact ? SidebarView.compactWidth : SidebarView.expandedWidth
                NSLayoutConstraint.activate([
                    sidebar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    sidebar.topAnchor.constraint(equalTo: host.topAnchor),
                    sidebar.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                    sidebar.widthAnchor.constraint(equalToConstant: sideWidth),
                ])
                host.layoutSubtreeIfNeeded()
                sidebar.layoutSubtreeIfNeeded()

                let widths = iconWidths(in: sidebar)
                iconWidthsByMode["\(Int(height))-\(compact)"] = widths
                print("\n=== сайдбар \(Int(sideWidth))×\(Int(height))"
                      + "\(compact ? " свёрнутый" : "") ===")
                print("   значки: " + widths.map { "\(Int($0))" }.joined(separator: " "))
                problems += report(sidebar, depth: 0, maxDepth: 8)
                problems += overlaps(in: sidebar)
                if compact { problems += centering(in: sidebar) }
            }
        }

        // Свёрнутый вид убирает только подпись: размер значка меняться не должен.
        for height in ["620", "775"] {
            if let full = iconWidthsByMode["\(height)-false"],
               let compact = iconWidthsByMode["\(height)-true"], full != compact {
                print("   [значок сжат] в свёрнутом сайдбаре ширины \(compact) вместо \(full)")
                problems += 1
            }
        }

        print("\nвсего замечаний: \(problems)")
    }

    private static func reportTargets(in view: NSView) -> Int {
        guard !view.isHiddenOrHasHiddenAncestor else { return 0 }
        // Внутренние кнопки NSSearchField (поиск и очистка) принадлежат системе.
        // Цель нажатия — само поле, а оно получает минимум 44 pt в новом виде.
        if isInsideSearchField(view) { return 0 }
        var issues = 0
        let actionable: Bool
        switch view {
        case let button as NSButton: actionable = button.isEnabled
        case let segments as NSSegmentedControl: actionable = segments.isEnabled
        case let instrument as InstrumentActionView: actionable = instrument.onTap != nil
        default: actionable = false
        }
        let size = view.bounds.size
        if actionable, min(size.width, size.height) < DesignSystem.minimumTarget {
            let label = view.accessibilityLabel() ?? (view as? NSButton)?.title ?? ""
            issues += 1
            print("   [цель нажатия] \(type(of: view)) \(Int(size.width))×\(Int(size.height)) «\(label.prefix(50))»")
        }
        if !(view is SwiftUILayoutBoundary) {
            for subview in view.subviews { issues += reportTargets(in: subview) }
        }
        return issues
    }

    private static func isInsideSearchField(_ view: NSView) -> Bool {
        var node = view.superview
        while let current = node {
            if current is NSSearchField { return true }
            node = current.superview
        }
        return false
    }

    /// В свёрнутой панели значок раздела стоит ровно по центру пункта (±1 pt).
    private static func centering(in sidebar: NSView) -> Int {
        var found = 0
        func walk(_ v: NSView) {
            if let item = v as? SidebarItemView, !item.isHiddenOrHasHiddenAncestor,
               let icon = item.iconForCheck, icon.frame.width > 0 {
                let mid = icon.convert(NSPoint(x: icon.bounds.midX, y: 0), to: item).x
                if abs(mid - item.bounds.midX) > 1 {
                    print("   [не по центру] значок «\(item.titleForCheck)»: \(Int(mid)) вместо \(Int(item.bounds.midX))")
                    found += 1
                }
            }
            for sub in v.subviews { walk(sub) }
        }
        walk(sidebar)
        return found
    }

    /// Крупные блоки экрана: по ним видно, ровные ли колонки и отступы.
    private static func printRows(_ screen: ScreenView) {
        guard let stack = screen.subviews.first else { return }
        for row in stack.subviews where !row.isHidden {
            let kind = String(describing: type(of: row))
            let f = row.frame
            print("   блок \(kind) x=\(Int(f.origin.x)) y=\(Int(f.origin.y)) "
                  + "w=\(Int(f.width)) h=\(Int(f.height))")
            if ProcessInfo.processInfo.environment["NORA_LAYOUT_TRACE"] != nil {
                let need = row.fittingSize.width
                if need > f.width + 1 { print("      блоку нужно \(Int(need)) в ширину") }
                for sub in row.subviews where sub.fittingSize.width > sub.frame.width + 1 {
                    print("      внутри \(type(of: sub)) нужно \(Int(sub.fittingSize.width)), есть \(Int(sub.frame.width))"
                          + ((sub as? CardView)?.title.map { " — «\($0)»" } ?? ""))
                }
            }
        }
    }

    /// Ширины значков: в свёрнутом режиме они должны остаться того же размера,
    /// что и с подписями — иначе колонка иконок «прыгает» и значки мельчают.
    private static func iconWidths(in view: NSView) -> [CGFloat] {
        var widths: [CGFloat] = []
        func walk(_ v: NSView) {
            // Строка аккаунта — не значок раздела: в свёрнутой панели её нет вовсе.
            if v is AccountChipView { return }
            if let image = v as? NSImageView {
                widths.append(image.frame.width.rounded())
            }
            for sub in v.subviews { walk(sub) }
        }
        walk(view)
        return widths
    }

    /// Виды с нулевым размером и текст, который не влезает в свою рамку.
    private static func report(_ view: NSView, depth: Int, maxDepth: Int) -> Int {
        var found = 0
        let frame = view.frame
        let text = (view as? NSTextField)?.stringValue ?? ""
        let hasContent = !view.subviews.isEmpty || !text.isEmpty

        if hasContent && !view.isHiddenOrHasHiddenAncestor && !view.isKind(of: NSControl.self) {
            if frame.width < 1 || frame.height < 1 {
                let kind = String(describing: type(of: view))
                let hint = text.isEmpty ? "" : " текст «\(text.prefix(28))»"
                print("   [нулевой размер] \(kind) w=\(Int(frame.width)) h=\(Int(frame.height))\(hint)")
                if ProcessInfo.processInfo.environment["NORA_LAYOUT_TRACE"] != nil {
                    var chain: [String] = []
                    var node = view.superview
                    while let current = node, chain.count < 8 {
                        chain.append("\(type(of: current))(\(Int(current.frame.width))×\(Int(current.frame.height)))")
                        node = current.superview
                    }
                    print("      путь: " + chain.joined(separator: " ← "))
                    if let stackView = view as? NSStackView {
                        for sub in stackView.arrangedSubviews {
                            print("      внутри: \(type(of: sub)) скрыт=\(sub.isHidden) нужно=\(Int(sub.intrinsicContentSize.width)) w=\(Int(sub.frame.width)) сжатие=\(sub.contentCompressionResistancePriority(for: .horizontal).rawValue) строк=\((sub as? NSTextField)?.maximumNumberOfLines ?? -1) перенос=\(Int((sub as? NSTextField)?.lineBreakMode.rawValue ?? 99)) ширина-переноса=\(Int((sub as? NSTextField)?.preferredMaxLayoutWidth ?? -1))")
                        }
                        for c in stackView.constraints + (stackView.superview?.constraints ?? [])
                            where (c.firstItem as? NSView) === stackView || (c.secondItem as? NSView) === stackView {
                            print("      связь: \(c)")
                        }
                    }
                    print("      соседи: " + (view.superview?.subviews.map { "\(type(of: $0))(\(Int($0.frame.width)))" }.joined(separator: ", ") ?? ""))
                }
                found += 1
            }
        }

        if let field = view as? NSTextField, !field.stringValue.isEmpty,
           field.lineBreakMode == .byTruncatingTail, frame.width > 0, !field.isHiddenOrHasHiddenAncestor {
            let need = field.intrinsicContentSize.width
            if need > frame.width + 2 {
                print("   [обрезан текст] «\(field.stringValue.prefix(32))» "
                      + "нужно \(Int(need)), есть \(Int(frame.width))")
                found += 1
            }
        }

        let right = frame.origin.x + frame.width
        if !view.isHiddenOrHasHiddenAncestor && frame.width > 0 && right > contentWidth + 1 {
            print("   [выход за право] \(String(describing: type(of: view))) правый край \(Int(right))")
            found += 1
        }

        // The layout of a hosted SwiftUI view is checked from its rendered output.
        // AppKit still verifies the host frame and its placement in the page.
        guard depth < maxDepth, !(view is SwiftUILayoutBoundary) else { return found }
        for sub in view.subviews {
            found += report(sub, depth: depth + 1, maxDepth: maxDepth)
        }
        return found
    }

    /// Декоративный фон: стекло и материалы лежат под содержимым, поэтому
    /// их «перекрытие» с карточкой — не баг, а задуманный слой.
    private static func isDecorative(_ view: NSView) -> Bool {
        if view is GlassPanel || view is NSVisualEffectView { return true }
        // Цветная подсветка виджета — фон под содержимым, а не блок.
        if view.identifier?.rawValue == "widget-tint" { return true }
        // Уголки-захваты лежат поверх содержимого намеренно: это ручка, а не блок.
        if view is TileResizeHandle || view is ResizeHandleView || view is DragGripView { return true }
        let name = String(describing: type(of: view))
        return name.contains("Glass") || name.contains("Effect") || name.contains("Material")
    }

    /// Наложения прямых соседей. Внутренности кнопок и полей пропускаем:
    /// иконка и заголовок у NSButton перекрываются намеренно.
    private static func overlaps(in view: NSView) -> Int {
        // Внутренности контролов и полосы прокрутки система раскладывает сама:
        // иконка с заголовком у кнопки и скроллер поверх содержимого — норма.
        if view.isKind(of: NSControl.self) || view.isKind(of: NSScrollView.self)
            || isDecorative(view) || view is SwiftUILayoutBoundary { return 0 }

        var found = 0
        var items: [(view: NSView, frame: NSRect)] = []
        items.reserveCapacity(view.subviews.count)
        for sub in view.subviews {
            let f = sub.frame
            if !sub.isHidden && f.width > 0 && f.height > 0 && !isDecorative(sub) {
                items.append((sub, f))
            }
        }
        if items.count > 1 {
            items.sort { $0.frame.minY < $1.frame.minY }
        }
        for i in 0..<items.count {
            let a = items[i].frame
            let aMaxY = a.maxY - 1
            for j in (i + 1)..<items.count {
                let b = items[j].frame
                if b.minY >= aMaxY { break }
                let inter = a.intersection(b)
                if inter.width > 1 && inter.height > 1 {
                    let ka = String(describing: type(of: items[i].view))
                    let kb = String(describing: type(of: items[j].view))
                    print("   [наложение] \(ka) \(rect(a)) × \(kb) \(rect(b)) "
                          + "перекрытие \(Int(inter.width))×\(Int(inter.height))")
                    found += 1
                }
            }
        }
        for item in items {
            found += overlaps(in: item.view)
        }
        return found
    }

    private static func rect(_ r: NSRect) -> String {
        "x=\(Int(r.origin.x)) y=\(Int(r.origin.y)) w=\(Int(r.width)) h=\(Int(r.height))"
    }
}

extension LayoutCheck {
    /// Runs on the same document, clip view and navigation as the real window.
    /// The gallery must be isolated from the user's saved style and real documents.
    private static func gallery(in folder: String, appearance: NSAppearance?) {
        var problems = 0
        let box = NSRect(x: 0, y: 0, width: contentWidth + 224, height: contentHeight)
        func snapshot(_ view: NSView, name: String) {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                print("Нет изображения \(name)")
                problems += 1
                return
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            do {
                guard let data = rep.representation(using: .png, properties: [:]) else { problems += 1; return }
                try data.write(to: file)
            } catch { print(error); problems += 1 }
        }
        func render(_ id: Int, name: String) {
            let document = FlippedContainerView()
            let viewport = ScreenViewport(document: document)
            let detail = NSView()
            let root = PistachioWorkspace(detail: detail, search: NSSearchField(), compact: false)
            root.appearance = appearance
            root.frame = box
            root.side.rebuild(WorkspaceNavigation.displaySections(for: .pistachio, enabled: Monitor.shared.isSectionEnabled))
            root.select(id)
            detail.addSubview(viewport)
            viewport.pin(to: detail)
            root.layoutSubtreeIfNeeded()
            viewport.syncDocumentWidth()
            let page = NoraWindowController.screenMakers[id]()
            document.addSubview(page)
            page.pin(to: document)
            page.refresh(Monitor.shared)
            root.layoutSubtreeIfNeeded()
            print("\(name) · \(rect(page.frame))")
            if abs(page.bounds.width - detail.bounds.width) > 2 || abs(page.bounds.height - box.height) > 2 { problems += 1 }
            problems += reportTargets(in: root)
            problems += overlaps(in: page)
            problems += overlaps(in: root.side)
            snapshot(root, name: name)
        }
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        for item in PistachioStyle.allCases {
            var temporary = arguments
            temporary[PistachioStyle.key] = item.rawValue
            defaults.setVolatileDomain(temporary, forName: UserDefaults.argumentDomain)
            guard PistachioStyle.preferred() == item else { problems += 1; continue }
            autoreleasepool { render(0, name: item.rawValue) }
        }
        for (id, name) in [(2, "notes"), (9, "chat"), (14, "tasks")] { autoreleasepool { render(id, name: name) } }
        let voice = PistachioVoicePanel()
        voice.appearance = appearance
        snapshot(voice, name: "voice")
        print("всего замечаний: \(problems)")
    }
}
