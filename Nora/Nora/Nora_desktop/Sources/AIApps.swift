import Foundation
import SQLite3

// MARK: - Приложения с ИИ на Mac

/// Откуда приложение хранит статистику расхода. Облачные сервисы локальных
/// журналов не ведут — для них остаётся только ручной лимит тарифа.
enum AIAppKind: String {
    case codex
    case openCode
    case multiTool
    case zCode
    case kilo
    case cursor
    case cloud

    var readsLocalData: Bool { self != .cloud }
}

struct AIApp: Equatable {
    let id: String
    let name: String
    let bundleID: String?
    let path: String?
    let kind: AIAppKind

    var hasLocalData: Bool { kind.readsLocalData }
}

/// Поиск установленных приложений с ИИ. Список известных bundle id — только
/// точка входа: пользователь может добавить любое приложение вручную.
enum AIApps {
    struct Known {
        let bundleID: String
        let name: String
        let kind: AIAppKind
    }

    static let known: [Known] = [
        Known(bundleID: "dev.zcode.app", name: "ZCode", kind: .zCode),
        Known(bundleID: "ai.opencode.desktop", name: "OpenCode", kind: .openCode),
        Known(bundleID: "ai.gigatool.desktop", name: "MultiTool", kind: .multiTool),
        Known(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", kind: .cursor),
        Known(bundleID: "com.openai.codex", name: "ChatGPT", kind: .codex),
        Known(bundleID: "com.anthropic.claudefordesktop", name: "Claude", kind: .cloud),
        Known(bundleID: "com.moonshot.kimichat", name: "Kimi", kind: .cloud),
        Known(bundleID: "com.deepseek.dsh", name: "DeepSeek", kind: .cloud),
        Known(bundleID: "dev.zed.Zed", name: "Zed", kind: .cloud),
        Known(bundleID: "com.exafunction.windsurf", name: "Windsurf", kind: .cloud),
        Known(bundleID: "com.google.GeminiMacOS", name: "Gemini", kind: .cloud),
    ]

    private static let extraKey = "nora_ai_app_paths"

    static var extraPaths: [String] {
        get { UserDefaults.standard.stringArray(forKey: extraKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: extraKey) }
    }

    static func addPath(_ path: String) {
        var paths = extraPaths
        guard !paths.contains(path) else { return }
        paths.append(path)
        extraPaths = paths
    }

    static func installed(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                          folders: [URL]? = nil,
                          extraPaths: [String]? = nil) -> [AIApp] {
        let roots = folders ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        var apps: [AIApp] = []
        var seen = Set<String>()

        for root in roots {
            let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])) ?? []
            for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "app" {
                guard let info = bundleInfo(url), let match = known.first(where: { $0.bundleID == info.id }),
                      !seen.contains(info.id) else { continue }
                seen.insert(info.id)
                apps.append(AIApp(id: info.id, name: info.name ?? match.name, bundleID: info.id,
                                  path: url.path, kind: match.kind))
            }
        }

        for path in extraPaths ?? self.extraPaths {
            let url = URL(fileURLWithPath: path)
            guard let info = bundleInfo(url), !seen.contains(info.id) else { continue }
            seen.insert(info.id)
            let kind = known.first { $0.bundleID == info.id }?.kind ?? .cloud
            apps.append(AIApp(id: info.id, name: info.name ?? url.deletingPathExtension().lastPathComponent,
                              bundleID: info.id, path: url.path, kind: kind))
        }

        return apps.sorted {
            if $0.hasLocalData != $1.hasLocalData { return $0.hasLocalData }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func bundleInfo(_ url: URL) -> (id: String, name: String?)? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
        return (id, name)
    }
}

// MARK: - Расход приложения

struct AIAppEntry {
    let date: Date
    let model: String?
    let tokens: Int64
}

struct AIAppRateLimit {
    let title: String
    let remaining: Double
    let resets: Date?
}

struct AIAppModelTotal {
    let model: String?
    let app: String
    let tokens: Int64
    let records: Int
}

struct AIAppUsage {
    let app: AIApp
    var entries: [AIAppEntry] = []
    var limits: [AIAppRateLimit] = []
    var sourceFound = false
    var incomplete = false

    var totalTokens: Int64 { entries.reduce(0) { $0 + $1.tokens } }

    func tokens(since date: Date) -> Int64 {
        entries.reduce(Int64(0)) { $0 + ($1.date >= date ? $1.tokens : 0) }
    }

    func records(since date: Date) -> Int {
        entries.reduce(0) { $0 + ($1.date >= date ? 1 : 0) }
    }

    func modelTotals(since date: Date) -> [AIAppModelTotal] {
        let selected = entries.filter { $0.date >= date }
        return Dictionary(grouping: selected, by: \.model).map { model, rows in
            AIAppModelTotal(model: model, app: app.name,
                            tokens: rows.reduce(0) { $0 + $1.tokens }, records: rows.count)
        }.sorted {
            if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
            return ($0.model ?? "") < ($1.model ?? "")
        }
    }
}

/// Лимит тарифа в токенах на месяц. Приложения не отдают остаток по API,
/// поэтому значение задаёт человек, а Нора вычитает расход за 30 дней.
enum AIAppLimits {
    private static let key = "nora_ai_app_limits"

    static func all() -> [String: Int64] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let values = try? JSONDecoder().decode([String: Int64].self, from: data) else { return [:] }
        return values
    }

    static func limit(for id: String) -> Int64? { all()[id] }

    static func set(_ value: Int64?, for id: String) {
        var values = all()
        if let value, value > 0 { values[id] = value } else { values.removeValue(forKey: id) }
        if let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: - Чтение локальных журналов

enum AIAppReader {
    static func read(apps: [AIApp], now: Date = Date(),
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [AIAppUsage] {
        let since = AIUsagePeriod.month.start(at: now, calendar: .current)
        var shared: AIUsageReport?
        func report() -> AIUsageReport {
            if let shared { return shared }
            let value = AIUsageReader.read(home: home, now: now)
            shared = value
            return value
        }
        return apps.map { app in
            switch app.kind {
            case .codex, .openCode:
                return fromReport(app, report: report(), since: since)
            case .multiTool:
                return messageUsage(app, database: home.appendingPathComponent(".local/share/gigatool/opencode.db"),
                                    since: since)
            case .kilo:
                return messageUsage(app, database: home.appendingPathComponent(".local/share/kilo/kilo.db"),
                                    since: since)
            case .zCode:
                return zcodeUsage(app, database: home.appendingPathComponent(".zcode/cli/db/db.sqlite"),
                                  since: since)
            case .cursor:
                return cursorUsage(app, database: home.appendingPathComponent(
                    "Library/Application Support/Cursor/User/globalStorage/state.vscdb"), since: since)
            case .cloud:
                return AIAppUsage(app: app)
            }
        }
    }

    private static func fromReport(_ app: AIApp, report: AIUsageReport, since: Date) -> AIAppUsage {
        let provider: AIUsageProvider = app.kind == .codex ? .codex : .openCode
        var usage = AIAppUsage(app: app)
        usage.sourceFound = report.sources.contains(provider)
        usage.incomplete = report.incomplete.contains(provider)
        usage.entries = report.entries.filter { $0.provider == provider && $0.date >= since }
            .map { AIAppEntry(date: $0.date, model: $0.model, tokens: $0.tokens) }
        if let limits = report.limits[provider] {
            if let session = limits.session {
                usage.limits.append(AIAppRateLimit(title: "5 часов",
                                                   remaining: max(0, 100 - session.used),
                                                   resets: session.resets))
            }
            if let week = limits.week {
                usage.limits.append(AIAppRateLimit(title: "Неделя",
                                                   remaining: max(0, 100 - week.used),
                                                   resets: week.resets))
            }
        }
        return usage
    }

    private static func messageUsage(_ app: AIApp, database: URL, since: Date) -> AIAppUsage {
        var usage = AIAppUsage(app: app)
        guard FileManager.default.fileExists(atPath: database.path) else { return usage }
        usage.sourceFound = true
        let query = """
        SELECT time_created,
               coalesce(json_extract(data, '$.modelID'), json_extract(data, '$.model.id')),
               coalesce(json_extract(data, '$.tokens.input'), 0)
             + coalesce(json_extract(data, '$.tokens.output'), 0)
             + coalesce(json_extract(data, '$.tokens.reasoning'), 0)
             + coalesce(json_extract(data, '$.tokens.cache.read'), 0)
             + coalesce(json_extract(data, '$.tokens.cache.write'), 0)
        FROM message
        WHERE time_created >= ? AND json_valid(data)
          AND json_extract(data, '$.role') = 'assistant'
        """
        guard let rows = withDatabase(database, { db -> ([(Int64, String?, Int64)], Bool) in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return ([], false) }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))
            var rows: [(Int64, String?, Int64)] = []
            var state = sqlite3_step(statement)
            while state == SQLITE_ROW {
                let tokens = sqlite3_column_int64(statement, 2)
                if tokens > 0 {
                    let model = sqlite3_column_text(statement, 1).map { String(cString: $0) }
                    rows.append((sqlite3_column_int64(statement, 0), model, tokens))
                }
                state = sqlite3_step(statement)
            }
            return (rows, state == SQLITE_DONE)
        }) else {
            usage.incomplete = true
            return usage
        }
        usage.entries = rows.0.map {
            AIAppEntry(date: Date(timeIntervalSince1970: Double($0.0) / 1000), model: $0.1, tokens: $0.2)
        }
        usage.incomplete = !rows.1
        return usage
    }

    private static func zcodeUsage(_ app: AIApp, database: URL, since: Date) -> AIAppUsage {
        var usage = AIAppUsage(app: app)
        guard FileManager.default.fileExists(atPath: database.path) else { return usage }
        usage.sourceFound = true
        // computed_total_tokens уже учитывает кэш: input_tokens включает чтение кэша,
        // поэтому складывать все поля подряд нельзя — расход удвоится.
        let query = """
        SELECT started_at, model_id,
               CASE WHEN computed_total_tokens > 0 THEN computed_total_tokens
                    ELSE input_tokens + output_tokens + reasoning_tokens END
        FROM model_usage
        WHERE started_at >= ?
        """
        guard let rows = withDatabase(database, { db -> ([(Int64, String?, Int64)], Bool) in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return ([], false) }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))
            var rows: [(Int64, String?, Int64)] = []
            var state = sqlite3_step(statement)
            while state == SQLITE_ROW {
                let tokens = sqlite3_column_int64(statement, 2)
                if tokens > 0 {
                    let model = sqlite3_column_text(statement, 1).map { String(cString: $0) }
                    rows.append((sqlite3_column_int64(statement, 0), model, tokens))
                }
                state = sqlite3_step(statement)
            }
            return (rows, state == SQLITE_DONE)
        }) else {
            usage.incomplete = true
            return usage
        }
        usage.entries = rows.0.map {
            AIAppEntry(date: Date(timeIntervalSince1970: Double($0.0) / 1000), model: $0.1, tokens: $0.2)
        }
        usage.incomplete = !rows.1
        return usage
    }

    private static func cursorUsage(_ app: AIApp, database: URL, since: Date) -> AIAppUsage {
        var usage = AIAppUsage(app: app)
        guard FileManager.default.fileExists(atPath: database.path) else { return usage }
        usage.sourceFound = true
        let query = """
        SELECT coalesce(json_extract(value, '$.startedAtMs'), 0),
               coalesce(json_extract(value, '$.createdAt'), ''),
               coalesce(json_extract(value, '$.modelInfo.modelName'), ''),
               coalesce(json_extract(value, '$.tokenCount.inputTokens'), 0)
             + coalesce(json_extract(value, '$.tokenCount.outputTokens'), 0)
        FROM cursorDiskKV
        WHERE key LIKE 'bubbleId:%' AND key NOT LIKE '%/%'
          AND json_valid(value) AND value LIKE '%tokenCount%'
          AND coalesce(json_extract(value, '$.type'), 2) = 2
        """
        let precise = ISO8601DateFormatter()
        precise.formatOptions.insert(.withFractionalSeconds)
        let plain = ISO8601DateFormatter()
        guard let rows = withDatabase(database, { db -> ([(Date, String?, Int64)], Bool) in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return ([], false) }
            defer { sqlite3_finalize(statement) }
            var rows: [(Date, String?, Int64)] = []
            var state = sqlite3_step(statement)
            while state == SQLITE_ROW {
                let tokens = sqlite3_column_int64(statement, 3)
                if tokens > 0 {
                    let milliseconds = sqlite3_column_int64(statement, 0)
                    let created = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                    let date = milliseconds > 0
                        ? Date(timeIntervalSince1970: Double(milliseconds) / 1000)
                        : precise.date(from: created) ?? plain.date(from: created)
                    if let date, date >= since {
                        let model = sqlite3_column_text(statement, 2).map { String(cString: $0) }
                        rows.append((date, model?.isEmpty == true ? nil : model, tokens))
                    }
                }
                state = sqlite3_step(statement)
            }
            return (rows, state == SQLITE_DONE)
        }) else {
            usage.incomplete = true
            return usage
        }
        usage.entries = rows.0.map { AIAppEntry(date: $0.0, model: $0.1, tokens: $0.2) }
        usage.incomplete = !rows.1
        return usage
    }

    private static func withDatabase<T>(_ url: URL, _ body: (OpaquePointer) -> T) -> T? {
        var database: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK, let database else {
            sqlite3_close(database)
            return nil
        }
        defer { sqlite3_close(database) }
        return body(database)
    }
}
