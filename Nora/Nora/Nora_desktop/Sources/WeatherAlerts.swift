import Foundation

struct HourlyWeatherSample: Codable, Sendable {
    let date: Date
    let celsius: Double
    var windMetersPerSecond: Double = 0
    var precipitationMM: Double = 0
    var thunderstorm = false
}

enum WeatherAlertSeverity: String, Codable, Sendable { case warning, severe }

struct WeatherAlert: Codable, Sendable {
    enum Kind: String, Codable, Sendable { case wind, storm, frost, heat, precipitation }
    let kind: Kind
    let severity: WeatherAlertSeverity
    let date: Date
    let fingerprint: String
}

struct WeatherWidgetSnapshot: Codable, Sendable {
    let location: String
    let generatedAt: Date
    let hours: [HourlyWeatherSample]
    let alerts: [WeatherAlert]
    fileprivate let delivered: [String: Date]
}

struct WeatherAlertEngine {
    var file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Nora/Widget/weather.json")
    var calendar = Calendar.current

    // Use the forecast location's calendar. Each hazard fires once per local day.
    func update(location: String, hours: [HourlyWeatherSample], now: Date = Date()) throws -> [WeatherAlert] {
        var delivered = [String: Date]()
        do {
            let previous = try JSONDecoder().decode(WeatherWidgetSnapshot.self, from: Data(contentsOf: file))
            delivered = previous.delivered.filter { $0.value >= calendar.startOfDay(for: now) }
        } catch CocoaError.fileReadNoSuchFile {}
        let forecast = hours.filter { $0.date >= now }.sorted { $0.date < $1.date }
        var alerts = [WeatherAlert]()
        var seen = Set<String>()
        for hour in forecast {
            let day = calendar.startOfDay(for: hour.date)
            func add(_ kind: WeatherAlert.Kind, _ severity: WeatherAlertSeverity) {
                let key = "\(location):\(kind.rawValue):\(Int(day.timeIntervalSince1970))"
                guard seen.insert(key).inserted else { return }
                alerts.append(WeatherAlert(kind: kind, severity: severity, date: hour.date, fingerprint: key))
            }
            if hour.windMetersPerSecond >= 15 { add(.wind, .warning) }
            if hour.thunderstorm { add(.storm, .severe) }
            if hour.celsius <= 0 { add(.frost, .warning) }
            if hour.celsius >= 35 { add(.heat, .severe) }
            if hour.precipitationMM >= 10 { add(.precipitation, .severe) }
        }
        let fresh = alerts.filter { delivered[$0.fingerprint] == nil }
        for alert in fresh { delivered[alert.fingerprint] = calendar.startOfDay(for: alert.date) }
        let snapshot = WeatherWidgetSnapshot(location: location, generatedAt: now, hours: forecast,
                                             alerts: alerts, delivered: delivered)
        try PrivateSecretsFile.replace(JSONEncoder().encode(snapshot), at: file)
        return fresh
    }
}
