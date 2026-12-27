import AppKit
import SwiftUI

struct SettingsWorkspaceToolbar: View {
    struct Category: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    private static let minimumColumn = NoraUI.Space.page * 4
    let categories: [Category]
    let selected: String
    let width: CGFloat?
    let glassEnabled: Bool
    let select: (String) -> Void

    private var columns: [GridItem] {
        let space = NoraUI.Space.medium
        let fit = Int(((width ?? Self.minimumColumn * 4) + space) / (Self.minimumColumn + space))
        let count = min(max(fit, 1), 6)
        return Array(repeating: GridItem(.flexible(), spacing: space, alignment: .leading), count: count)
    }

    var body: some View {
        GlassToolbar {
            LazyVGrid(columns: columns, alignment: .leading, spacing: NoraUI.Space.small) {
                ForEach(categories) { category in
                    ChipButton(title: category.title, symbol: category.symbol, isSelected: category.id == selected) {
                        select(category.id)
                    }
                }
            }
        }
        .environment(\.noraGlassEnabled, glassEnabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Разделы настроек")
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }
}

final class SettingsToolbarHost: NSView {
    private let hosting: NSHostingView<SettingsWorkspaceToolbar>

    init(categories: [SettingsWorkspaceToolbar.Category], selected: String, select: @escaping (String) -> Void) {
        hosting = NSHostingView(rootView: SettingsWorkspaceToolbar(categories: categories, selected: selected,
                                                                  width: nil, glassEnabled: !Glass.prefersSolid,
                                                                  select: select))
        super.init(frame: .zero)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hosting.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if #available(macOS 13, *) { hosting.sizingOptions = [.intrinsicContentSize] }
        addSubview(hosting)
        hosting.pin(to: self)
        NotificationCenter.default.addObserver(self, selector: #selector(updateToolbar), name: .noraGlassChanged, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if bounds.width > 1, abs(bounds.width - (hosting.rootView.width ?? 0)) > 0.5 {
            updateToolbar()
        }
    }

    @objc private func updateToolbar() {
        let current = hosting.rootView
        let width = bounds.width > 1 ? bounds.width : nil
        hosting.rootView = SettingsWorkspaceToolbar(categories: current.categories, selected: current.selected,
                                                    width: width, glassEnabled: !Glass.prefersSolid,
                                                    select: current.select)
        hosting.invalidateIntrinsicContentSize()
    }
}

struct SettingsCategoryHeading: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(NoraUI.title)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsProfileCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let name: String
    let handle: String?
    let avatar: NSImage?
    let editName: () -> Void
    let editHandle: () -> Void
    let editAvatar: () -> Void
    let removeAvatar: () -> Void

    private var initials: String {
        String(name.prefix(1)).uppercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.control) {
            SolidCard {
                HStack(spacing: NoraUI.Space.control) {
                    avatarMark
                    VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                        Text(name)
                            .font(NoraUI.title)
                            .accessibilityAddTraits(.isHeader)
                        if let handle {
                            Text(handle).font(NoraUI.body).foregroundStyle(NoraUI.secondaryInk)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(NoraUI.Space.small)
            }

            SolidCard {
                VStack(spacing: NoraUI.Space.half) {
                    SettingsRow(title: "Имя", subtitle: name, symbol: "person.crop.circle") {
                        editButton("Изменить", help: "Изменить имя", action: editName)
                    }
                    Divider()
                    SettingsRow(title: "Имя пользователя", subtitle: handle ?? "Не выбрано", symbol: "at") {
                        editButton(handle == nil ? "Выбрать" : "Изменить",
                                   help: "Настроить имя пользователя", action: editHandle)
                    }
                    Divider()
                    SettingsRow(title: "Фото профиля", symbol: "photo") {
                        if avatar == nil {
                            editButton("Выбрать", help: "Выбрать фото профиля", action: editAvatar)
                        } else {
                            Menu("Изменить") {
                                Button("Выбрать фото…", action: editAvatar)
                                Button("Убрать фото", role: .destructive, action: removeAvatar)
                            }
                            .fixedSize()
                            .help("Изменить фото профиля")
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var avatarMark: some View {
        let size = NoraUI.Space.page * 2
        return Group {
            if let avatar {
                Image(nsImage: avatar)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle()
                    .fill(NoraUI.raised)
                    .overlay(Text(initials).font(NoraUI.title).foregroundStyle(NoraUI.ink(colorScheme)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func editButton(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NoraUI.body.weight(.semibold))
                .padding(.horizontal, NoraUI.Space.medium)
                .frame(minHeight: NoraUI.controlHeight)
                .background(NoraUI.raised, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
        }
        .buttonStyle(NoraControlStyle())
        .help(help)
        .accessibilityLabel(help)
        .fixedSize()
    }
}

struct SettingsWorkspace_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            example.preferredColorScheme(.light).previewDisplayName("Светлая")
            example.preferredColorScheme(.dark).previewDisplayName("Тёмная")
        }
    }

    private static var example: some View {
        let width = NoraUI.Space.page * 20
        let categories = SettingsWindow.tabs.map {
            SettingsWorkspaceToolbar.Category(id: $0.title, title: $0.title, symbol: $0.symbol)
        }
        return PageScaffold(title: "Настройки", subtitle: "Параметры Норы") {
            EmptyView()
        } tools: {
            SettingsWorkspaceToolbar(categories: categories, selected: "Профиль", width: width,
                                     glassEnabled: true, select: { _ in })
        } content: {
            SettingsProfileCard(name: "Александр", handle: nil, avatar: nil,
                                editName: {}, editHandle: {}, editAvatar: {}, removeAvatar: {})
        }
        .frame(width: width + NoraUI.Space.page * 2)
        .background(NoraUI.canvas)
    }
}
