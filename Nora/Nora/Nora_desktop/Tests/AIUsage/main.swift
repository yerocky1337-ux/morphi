import Foundation
import SQLite3

let files = FileManager.default
let home = files.temporaryDirectory.appendingPathComponent("nora-usage-" + UUID().uuidString)
defer { try? files.removeItem(at: home) }
let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 21, minute: 30))!
let captured = ISO8601DateFormatter().string(from: now)
let reset = Int(now.addingTimeInterval(7200).timeIntervalSince1970)
struct FixtureWriter {
    let home: URL

    func callAsFunction(_ text: String, to name: String) throws {
        let file = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
}
let write = FixtureWriter(home: home)
try write("""
{"timestamp":"\(captured)","type":"turn_context","payload":{"model":"gpt-test"}}
{"timestamp":"\(captured)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"total_tokens":100,"input_tokens":80,"cached_input_tokens":30,"cache_write_input_tokens":5,"output_tokens":20,"reasoning_output_tokens":2}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":25,"window_minutes":300,"resets_at":\(reset)},"secondary":{"used_percent":10,"window_minutes":10080,"resets_at":\(reset)}}}}
{"timestamp":"\(captured)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1020},"last_token_usage":{"total_tokens":20,"input_tokens":15,"cached_input_tokens":6,"output_tokens":3,"reasoning_output_tokens":2}}}}
{"timestamp":"\(captured)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1020},"last_token_usage":{"total_tokens":20,"input_tokens":15,"cached_input_tokens":6,"output_tokens":3,"reasoning_output_tokens":2}}}}
""", to: ".codex/sessions/current.jsonl")
try write("""
{"timestamp":"\(captured)","type":"assistant","message":{"id":"msg1","model":"claude-test","usage":{"input_tokens":10,"cache_read_input_tokens":20,"output_tokens":3}}}
{"timestamp":"\(captured)","type":"assistant","message":{"id":"msg1","model":"claude-test","usage":{"input_tokens":10,"cache_read_input_tokens":20,"output_tokens":8}}}
""", to: ".claude/projects/current.jsonl")

let base = home.appendingPathComponent(".local/share/opencode")
try files.createDirectory(at: base, withIntermediateDirectories: true)
var database: OpaquePointer?
precondition(sqlite3_open(base.appendingPathComponent("opencode.db").path, &database) == SQLITE_OK)
let millis = Int(now.timeIntervalSince1970 * 1000)
let sql = """
CREATE TABLE session_message (type TEXT, time_created INTEGER, data TEXT);
INSERT INTO session_message VALUES ('assistant', \(millis),
    '{"model":{"id":"opencode-test"},"tokens":{"input":12,"output":4,"reasoning":1,"cache":{"read":7,"write":2}}}');
"""
precondition(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
sqlite3_close(database)

let status = Data("""
{"model":{"display_name":"discarded"},"transcript_path":"/private/ignore","rate_limits":{"five_hour":{"used_percentage":40,"resets_at":\(reset)},"seven_day":{"used_percentage":8}}}
""".utf8)
try AIUsageReader.recordClaudeStatusLine(status, home: home)
let saved = try String(contentsOf: home.appendingPathComponent("Library/Application Support/Nora/Usage/claude-limits.json"), encoding: .utf8)
precondition(!saved.contains("private") && !saved.contains("transcript"))
let report = AIUsageReader.read(home: home, now: now)
precondition(report.sources == Set([.codex, .claude, .openCode]) && report.incomplete.isEmpty)
let totals = report.totals(since: .distantPast, through: now)
precondition(totals == [.codex: 120, .claude: 38, .openCode: 26])
precondition(report.latest[.codex]?.model == "gpt-test")
precondition(report.latest[.claude]?.model == "claude-test")
precondition(report.latest[.openCode]?.model == "opencode-test")
precondition(report.limits[.codex]?.session?.used == 25 && report.limits[.codex]?.week?.used == 10)
precondition(report.limits[.claude]?.session?.used == 40 && report.limits[.claude]?.week?.used == 8)
precondition(AIUsageWindow.make(used: 1000, reset: nil) == nil)
let graph = report.graph(period: .week, now: now, calendar: .current)
precondition(graph.count == 7 && graph.last?.1 == totals)
let calendar = Calendar.current
let older = calendar.date(byAdding: .day, value: -12, to: now)!
let outside = calendar.date(byAdding: .day, value: -35, to: now)!
let iso = ISO8601DateFormatter()
try write("""
{"timestamp":"\(iso.string(from: older))","type":"assistant","message":{"id":"older","model":"gpt-test","usage":{"input_tokens":70}}}
{"timestamp":"\(iso.string(from: outside))","type":"assistant","message":{"id":"outside","model":"ignore-me","usage":{"input_tokens":90}}}
""", to: ".claude/projects/older.jsonl")
let month = AIUsageReader.read(home: home, now: now)
let monthStart = AIUsagePeriod.month.start(at: now, calendar: calendar)
let monthModels = month.modelTotals(since: monthStart, through: now)
precondition(month.entries.contains { $0.date < monthStart && $0.model == "ignore-me" })
let comparable = month.dashboard(period: .month, now: now, calendar: calendar)
precondition(comparable.previous.tokens == 90 && comparable.previous.requests == 1)
precondition(monthModels.map(\.tokens) == [120, 70, 38, 26])
precondition(monthModels.map(\.records) == [2, 1, 1, 1])
precondition(monthModels[0].model == monthModels[1].model && monthModels[0].provider != monthModels[1].provider)
precondition(month.modelTotals(since: AIUsagePeriod.week.start(at: now, calendar: calendar), through: now).map(\.tokens)
             == [120, 38, 26])
let monthGraph = month.graph(period: .month, now: now, calendar: calendar)
precondition(monthGraph.count == 30 && monthGraph[17].1 == [.claude: 70])

try write("""
{
  "monthlyBudget": 10,
  "models": {
    "gpt-test": { "input": 2, "output": 4, "cacheRead": 0.1, "cacheWrite": 3, "cacheWriteLong": 5 },
    "claude-test": { "input": 1, "output": 3, "cacheRead": 0.2 }
  }
}
""", to: "Library/Application Support/Nora/Usage/prices.json")
try write("[{\"exchanges\":[{\"date\":0,\"said\":\"private text\"}]}]",
          to: "Library/Application Support/Nora/chats.json")
let meteringStart = calendar.date(byAdding: .day, value: -2, to: now)!
try AIUsageReader.recordNoraRequest(model: "gpt-test",
    usage: AIUsageTokenBreakdown(input: 20, output: 2, cacheRead: 5, cacheWrite: 10),
    service: "openai", cacheWriteLong: 6, at: meteringStart, home: home)
try AIUsageReader.recordNoraRequest(model: "gpt-test",
    usage: AIUsageTokenBreakdown(input: 1_000, output: 500, cacheRead: 100),
    service: "openai", at: now, home: home)
try AIUsageReader.recordNoraRequest(model: "other-model", usage: nil, at: now, home: home)

let actual = AIUsageReader.read(home: home, now: now)
let dashboard = actual.dashboard(period: .today, now: now, calendar: calendar)
let costA: Double = 54.0 * 2 + 25.0 * 4 + 36.0 * 0.1 + 5.0 * 3
let costB: Double = 10.0 + 8.0 * 3 + 20.0 * 0.2
let costC: Double = 1000.0 * 2 + 500.0 * 4 + 100.0 * 0.1
let expectedCost: Double = (costA + costB + costC) / 1_000_000
precondition(dashboard.current.tokens == 1_784 && dashboard.current.tokensIncomplete)
precondition(dashboard.current.input == 1_246 && dashboard.current.output == 538)
precondition(dashboard.current.requests == 6 && !dashboard.current.requestsIncomplete)
precondition(abs(dashboard.current.cost! - expectedCost) < 1e-12 && dashboard.current.costIncomplete)
precondition(dashboard.budget == 10 && dashboard.forecast != nil && dashboard.forecastIncomplete)
precondition(dashboard.buckets.count == 22)
precondition(dashboard.buckets.last?.providers[.nora]?.requests == 2)
precondition(dashboard.providers.first { $0.provider == .nora }?.incomplete == false)
precondition(actual.dashboard(period: .week, now: now).providers.first { $0.provider == .nora }?.incomplete == true)
let firstNora = actual.entries.first { $0.provider == .nora && $0.date == meteringStart }!
precondition(abs(actual.pricing.cost(firstNora)! - (40 + 8 + 0.5 + 12 + 30) / 1_000_000) < 1e-12)
precondition(actual.modelTotals(since: monthStart, through: now).first { $0.model == "other-model" }?.totals.tokens == nil)
let priceURL = try AIUsageReader.preparePricing(home: home)
precondition(priceURL == AIUsageReader.pricingURL(home: home))
try AIUsageReader.saveBudget(25, home: home)
precondition(AIUsageReader.read(home: home, now: now).pricing.monthlyBudget == 25)
do {
    try AIUsageReader.saveBudget(-3, home: home)
    preconditionFailure("Invalid budget accepted")
} catch {}
try write("broken", to: "Library/Application Support/Nora/Usage/prices.json")
precondition(AIUsageReader.read(home: home, now: now).pricingUnavailable)

let comparableHome = home.appendingPathComponent("concurrent")
DispatchQueue.concurrentPerform(iterations: 32) { index in
    let usage = AIUsageTokenBreakdown(input: Int64(index), output: 1)
    try! AIUsageReader.recordNoraRequest(model: "test", usage: usage, at: now, home: comparableHome)
}
let concurrent = AIUsageReader.read(home: comparableHome, now: now).dashboard(period: .today, now: now)
precondition(concurrent.current.requests == 32 && concurrent.current.tokens == 528)
func payload(_ json: String) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

var claudeMeter = AIUsageMeter()
claudeMeter.capture(payload("""
{"model":"claude-opus-5-5","usage":{"input_tokens":9,"output_tokens":2,"cache_read_input_tokens":6,
 "cache_creation_input_tokens":10,"cache_creation":{"ephemeral_1h_input_tokens":7,"ephemeral_5m_input_tokens":3}}}
"""), claude: true)
claudeMeter.capture(payload("""
{"usage":{"output_tokens":12,"input_tokens":null}}
"""), claude: true)
precondition(claudeMeter.model == "claude-opus-5-5")
precondition(claudeMeter.tokens == AIUsageTokenBreakdown(input: 9, output: 12, cacheRead: 6, cacheWrite: 10))
precondition(claudeMeter.cacheWriteLong == 7)

var openAIMeter = AIUsageMeter()
openAIMeter.capture(["model": "gpt-6.2-sol"], claude: false)
precondition(openAIMeter.tokens == nil)
openAIMeter.capture(payload("""
{"usage":{"prompt_tokens":25,"completion_tokens":7,"prompt_cache_hit_tokens":5}}
"""), claude: false)
precondition(openAIMeter.tokens == AIUsageTokenBreakdown(input: 20, output: 7, cacheRead: 5))
openAIMeter.capture(payload("""
{"usage":{"prompt_tokens_details":{"cached_tokens":8}}}
"""), claude: false)
precondition(openAIMeter.tokens == AIUsageTokenBreakdown(input: 17, output: 7, cacheRead: 8))
openAIMeter.capture(payload("""
{"usage":{"prompt_tokens_details":{"cached_tokens":26}}}
"""), claude: false)
precondition(openAIMeter.tokens == nil && openAIMeter.cacheWriteLong == nil)
print("PASS: local histories, metered requests, provider/model rates, previous periods, charts, budget and limits")

let suiteName = "Budget-" + UUID().uuidString
let preferences = UserDefaults(suiteName: suiteName)!
defer { preferences.removePersistentDomain(forName: suiteName) }
var budgetSample = actual
budgetSample.pricing.monthlyBudget = nil
let used = budgetSample.budgetTotals(from: Calendar.current.startOfDay(for: now), until: now).tokens!
precondition(UsageBudget.summary(budgetSample, now: now).contains(String(used)))
preferences.set(String(Int(1.2 * Double(used))), forKey: UsageBudget.dayTokens)
precondition(UsageBudget.warning(budgetSample, now: now, defaults: preferences)?.contains("80%") == true)
precondition(UsageBudget.warning(budgetSample, now: now, defaults: preferences) == nil)
preferences.set(String(used), forKey: UsageBudget.dayTokens)
precondition(UsageBudget.warning(budgetSample, now: now, defaults: preferences)?.contains("100%") == true)
precondition(UsageBudget.warning(budgetSample, now: now, defaults: preferences) == nil)
print("PASS: calendar budget warning thresholds, deduplication and daily summary")
