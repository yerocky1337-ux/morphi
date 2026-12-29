import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let file = root.appendingPathComponent("test.json")
let now = Date(timeIntervalSince1970: 43200)
func check(_ value: Bool, line: UInt = #line) {
    precondition(value, "Failure at line \(line)")
}
func verifyPrivate(_ url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    check(attributes[.posixPermissions] as? Int == 0o600)
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let engine = WeatherAlertEngine(file: file, calendar: calendar)
let cold = HourlyWeatherSample(date: now, celsius: 0, windMetersPerSecond: 15,
                               precipitationMM: 10, thunderstorm: true)
let hot = HourlyWeatherSample(date: now.addingTimeInterval(3600), celsius: 35)
let hours = [hot, cold, cold]
let alerts = try engine.update(location: "A", hours: hours, now: now)
check(Set(alerts.map(\.kind)) == [.wind, .storm, .heat, .frost, .precipitation])
check(alerts.count == 5)
try check(engine.update(location: "A", hours: [], now: now).isEmpty)
try check(WeatherAlertEngine(file: file, calendar: calendar).update(location: "A", hours: hours, now: now).isEmpty)
let snapshot = try JSONDecoder().decode(WeatherWidgetSnapshot.self, from: Data(contentsOf: file))
check(snapshot.hours.first?.date == now && snapshot.alerts.count == 5)
let tomorrow = HourlyWeatherSample(date: now.addingTimeInterval(86400), celsius: -1)
try check(engine.update(location: "A", hours: [tomorrow], now: now).count == 1)
try check(engine.update(location: "B", hours: hours, now: now).count == 5)
try verifyPrivate(file)
