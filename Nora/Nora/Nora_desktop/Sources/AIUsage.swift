import Darwin
import Foundation
import SQLite3

enum AIUsageProvider: String, CaseIterable, Sendable {
    case codex = "Codex"
    case claude = "Claude Code"
    case openCode = "OpenCode"
    case nora = "Говорилка"
}

enum AIUsagePeriod: Int, CaseIterable, Sendable {
    case today, week, month
    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .week: return "7 дней"
        case .month: return "30 дней"
        }
    }

    var days: Int {
        switch self {
        case .today: return 1
        case .week: return 7
        case .month: return 30
        }
    }

    func start(at now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let daysBack = days - 1
        return calendar.date(byAdding: .day, value: -daysBack, to: today) ?? today
    }

    func buckets(at now: Date, calendar: Calendar) -> [Date] {
        let start = start(at: now, calendar: calendar)
        let unit: Calendar.Component = self == .today ? .hour : .day
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        var values: [Date] = []
        var date = start
        while date < end {
            values.append(date)
            guard let next = calendar.date(byAdding: unit, value: 1, to: date), next > date else { break }
            date = next
        }
        return values
    }

    func bucket(for date: Date, calendar: Calendar) -> Date? {
        calendar.dateInterval(of: self == .today ? .hour : .day, for: date)?.start
    }
}

struct AIUsageTokenBreakdown: Codable, Sendable, Equatable {
    let input: Int64
    let output: Int64
    let cacheRead: Int64
    let cacheWrite: Int64

    init(input: Int64, output: Int64, cacheRead: Int64 = 0, cacheWrite: Int64 = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    var valid: Bool { [input, output, cacheRead, cacheWrite].allSatisfy { (0...1_000_000_000_000).contains($0) } }
    var totalInput: Int64 { input + cacheRead + cacheWrite }
    var total: Int64 { totalInput + output }
}

struct AIUsageEntry: Sendable {
    let provider: AIUsageProvider
    let date: Date
    let model: String?
    let tokens: Int64
    let breakdown: AIUsageTokenBreakdown?
    let requests: Int64?
    let service: String?
    let totalKnown: Bool
    let cacheWriteLong: Int64?

    init(provider: AIUsageProvider, date: Date, model: String?, tokens: Int64 = 0,
         breakdown: AIUsageTokenBreakdown? = nil, requests: Int64? = 1, service: String? = nil,
         totalKnown: Bool = true, cacheWriteLong: Int64? = nil) {
        self.provider = provider
        self.date = date
        self.model = model
        self.tokens = breakdown?.total ?? tokens
        self.breakdown = breakdown
        self.requests = requests
        self.service = service
        self.totalKnown = totalKnown
        self.cacheWriteLong = cacheWriteLong
    }
}

struct AIUsagePricing: Codable, Sendable {
    struct Rate: Codable, Sendable {
        let input: Double
        let output: Double
        var cacheRead: Double?
        var cacheWrite: Double?
        var cacheWriteLong: Double?
        var longContextThreshold: Int64?
        var longContextInputMultiplier: Double?
        var longContextOutputMultiplier: Double?

        var valid: Bool {
            let values = [input, output, cacheRead, cacheWrite, cacheWriteLong,
                          longContextInputMultiplier, longContextOutputMultiplier]
            return values.compactMap { $0 }.allSatisfy { $0.isFinite && (0...1_000_000).contains($0) }
                && (longContextThreshold.map { $0 > 0 } ?? true)
        }
    }

    var monthlyBudget: Double?
    var models: [String: Rate] = [:]

    var isValid: Bool {
        (monthlyBudget.map { $0.isFinite && $0 > 0 } ?? true) && models.values.allSatisfy(\.valid)
    }

    func cost(_ entry: AIUsageEntry) -> Double? {
        guard let usage = entry.breakdown, usage.valid, entry.totalKnown else { return nil }
        if usage.total == 0 { return 0 }
        guard let model = entry.model else { return nil }
        let serviceRate = entry.service.flatMap { models["\($0):\(model)"] }
        let sourceRate = models["\(entry.provider.rawValue):\(model)"]
        guard let rate = serviceRate ?? sourceRate ?? models[model], rate.valid else { return nil }
        let longWrites = entry.cacheWriteLong ?? 0
        guard (0...usage.cacheWrite).contains(longWrites),
              usage.cacheRead == 0 || rate.cacheRead != nil,
              usage.cacheWrite == longWrites || rate.cacheWrite != nil,
              longWrites == 0 || rate.cacheWriteLong != nil else { return nil }
        let isLongContext = rate.longContextThreshold.map { usage.totalInput > $0 } ?? false
        let inputMultiplier = isLongContext ? (rate.longContextInputMultiplier ?? 1) : 1
        let outputMultiplier = isLongContext ? (rate.longContextOutputMultiplier ?? 1) : 1
        let inputCost = Double(usage.input) * rate.input
            + Double(usage.cacheRead) * (rate.cacheRead ?? 0)
            + Double(usage.cacheWrite - longWrites) * (rate.cacheWrite ?? 0)
            + Double(longWrites) * (rate.cacheWriteLong ?? 0)
        return (inputCost * inputMultiplier + Double(usage.output) * rate.output * outputMultiplier) / 1_000_000
    }

    // Public standard API rates in USD per million tokens, editable in prices.json.
    // https://developers.openai.com/api/docs/pricing
    // https://platform.claude.com/docs/en/about-claude/pricing
    static let defaults = Self(models: [
        "gpt-5.3-codex": Rate(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.5": Rate(input: 5, output: 30, cacheRead: 0.5,
                           longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-5.5-2026-04-23": Rate(input: 5, output: 30, cacheRead: 0.5,
                           longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6.1-sol": Rate(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5, cacheWriteLong: 5.0,
                           longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6.2-sol": Rate(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5, cacheWriteLong: 5.0,
                           longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "gpt-6.2-astra": Rate(input: 8, output: 40, cacheRead: 0.4, cacheWrite: 10.0, cacheWriteLong: 20.0,
                           longContextThreshold: 272_000, longContextInputMultiplier: 2, longContextOutputMultiplier: 1.5),
        "claude-opus-5-5": Rate(input: 4, output: 20, cacheRead: 0.20, cacheWrite: 5, cacheWriteLong: 8),
        "claude-sonnet-5-5": Rate(input: 2, output: 10, cacheRead: 0.10, cacheWrite: 2.50, cacheWriteLong: 4),
        "claude-opus-4-8": Rate(input: 5, output: 25, cacheRead: 0.50, cacheWrite: 6.25, cacheWriteLong: 10),
        "claude-opus-4-7": Rate(input: 5, output: 25, cacheRead: 0.50, cacheWrite: 6.25, cacheWriteLong: 10),
        "claude-opus-4-6": Rate(input: 5, output: 25, cacheRead: 0.50, cacheWrite: 6.25, cacheWriteLong: 10),
        "claude-sonnet-4-6": Rate(input: 3, output: 15, cacheRead: 0.30, cacheWrite: 3.75, cacheWriteLong: 6),
        "claude-haiku-4-5-20251001": Rate(input: 1, output: 5, cacheRead: 0.10, cacheWrite: 1.25, cacheWriteLong: 2),
    ])
}

struct AIUsageTotals: Sendable {
    var tokens: Int64?
    var input: Int64?
    var output: Int64?
    var requests: Int64?
    var cost: Double?
    var tokensIncomplete = false
    var splitIncomplete = false
    var requestsIncomplete = false
    var costIncomplete = false

    mutating func add(_ entry: AIUsageEntry, pricing: AIUsagePricing) {
        if entry.totalKnown { tokens = (tokens ?? 0) + entry.tokens } else { tokensIncomplete = true }
        if let breakdown = entry.breakdown {
            input = (input ?? 0) + breakdown.totalInput
            output = (output ?? 0) + breakdown.output
        } else { splitIncomplete = true }
        if let count = entry.requests { requests = (requests ?? 0) + count } else { requestsIncomplete = true }
        if let amount = pricing.cost(entry) { cost = (cost ?? 0) + amount } else { costIncomplete = true }
    }

    mutating func markIncomplete() {
        tokensIncomplete = true
        splitIncomplete = true
        requestsIncomplete = true
        costIncomplete = true
    }
}

struct AIUsageProviderSummary: Sendable {
    let provider: AIUsageProvider
    let totals: AIUsageTotals
    let latest: AIUsageEntry?
    let limits: AIUsageLimits?
    let hasHistory: Bool
    let incomplete: Bool
}

struct AIUsageBucket: Sendable {
    let date: Date
    let providers: [AIUsageProvider: AIUsageTotals]
}

struct AIUsageDashboardData: Sendable {
    let current: AIUsageTotals
    let previous: AIUsageTotals
    let providers: [AIUsageProviderSummary]
    let models: [AIUsageModelTotal]
    let buckets: [AIUsageBucket]
    let forecast: Double?
    let previousForecast: Double?
    let forecastIncomplete: Bool
    let previousForecastIncomplete: Bool
    let budget: Double?
}

struct AIUsageWindow: Codable, Equatable, Sendable {
    let used: Double
    let resets: Date?

    static func make(used: Double?, reset: Double?) -> Self? {
        guard let used, used.isFinite, (0...100).contains(used) else { return nil }
        return Self(used: used, resets: reset.flatMap { $0 > 0 && $0.isFinite ? Date(timeIntervalSince1970: $0) : nil })
    }
}

struct AIUsageLimits: Codable, Sendable {
    let date: Date
    let session: AIUsageWindow?
    let week: AIUsageWindow?

    static func claude(_ data: Data, at date: Date) -> Self? {
        guard let whole = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let windows = whole["rate_limits"] as? [String: Any] else { return nil }
        func window(_ name: String) -> AIUsageWindow? {
            let item = windows[name] as? [String: Any]
            return AIUsageWindow.make(used: item?["used_percentage"] as? Double, reset: item?["resets_at"] as? Double)
        }
        let session = window("five_hour")
        let week = window("seven_day")
        guard session != nil || week != nil else { return nil }
        return Self(date: date, session: session, week: week)
    }
}

struct AIUsageModelTotal: Sendable {
    let provider: AIUsageProvider
    let model: String?
    let tokens: Int64
    let records: Int
    let totals: AIUsageTotals
}

struct AIUsageReport: Sendable {
    var entries: [AIUsageEntry] = []
    var latest: [AIUsageProvider: AIUsageEntry] = [:]
    var sources: Set<AIUsageProvider> = []
    var incomplete: Set<AIUsageProvider> = []
    var limits: [AIUsageProvider: AIUsageLimits] = [:]
    var pricing: AIUsagePricing = .defaults
    var pricingUnavailable = false
    var hasLegacyNoraArchive = false
    var noraCoverageStart: Date?

    private func historyIncomplete(from start: Date, provider: AIUsageProvider? = nil) -> Bool {
        let noraIncomplete = hasLegacyNoraArchive && (noraCoverageStart.map { start < $0 } ?? true)
        if let provider { return incomplete.contains(provider) || (provider == .nora && noraIncomplete) }
        return !incomplete.isEmpty || noraIncomplete
    }

    func dashboardPeriods(at date: Date, calendar: Calendar = .current) -> [AIUsagePeriod: AIUsageDashboardData] {
        Dictionary(uniqueKeysWithValues: AIUsagePeriod.allCases.map {
            ($0, dashboard(period: $0, now: date, calendar: calendar))
        })
    }

    func dashboard(period: AIUsagePeriod, now: Date, calendar: Calendar = .current) -> AIUsageDashboardData {
        let start = period.start(at: now, calendar: calendar)
        let previousStart = calendar.date(byAdding: .day, value: -period.days, to: start) ?? start
        let previousEnd = calendar.date(byAdding: .day, value: -period.days, to: now) ?? previousStart
        let currentEntries = entries.filter { $0.date >= start && $0.date <= now }
        let previousEntries = entries.filter { $0.date >= previousStart && $0.date <= previousEnd && $0.date < start }
        let current = summarize(currentEntries, incomplete: historyIncomplete(from: start), knownSource: !sources.isEmpty)
        let previous = summarize(previousEntries, incomplete: historyIncomplete(from: previousStart), knownSource: !sources.isEmpty)
        let byProvider = Dictionary(grouping: currentEntries, by: \.provider)
        let providers = AIUsageProvider.allCases.map { provider in
            let sourceIncomplete = historyIncomplete(from: start, provider: provider)
            return AIUsageProviderSummary(provider: provider,
                totals: summarize(byProvider[provider] ?? [], incomplete: sourceIncomplete,
                                  knownSource: sources.contains(provider)),
                latest: latest[provider], limits: limits[provider], hasHistory: sources.contains(provider),
                incomplete: sourceIncomplete)
        }
        var grouped: [Date: [AIUsageProvider: AIUsageTotals]] = [:]
        for entry in currentEntries {
            guard let date = period.bucket(for: entry.date, calendar: calendar) else { continue }
            grouped[date, default: [:]][entry.provider, default: AIUsageTotals()].add(entry, pricing: pricing)
        }
        let chart = period.buckets(at: now, calendar: calendar).prefix { $0 <= now }.map {
            AIUsageBucket(date: $0, providers: grouped[$0] ?? [:])
        }

        let currentMonth = calendar.dateInterval(of: .month, for: now)
        let previousMonthDate = calendar.date(byAdding: .month, value: -1, to: now)
        let previousMonth = previousMonthDate.flatMap { calendar.dateInterval(of: .month, for: $0) }
        let forecast = project(month: currentMonth, through: now)
        let previousForecast = project(month: previousMonth, through: previousMonthDate ?? now)
        return AIUsageDashboardData(current: current, previous: previous, providers: providers,
            models: modelTotals(since: start, through: now), buckets: chart, forecast: forecast.amount,
            previousForecast: previousForecast.amount, forecastIncomplete: forecast.incomplete,
            previousForecastIncomplete: previousForecast.incomplete, budget: pricing.monthlyBudget)
    }

    private func summarize(_ records: [AIUsageEntry], incomplete: Bool = false,
                           knownSource: Bool = false) -> AIUsageTotals {
        var total = AIUsageTotals()
        for record in records { total.add(record, pricing: pricing) }
        if records.isEmpty && knownSource && !incomplete {
            total = AIUsageTotals(tokens: 0, input: 0, output: 0, requests: 0, cost: 0)
        }
        if incomplete { total.markIncomplete() }
        if pricingUnavailable { total.costIncomplete = true }
        return total
    }

    func budgetTotals(from start: Date, until now: Date) -> AIUsageTotals {
        summarize(entries.filter { $0.date >= start && $0.date <= now },
                  incomplete: historyIncomplete(from: start), knownSource: !sources.isEmpty)
    }

    private func project(month: DateInterval?, through date: Date) -> (amount: Double?, incomplete: Bool) {
        guard let month, date > month.start else { return (nil, false) }
        let selected = entries.filter { $0.date >= month.start && $0.date <= date && $0.date < month.end }
        let totals = summarize(selected, incomplete: historyIncomplete(from: month.start), knownSource: !sources.isEmpty)
        let elapsed = min(date.timeIntervalSince(month.start), month.duration)
        return (totals.cost.map { $0 * month.duration / elapsed }, totals.costIncomplete)
    }


    mutating func add(_ entry: AIUsageEntry, since: Date) {
        if latest[entry.provider].map({ $0.date < entry.date }) ?? true { latest[entry.provider] = entry }
        if entry.date >= since { entries.append(entry) }
    }

    func totals(since date: Date, through now: Date) -> [AIUsageProvider: Int64] {
        entries.filter { $0.date >= date && $0.date <= now }
            .reduce(into: [:]) { $0[$1.provider, default: 0] += $1.tokens }
    }

    func modelTotals(since start: Date, through end: Date) -> [AIUsageModelTotal] {
        let selected = entries.filter { $0.date >= start && $0.date <= end }
        return Dictionary(grouping: selected, by: \.provider).flatMap { provider, entries in
            Dictionary(grouping: entries, by: \.model).map { model, records in
                AIUsageModelTotal(provider: provider, model: model,
                                  tokens: records.reduce(0) { $0 + $1.tokens }, records: records.count,
                                  totals: summarize(records))
            }
        }.sorted {
            if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
            return ($0.provider.rawValue, $0.model ?? "") < ($1.provider.rawValue, $1.model ?? "")
        }
    }

    func graph(period: AIUsagePeriod, now: Date, calendar: Calendar) -> [(Date, [AIUsageProvider: Int64])] {
        let buckets = period.buckets(at: now, calendar: calendar)
        let start = period.start(at: now, calendar: calendar)
        var counts: [Date: [AIUsageProvider: Int64]] = [:]
        for entry in entries where entry.date >= start && entry.date <= now {
            if let bucket = period.bucket(for: entry.date, calendar: calendar) {
                counts[bucket, default: [:]][entry.provider, default: 0] += entry.tokens
            }
        }
        return buckets.map { ($0, counts[$0] ?? [:]) }
    }
}

enum AIUsageReader {
    private typealias Object = [String: Any]
    private static let maximumUsageLineBytes = 64 * 1024 * 1024

    static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) -> AIUsageReport {
        let calendar = Calendar.current
        let thirtyDayStart = AIUsagePeriod.month.start(at: now, calendar: calendar)
        let comparison = calendar.date(byAdding: .day, value: -30, to: thirtyDayStart) ?? thirtyDayStart
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: now)
        let forecast = previousMonth.flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? comparison
        let since = min(comparison, forecast)
        let datedPricing = readPricing(home: home)
        var report = AIUsageReport()
        report.pricing = datedPricing.config
        report.pricingUnavailable = datedPricing.unavailable
        let date = ISO8601DateFormatter()
        let preciseDate = ISO8601DateFormatter()
        preciseDate.formatOptions.insert(.withFractionalSeconds)
        func timestamp(_ raw: Any?) -> Date? {
            guard let text = raw as? String else { return nil }
            return preciseDate.date(from: text) ?? date.date(from: text)
        }

        for provider in [AIUsageProvider.codex, .claude] {
            let root = home.appendingPathComponent(provider == .codex ? ".codex/sessions" : ".claude/projects")
            let found = logFiles(in: root, since: since)
            guard found.exists else { continue }
            report.sources.insert(provider)
            if found.incomplete { report.incomplete.insert(provider) }
            var claudeMessages: [String: AIUsageEntry] = [:]
            for url in found.files {
                var model: String?
                var cumulative: Int64?
                let markers = provider == .codex ? ["\"token_count\"", "\"turn_context\""] : ["\"usage\""]
                let ok = readLines(url, containing: markers) { line in
                    guard let object = (try? JSONSerialization.jsonObject(with: line)) as? Object,
                          let captured = timestamp(object["timestamp"]) else { return }

                    if provider == .codex {
                        guard let payload = object["payload"] as? Object else { return }
                        if object["type"] as? String == "turn_context" {
                            model = payload["model"] as? String
                            return
                        }
                        guard payload["type"] as? String == "token_count" else { return }
                        if let raw = payload["rate_limits"] as? Object,
                           (raw["limit_id"] as? String).map({ $0 == "codex" }) ?? true,
                           report.limits[.codex].map({ $0.date <= captured }) ?? true {
                            func find(_ minutes: Int) -> AIUsageWindow? {
                                for key in ["primary", "secondary"] {
                                    guard let window = raw[key] as? Object,
                                          window["window_minutes"] as? Int == minutes else { continue }
                                    return AIUsageWindow.make(used: window["used_percent"] as? Double,
                                                              reset: window["resets_at"] as? Double)
                                }
                                return nil
                            }
                            let session = find(300)
                            let week = find(10_080)
                            if session != nil || week != nil {
                                report.limits[.codex] = AIUsageLimits(date: captured, session: session, week: week)
                            }
                        }
                        guard let info = payload["info"] as? Object,
                              let totalFields = info["total_token_usage"] as? Object,
                              let total = count(totalFields["total_tokens"]) else { return }
                        let lastFields = info["last_token_usage"] as? Object
                        let last = count(lastFields?["total_tokens"])
                        let prior = cumulative
                        cumulative = total
                        guard prior != total else { return }
                        let decreased = prior.map { total < $0 } ?? false
                        let delta = (prior == nil || decreased) ? min(last ?? total, total) : total - (prior ?? 0)
                        guard delta > 0 else { return }
                        let eventIsRequest = delta == last
                        let brokenDown: AIUsageTokenBreakdown?
                        if eventIsRequest, let lastFields {
                            brokenDown = codexBreakdown(lastFields, total: delta)
                        } else if prior == nil && last == nil {
                            brokenDown = codexBreakdown(totalFields, total: delta)
                        } else {
                            brokenDown = nil
                        }
                        report.add(AIUsageEntry(provider: provider, date: captured, model: model, tokens: delta,
                                               breakdown: brokenDown, requests: eventIsRequest ? 1 : nil),
                                   since: since)
                    } else {
                        guard object["type"] as? String == "assistant", let message = object["message"] as? Object,
                              let id = message["id"] as? String, let usage = message["usage"] as? Object,
                              let split = claudeBreakdown(usage), split.tokens.valid else { return }
                        let entry = AIUsageEntry(provider: provider, date: captured, model: message["model"] as? String,
                                                 breakdown: split.tokens, cacheWriteLong: split.longWrites)
                        if let existing = claudeMessages[id],
                           (existing.tokens, existing.date) > (entry.tokens, entry.date) { return }
                        claudeMessages[id] = entry
                    }
                }
                if !ok { report.incomplete.insert(provider) }
            }
            for entry in claudeMessages.values { report.add(entry, since: since) }
        }

        if let data = try? Data(contentsOf: claudeSnapshotURL(home: home)),
           let snapshot = try? JSONDecoder().decode(AIUsageLimits.self, from: data) {
            report.limits[.claude] = snapshot
        }
        readOpenCode(home: home, since: since, report: &report)
        readNora(home: home, since: since, report: &report)
        return report
    }

    static func recordClaudeStatusLine(_ data: Data, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard let limits = AIUsageLimits.claude(data, at: Date()) else { return }
        let url = claudeSnapshotURL(home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(limits).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func claudeSnapshotURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Nora/Usage/claude-limits.json")
    }

    private static func logFiles(in root: URL, since: Date) -> (exists: Bool, incomplete: Bool, files: [URL]) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        var incomplete = false
        guard FileManager.default.fileExists(atPath: root.path),
              let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                           options: [.skipsHiddenFiles], errorHandler: { _, _ in
                                                               incomplete = true
                                                               return true
                                                           }) else { return (false, false, []) }
        var recent: [URL] = []
        var latest: (URL, Date)?
        for case let url as URL in iterator where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate else { continue }
            if latest.map({ $0.1 < modified }) ?? true { latest = (url, modified) }
            if modified >= since { recent.append(url) }
        }
        if recent.isEmpty, let latest { recent.append(latest.0) }
        return (true, incomplete, recent)
    }

    private static func readLines(_ url: URL, containing terms: [String] = [],
                                  consume: (Data) -> Void) -> Bool {
        guard let stream = fopen(url.path, "r") else { return false }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        var complete = true
        defer {
            free(buffer)
            fclose(stream)
        }
        while true {
            let length = getline(&buffer, &capacity, stream)
            guard length >= 0, let buffer else { break }
            guard terms.isEmpty || terms.contains(where: { term in
                term.withCString { strstr(buffer, $0) != nil }
            }) else { continue }
            // Some records contain attachments, even though usage fields are small.
            guard length <= maximumUsageLineBytes else {
                complete = false
                continue
            }
            consume(Data(bytes: buffer, count: length))
        }
        return complete && ferror(stream) == 0
    }

    private struct NoraRequest: Codable {
        let date: Date
        let model: String?
        let service: String?
        let usage: AIUsageTokenBreakdown?
        let cacheWriteLong: Int64?
    }

    private static func usageDirectory(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Nora/Usage", isDirectory: true)
    }

    static func pricingURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        usageDirectory(home: home).appendingPathComponent("prices.json")
    }

    private static func readPricing(home: URL) -> (config: AIUsagePricing, unavailable: Bool) {
        let url = pricingURL(home: home)
        guard FileManager.default.fileExists(atPath: url.path) else { return (.defaults, false) }
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(AIUsagePricing.self, from: data),
              config.isValid else { return (AIUsagePricing(), true) }
        return (config, false)
    }

    @discardableResult
    static func preparePricing(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let url = pricingURL(home: home)
        if !FileManager.default.fileExists(atPath: url.path) { try writePricing(.defaults, to: url) }
        return url
    }

    static func saveBudget(_ amount: Double?, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        var (config, unavailable) = readPricing(home: home)
        guard !unavailable else { throw CocoaError(.fileReadCorruptFile) }
        config.monthlyBudget = amount
        try writePricing(config, to: pricingURL(home: home))
    }

    private static func writePricing(_ config: AIUsagePricing, to url: URL) throws {
        guard config.isValid else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        try makePrivateDirectory(url.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0a)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func recordNoraRequest(model: String?, usage: AIUsageTokenBreakdown?, service: String? = nil,
                                  cacheWriteLong: Int64? = nil, at date: Date = Date(),
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let directory = usageDirectory(home: home).appendingPathComponent("nora", isDirectory: true)
        try makePrivateDirectory(directory)
        let url = directory.appendingPathComponent(day.string(from: date) + ".jsonl")
        let record = NoraRequest(date: date, model: model.map { String($0.prefix(256)) },
                                 service: service.map { String($0.prefix(256)) },
                                 usage: usage.flatMap { $0.valid ? $0 : nil }, cacheWriteLong: cacheWriteLong)
        var data = try JSONEncoder().encode(record)
        data.append(0x0a)

        let fd = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try data.withUnsafeBytes { buffer in
            guard let bytes = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, bytes.advanced(by: offset), buffer.count - offset)
                if written > 0 { offset += written }
                else if written == 0 || errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        }
    }

    private static func makePrivateDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private static func readNora(home: URL, since: Date, report: inout AIUsageReport) {
        let root = usageDirectory(home: home).appendingPathComponent("nora", isDirectory: true)
        let found = logFiles(in: root, since: since)
        if found.exists { report.sources.insert(.nora) }
        if found.incomplete { report.incomplete.insert(.nora) }
        let directoryContents = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let earliestSavedDay = directoryContents?.compactMap {
            $0.pathExtension == "jsonl" ? day.date(from: $0.deletingPathExtension().lastPathComponent) : nil
        }.min()
        let decoder = JSONDecoder()
        for file in found.files {
            var damaged = false
            let readable = readLines(file) { line in
                guard let recorded = try? decoder.decode(NoraRequest.self, from: line) else {
                    damaged = true
                    return
                }
                if report.noraCoverageStart.map({ $0 > recorded.date }) ?? true {
                    report.noraCoverageStart = recorded.date
                }
                let usage = recorded.usage.flatMap { $0.valid ? $0 : nil }
                report.add(AIUsageEntry(provider: .nora, date: recorded.date, model: recorded.model,
                    breakdown: usage, service: recorded.service, totalKnown: usage != nil,
                    cacheWriteLong: recorded.cacheWriteLong), since: since)
            }
            if !readable || damaged { report.incomplete.insert(.nora) }
        }
        let archive = home.appendingPathComponent("Library/Application Support/Nora/chats.json")
        // The legacy archive does not identify which exchanges reached a model.
        report.hasLegacyNoraArchive = FileManager.default.fileExists(atPath: archive.path)
        if let earliestSavedDay, earliestSavedDay < since {
            report.noraCoverageStart = earliestSavedDay
        }
    }

    private static func count(_ value: Any?) -> Int64? {
        guard let value = value as? Int64, (0...1_000_000_000_000).contains(value) else { return nil }
        return value
    }

    private static func codexBreakdown(_ values: Object, total: Int64) -> AIUsageTokenBreakdown? {
        guard let input = count(values["input_tokens"]), let output = count(values["output_tokens"]) else { return nil }
        let reads = count(values["cached_input_tokens"]) ?? 0
        let writes = count(values["cache_write_input_tokens"]) ?? 0
        let reasoning = count(values["reasoning_output_tokens"]) ?? 0
        guard reads + writes <= input else { return nil }
        let completeOutput = input + output == total ? output : output + reasoning
        guard input + completeOutput == total else { return nil }
        return AIUsageTokenBreakdown(input: input - reads - writes, output: completeOutput,
                                     cacheRead: reads, cacheWrite: writes)
    }

    private static func claudeBreakdown(_ values: Object) -> (tokens: AIUsageTokenBreakdown, longWrites: Int64?)? {
        let parts = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
        guard parts.contains(where: { count(values[$0]) != nil }),
              !parts.contains(where: { values[$0] != nil && count(values[$0]) == nil }) else { return nil }
        let cache = values["cache_creation"] as? Object
        let longWrites = count(cache?["ephemeral_1h_input_tokens"])
        let cacheWrite = count(values["cache_creation_input_tokens"])
            ?? (count(cache?["ephemeral_5m_input_tokens"]) ?? 0) + (longWrites ?? 0)
        return (AIUsageTokenBreakdown(input: count(values["input_tokens"]) ?? 0,
                   output: count(values["output_tokens"]) ?? 0, cacheRead: count(values["cache_read_input_tokens"]) ?? 0,
                   cacheWrite: cacheWrite), longWrites)
    }

    private static func readOpenCode(home: URL, since: Date, report: inout AIUsageReport) {
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".local/share")
        let database = base.appendingPathComponent("opencode/opencode.db")
        guard FileManager.default.fileExists(atPath: database.path) else { return }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            report.incomplete.insert(.openCode)
            return
        }
        let queries = [
            """
            SELECT time_created, json_extract(data, '$.model.id'),
               json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),
               json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),
               json_extract(data, '$.tokens.cache.write'), json_extract(data, '$.model.providerID')
            FROM session_message WHERE type = 'assistant' AND time_created >= ? AND json_valid(data)
            """,
            """
            SELECT time_created, json_extract(data, '$.modelID'),
               json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),
               json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),
               json_extract(data, '$.tokens.cache.write'), json_extract(data, '$.providerID')
            FROM message WHERE time_created >= ? AND json_valid(data) AND json_extract(data, '$.role') = 'assistant'
            """,
        ]
        for (version, query) in queries.enumerated() {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { sqlite3_finalize(statement); continue }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))
            report.sources.insert(.openCode)
            var state = sqlite3_step(statement)
            while state == SQLITE_ROW {
                if (2...6).contains(where: { sqlite3_column_type(statement, Int32($0)) == SQLITE_INTEGER }) {
                    func count(_ index: Int32) -> Int64 {
                        sqlite3_column_int64(statement, index)
                    }
                    let (sum, overflow) = count(3).addingReportingOverflow(count(4))
                    let tokens = AIUsageTokenBreakdown(input: count(2), output: sum,
                                                       cacheRead: count(5), cacheWrite: count(6))
                    if !overflow && tokens.valid {
                        let date = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 0)) / 1000)
                        let model = sqlite3_column_text(statement, 1).map { String(cString: $0) }
                        let service = sqlite3_column_text(statement, 7).map { String(cString: $0) }
                        report.add(AIUsageEntry(provider: .openCode, date: date, model: model,
                            breakdown: tokens, requests: version == 0 ? 1 : nil, service: service), since: since)
                    } else { report.incomplete.insert(.openCode) }
                }
                state = sqlite3_step(statement)
            }
            if state != SQLITE_DONE { report.incomplete.insert(.openCode) }
            return
        }
        report.incomplete.insert(.openCode)
    }
}


enum UsageBudget {
    static let dayMoney = "nora_usage_day_usd"
    static let dayTokens = "nora_usage_day_tokens"
    static let monthTokens = "nora_usage_month_tokens"

    static func summary(_ report: AIUsageReport, now: Date, calendar: Calendar = .current) -> String {
        let totals = report.budgetTotals(from: calendar.startOfDay(for: now), until: now)
        let cost = totals.cost.map { (totals.costIncomplete ? "от " : "") + String(format: "%.3f $", $0) }
        let count = totals.tokens.map { (totals.tokensIncomplete ? "от " : "") + "\($0) токенов" }
        let parts = [count,cost].compactMap { $0 }
        return parts.isEmpty ? "За сегодня пока нет данных о расходах." : "За сегодня " + parts.joined(separator: ", ") + "."
    }

    static func warning(_ report: AIUsageReport, now: Date, defaults: UserDefaults = .standard, calendar: Calendar = .current) -> String? {
        let day = calendar.startOfDay(for: now)
        guard let month = calendar.dateInterval(of: .month, for: now)?.start else { return nil }
        var messages: [String] = []
        func check(_ label: String, _ id: String, _ start: Date, _ used: Double?, _ limit: Double) {
            guard let used, limit > 0, limit.isFinite, used >= limit * 0.8 else { return }
            let level = used >= limit ? 100 : 80
            let key = "usage.notice." + id
            let marker = "\(start.timeIntervalSince1970).\(limit)."
            if let last = defaults.string(forKey: key), last == marker + "100" || last == marker + String(level) { return }
            messages.append("\(label) достиг \(level)%")
            defaults.set(marker + String(level), forKey: key)
        }
        let daily = report.budgetTotals(from: day, until: now)
        let monthly = report.budgetTotals(from: month, until: now)
        check("Дневной расход", dayMoney, day, daily.cost, defaults.double(forKey: dayMoney))
        check("Месячный расход", "monthUSD", month, monthly.cost, report.pricing.monthlyBudget ?? 0)
        check("Дневной расход токенов", dayTokens, day, daily.tokens.map(Double.init), defaults.double(forKey: dayTokens))
        check("Месячный расход токенов", monthTokens, month, monthly.tokens.map(Double.init), defaults.double(forKey: monthTokens))
        return messages.isEmpty ? nil : messages.joined(separator: ". ") + " лимита."
    }
}
