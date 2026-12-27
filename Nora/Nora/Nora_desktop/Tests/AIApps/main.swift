import Foundation
import SQLite3

let files = FileManager.default
let home = files.temporaryDirectory.appendingPathComponent("nora-ai-apps-" + UUID().uuidString)
defer { try? files.removeItem(at: home) }
unsetenv("XDG_DATA_HOME")
let now = Date()
let milliseconds = Int64(now.timeIntervalSince1970 * 1000)

func open(_ relative: String, _ sql: String) throws {
    let url = home.appendingPathComponent(relative)
    try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var database: OpaquePointer?
    precondition(sqlite3_open(url.path, &database) == SQLITE_OK)
    precondition(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(database)
}

func makeApp(_ root: URL, name: String, bundleID: String) throws {
    let contents = root.appendingPathComponent("\(name).app/Contents")
    try files.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>\(bundleID)</string>
    <key>CFBundleDisplayName</key><string>\(name)</string>
    </dict></plist>
    """
    try plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
}

try open(".local/share/gigatool/opencode.db", """
CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
INSERT INTO message VALUES ('m1','s',\(milliseconds),\(milliseconds),
  '{"role":"assistant","modelID":"deepseek-v4-flash","tokens":{"input":100,"output":20,"reasoning":5,"cache":{"read":30,"write":2}}}');
INSERT INTO message VALUES ('m2','s',\(milliseconds),\(milliseconds),
  '{"role":"user","tokens":{"input":999}}');
""")

try open(".local/share/kilo/kilo.db", """
CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);
INSERT INTO message VALUES ('k1','s',\(milliseconds),\(milliseconds),
  '{"role":"assistant","modelID":"kilo-auto/free","tokens":{"total":20,"input":10,"output":5,"reasoning":1,"cache":{"read":4,"write":0}}}');
""")

try open(".zcode/cli/db/db.sqlite", """
CREATE TABLE model_usage (
  started_at INTEGER, model_id TEXT, provider_id TEXT, input_tokens INTEGER, output_tokens INTEGER,
  reasoning_tokens INTEGER, cache_creation_input_tokens INTEGER, cache_read_input_tokens INTEGER,
  computed_total_tokens INTEGER
);
INSERT INTO model_usage VALUES (\(milliseconds),'GLM-5.3-Flash','account:zai-start-plan',290,10,0,0,280,300);
INSERT INTO model_usage VALUES (\(milliseconds),'GLM-5.3','account:zai-start-plan',5,2,1,0,4,0);
""")

try open("Library/Application Support/Cursor/User/globalStorage/state.vscdb", """
CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value BLOB);
INSERT INTO cursorDiskKV VALUES ('bubbleId:a:b',
  '{"type":2,"tokenCount":{"inputTokens":10,"outputTokens":5},"modelInfo":{"modelName":"grok-4.7"},"startedAtMs":\(milliseconds)}');
INSERT INTO cursorDiskKV VALUES ('bubbleId:a:b/s:0',
  '{"type":2,"tokenCount":{"inputTokens":100,"outputTokens":100},"modelInfo":{"modelName":"grok-4.7"},"startedAtMs":\(milliseconds)}');
INSERT INTO cursorDiskKV VALUES ('bubbleId:a:c',
  '{"type":1,"tokenCount":{"inputTokens":40,"outputTokens":40},"modelInfo":{"modelName":"grok-4.7"},"startedAtMs":\(milliseconds)}');
INSERT INTO cursorDiskKV VALUES ('bubbleId:a:d', 'not json');
""")

try open(".local/share/opencode/opencode.db", """
CREATE TABLE session_message (type TEXT, time_created INTEGER, data TEXT);
INSERT INTO session_message VALUES ('assistant',\(milliseconds),
  '{"model":{"id":"opencode-test"},"tokens":{"input":12,"output":4,"reasoning":1,"cache":{"read":7,"write":2}}}');
""")

let applications = home.appendingPathComponent("Applications")
try makeApp(applications, name: "ZCode", bundleID: "dev.zcode.app")
try makeApp(applications, name: "OpenCode", bundleID: "ai.opencode.desktop")
try makeApp(applications, name: "MultiTool", bundleID: "ai.gigatool.desktop")
try makeApp(applications, name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92")
try makeApp(applications, name: "MyAI", bundleID: "com.example.ai")

let found = AIApps.installed(home: home, folders: [applications], extraPaths: [])
precondition(Set(found.map(\.bundleID)) == Set(["dev.zcode.app", "ai.opencode.desktop",
                                                 "ai.gigatool.desktop", "com.todesktop.230313mzl4w4u92"]))
precondition(found.allSatisfy(\.hasLocalData))
precondition(found.first(where: { $0.bundleID == "dev.zcode.app" })?.kind == .zCode)

let custom = applications.appendingPathComponent("MyAI.app").path
let withExtra = AIApps.installed(home: home, folders: [applications], extraPaths: [custom])
precondition(withExtra.first(where: { $0.bundleID == "com.example.ai" })?.kind == .cloud)
precondition(withExtra.count == found.count + 1)

let kilo = AIApp(id: "io.kilo", name: "Kilo", bundleID: "io.kilo", path: nil, kind: .kilo)
let usage = AIAppReader.read(apps: found + [kilo], now: now, home: home)
func usage(_ id: String) -> AIAppUsage {
    guard let item = usage.first(where: { $0.app.id == id }) else { fatalError("нет \(id)") }
    return item
}

let zcode = usage("dev.zcode.app")
precondition(zcode.sourceFound && !zcode.incomplete)
precondition(zcode.totalTokens == 308)
precondition(zcode.entries.count == 2)
precondition(zcode.entries.first?.model == "GLM-5.3-Flash")

let multi = usage("ai.gigatool.desktop")
precondition(multi.sourceFound && multi.totalTokens == 157)

let openCode = usage("ai.opencode.desktop")
precondition(openCode.sourceFound && openCode.totalTokens == 26)
precondition(openCode.entries.first?.model == "opencode-test")

let cursor = usage("com.todesktop.230313mzl4w4u92")
precondition(cursor.sourceFound && cursor.totalTokens == 15)
precondition(cursor.entries.count == 1 && cursor.entries.first?.model == "grok-4.7")

let kiloUsage = usage("io.kilo")
precondition(kiloUsage.sourceFound && kiloUsage.totalTokens == 20)

let since = now.addingTimeInterval(-60)
precondition(zcode.tokens(since: since) == 308 && zcode.records(since: since) == 2)
precondition(zcode.tokens(since: now.addingTimeInterval(60)) == 0)
let models = zcode.modelTotals(since: since)
precondition(models.map(\.model) == ["GLM-5.3-Flash", "GLM-5.3"])
precondition(models.map(\.tokens) == [300, 8])

AIAppLimits.set(1_000_000, for: "dev.zcode.app")
precondition(AIAppLimits.limit(for: "dev.zcode.app") == 1_000_000)
AIAppLimits.set(nil, for: "dev.zcode.app")
precondition(AIAppLimits.limit(for: "dev.zcode.app") == nil)

let cloud = AIApp(id: "com.example.cloud", name: "Cloud", bundleID: "com.example.cloud", path: nil, kind: .cloud)
let cloudUsage = AIAppReader.read(apps: [cloud], now: now, home: home).first
precondition(cloudUsage?.sourceFound == false && cloudUsage?.totalTokens == 0)

print("PASS: поиск приложений, ZCode, MultiTool, Kilo, Cursor, OpenCode и лимиты")
