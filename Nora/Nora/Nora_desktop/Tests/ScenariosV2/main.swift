import Foundation

func check(_ value: Bool) { precondition(value) }
let one = ScenarioVariable(name: "n", value: 1)
let graph = ScenarioV2(start: "test", variables: [one], nodes: [
    .init(id: "test", operation: .branch(.init(variable: "n", comparison: .less, value: 2), yes: "inc", no: "end")),
    .init(id: "inc", operation: .add(one, next: "test")),
    .init(id: "end", operation: .emit("$(echo hello)", next: nil))
], schedule: .init(hour: 9, minute: 30))
let decoded = try ScenarioV2.importJSON(graph.exportJSON())
var engine = try ScenarioV2.Engine(decoded)
try engine.step()
precondition(engine.current == "inc")
try engine.step()
try engine.step()
try check(engine.step() == "$(echo hello)")
precondition(engine.current == nil && engine.variables["n"] == 2)
let calendar = Calendar(identifier: .gregorian)
let next = decoded.schedule!.next(after: Date(timeIntervalSince1970: 0), calendar: calendar)!
precondition(calendar.component(.hour, from: next) == 9)
var limited = try ScenarioV2.Engine(graph, limit: 1)
try limited.step()
do { try limited.step(); fatalError() } catch ScenarioV2.Failure.exhausted {}
let invalid = ScenarioV2(start: "missing", variables: [], nodes: graph.nodes, schedule: nil)
do { _ = try ScenarioV2.importJSON(JSONEncoder().encode(invalid)); fatalError() }
catch ScenarioV2.Failure.invalid {}
let overflow = ScenarioV2(start: "inc", variables: [.init(name: "n", value: .max)], nodes: graph.nodes, schedule: nil)
var large = try ScenarioV2.Engine(overflow)
do { try large.step(); fatalError() } catch ScenarioV2.Failure.overflow {}
print("ScenariosV2 OK")
