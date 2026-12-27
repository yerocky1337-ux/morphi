import AppKit

// MARK: - Подробный прогноз погоды

/// Прогноз wttr.in в формате j1: сейчас, по часам и на три дня.
/// Ключи не нужны; описания погоды переводим сами по коду — русский
/// перевод у сервиса есть не для всех кодов.
struct WeatherReport {

    struct Hour {
        let time: Date
        let temp: Int
        let code: Int
        let rainChance: Int
    }

    struct Day {
        let date: Date
        let minTemp: Int
        let maxTemp: Int
        let code: Int
        let sunrise: String
        let sunset: String
        let hours: [Hour]
    }

    let city: String
    let temp: Int
    let feelsLike: Int
    let code: Int
    let humidity: Int
    /// Ветер в метрах в секунду и направление по-русски («ЮВ»).
    let wind: Int
    let windDirection: String
    /// Давление в мм рт. ст.
    let pressure: Int
    let uvIndex: Int
    let visibility: Int
    let days: [Day]

    var description: String { WeatherReport.describe(code) }
    var symbol: String { WeatherReport.symbol(for: code) }

    /// Ближайшие часы, начиная с текущего.
    var upcomingHours: [Hour] {
        let start = Date().addingTimeInterval(-3 * 3600)
        return Array(days.flatMap { $0.hours }.filter { $0.time >= start }.prefix(8))
    }

    static func url(city: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "wttr.in"
        components.path = "/" + city
        components.queryItems = [URLQueryItem(name: "format", value: "j1"),
                                 URLQueryItem(name: "lang", value: "ru")]
        return components.url
    }

    static func parse(_ data: Data, city: String) -> WeatherReport? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = (json["current_condition"] as? [[String: Any]])?.first else { return nil }
        func int(_ dict: [String: Any], _ key: String) -> Int { Int(dict[key] as? String ?? "") ?? 0 }

        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.dateFormat = "yyyy-MM-dd"
        var days: [Day] = []
        for day in (json["weather"] as? [[String: Any]]) ?? [] {
            guard let date = dayFormat.date(from: day["date"] as? String ?? "") else { continue }
            let astro = (day["astronomy"] as? [[String: Any]])?.first ?? [:]
            let hourly = (day["hourly"] as? [[String: Any]]) ?? []
            let hours = hourly.map { hour -> Hour in
                let minutes = int(hour, "time")
                return Hour(time: date.addingTimeInterval(TimeInterval(minutes / 100 * 3600)),
                            temp: int(hour, "tempC"), code: int(hour, "weatherCode"),
                            rainChance: max(int(hour, "chanceofrain"), int(hour, "chanceofsnow")))
            }
            // Погода дня — по полудню: ночные часы её искажают.
            let noon = hourly.count > 4 ? int(hourly[4], "weatherCode") : int(current, "weatherCode")
            days.append(Day(date: date, minTemp: int(day, "mintempC"), maxTemp: int(day, "maxtempC"),
                            code: noon, sunrise: clock24(astro["sunrise"] as? String ?? ""),
                            sunset: clock24(astro["sunset"] as? String ?? ""), hours: hours))
        }
        let area = ((json["nearest_area"] as? [[String: Any]])?.first?["areaName"] as? [[String: Any]])?
            .first?["value"] as? String
        return WeatherReport(city: area?.isEmpty == false ? city : city,
                             temp: int(current, "temp_C"), feelsLike: int(current, "FeelsLikeC"),
                             code: int(current, "weatherCode"), humidity: int(current, "humidity"),
                             wind: Int((Double(int(current, "windspeedKmph")) / 3.6).rounded()),
                             windDirection: direction(current["winddir16Point"] as? String ?? ""),
                             pressure: Int((Double(int(current, "pressure")) * 0.750062).rounded()),
                             uvIndex: int(current, "uvIndex"), visibility: int(current, "visibility"),
                             days: days)
    }

    /// «07:27 AM» → «07:27».
    private static func clock24(_ value: String) -> String {
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "hh:mm a"
        guard let date = input.date(from: value) else { return value }
        let output = DateFormatter()
        output.locale = Locale(identifier: "ru_RU")
        output.dateFormat = "HH:mm"
        return output.string(from: date)
    }

    private static func direction(_ english: String) -> String {
        let map: [Character: String] = ["N": "С", "S": "Ю", "E": "В", "W": "З"]
        // Шестнадцать румбов сводим к восьми: «SSE» → «ЮВ».
        let letters = english.count == 3 ? String(english.dropFirst()) : english
        return letters.compactMap { map[$0] }.joined()
    }

    // MARK: Коды погоды

    static func symbol(for code: Int) -> String {
        switch code {
        case 113: return "sun.max.fill"
        case 116: return "cloud.sun.fill"
        case 119, 122: return "cloud.fill"
        case 143, 248, 260: return "cloud.fog.fill"
        case 176, 263, 266, 293, 296, 353: return "cloud.drizzle.fill"
        case 299, 302, 305, 308, 356, 359: return "cloud.heavyrain.fill"
        case 179, 182, 185, 281, 284, 311, 314, 317, 320, 350, 362, 365, 374, 377: return "cloud.sleet.fill"
        case 227, 230, 323, 326, 329, 332, 335, 338, 368, 371: return "cloud.snow.fill"
        case 200, 386, 389, 392, 395: return "cloud.bolt.rain.fill"
        default: return "cloud.sun.fill"
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 113: return "Ясно"
        case 116: return "Переменная облачность"
        case 119: return "Облачно"
        case 122: return "Пасмурно"
        case 143, 248, 260: return "Туман"
        case 176, 263, 266, 293, 296, 353: return "Небольшой дождь"
        case 299, 302, 305, 308, 356, 359: return "Дождь"
        case 179, 182, 185, 281, 284, 311, 314, 317, 320, 350, 362, 365, 374, 377: return "Мокрый снег"
        case 227, 230: return "Метель"
        case 323, 326, 368: return "Небольшой снег"
        case 329, 332, 335, 338, 371: return "Снег"
        case 200, 386, 389, 392, 395: return "Гроза"
        default: return "Переменная облачность"
        }
    }

    /// Цвет неба для подсветки шапки: солнце тёплое, дождь и снег холодные.
    static func tint(for code: Int) -> NSColor {
        switch code {
        case 113: return Theme.warn
        case 116: return NSColor(srgbRed: 0.35, green: 0.62, blue: 0.95, alpha: 1)
        case 200, 386, 389, 392, 395: return Theme.accent
        case 227, 230, 323, 326, 329, 332, 335, 338, 368, 371:
            return NSColor(srgbRed: 0.62, green: 0.76, blue: 0.92, alpha: 1)
        default: return Theme.accentAlt
        }
    }

    // MARK: Пример

    /// Примерный прогноз для снимков экрана и самотеста.
    static func demo(city: String) -> WeatherReport {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let codes = [113, 116, 119, 176, 113, 116, 122, 296]
        let temps = [3, 2, 4, 7, 9, 8, 6, 4]
        func hours(_ day: Date, shift: Int) -> [Hour] {
            (0..<8).map { Hour(time: day.addingTimeInterval(TimeInterval($0 * 3 * 3600)),
                               temp: temps[$0] + shift,
                               code: codes[(($0 + shift) % codes.count + codes.count) % codes.count],
                               rainChance: [0, 5, 10, 40, 10, 0, 20, 60][$0]) }
        }
        let days = (0..<3).map { offset -> Day in
            let date = cal.date(byAdding: .day, value: offset, to: today) ?? today
            return Day(date: date, minTemp: [2, 0, -1][offset], maxTemp: [9, 6, 4][offset],
                       code: [113, 296, 326][offset], sunrise: "07:27", sunset: "16:59",
                       hours: hours(date, shift: -offset * 2))
        }
        return WeatherReport(city: city, temp: 8, feelsLike: 6, code: 113, humidity: 44, wind: 3,
                             windDirection: "ЮВ", pressure: 775, uvIndex: 1, visibility: 10, days: days)
    }
}

// MARK: - Запасной источник: Open-Meteo

/// Open-Meteo — второй источник без ключей: когда wttr.in не отвечает (а он часто недоступен),
/// город ищем через его геокодер, прогноз берём оттуда же. Коды погоды WMO переводим
/// в коды wttr.in, чтобы значки и подписи остались прежними.
extension WeatherReport {

    static func openMeteo(city: String, fetch: (String) -> Data?) -> WeatherReport? {
        var geo = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        geo.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1"),
                          URLQueryItem(name: "language", value: "ru")]
        guard let geoURL = geo.url, let geoData = fetch(geoURL.absoluteString),
              let geoJSON = try? JSONSerialization.jsonObject(with: geoData) as? [String: Any],
              let place = (geoJSON["results"] as? [[String: Any]])?.first,
              let lat = place["latitude"] as? Double, let lon = place["longitude"] as? Double else { return nil }
        var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        forecast.queryItems = [
            URLQueryItem(name: "latitude", value: String(lat)), URLQueryItem(name: "longitude", value: String(lon)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,"
                         + "wind_speed_10m,wind_direction_10m,pressure_msl,visibility,uv_index"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            URLQueryItem(name: "daily", value: "temperature_2m_min,temperature_2m_max,weather_code,sunrise,sunset"),
            URLQueryItem(name: "wind_speed_unit", value: "ms"), URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "3"),
        ]
        guard let url = forecast.url, let data = fetch(url.absoluteString) else { return nil }
        return parseOpenMeteo(data, city: city)
    }

    static func parseOpenMeteo(_ data: Data, city: String) -> WeatherReport? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["current"] as? [String: Any] else { return nil }
        func num(_ dict: [String: Any], _ key: String) -> Double { (dict[key] as? NSNumber)?.doubleValue ?? 0 }
        func int(_ value: Double) -> Int { Int(value.rounded()) }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: json["timezone"] as? String ?? "") ?? .current
        stamp.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let dayFormat = DateFormatter()
        dayFormat.locale = stamp.locale
        dayFormat.timeZone = stamp.timeZone
        dayFormat.dateFormat = "yyyy-MM-dd"

        // По часам — каждый третий час, как у wttr.in.
        let hourly = json["hourly"] as? [String: Any] ?? [:]
        let hourTimes = hourly["time"] as? [String] ?? []
        let hourTemps = hourly["temperature_2m"] as? [NSNumber] ?? []
        let hourCodes = hourly["weather_code"] as? [NSNumber] ?? []
        let hourRain = hourly["precipitation_probability"] as? [NSNumber] ?? []
        var hours: [Hour] = []
        for index in stride(from: 0, to: hourTimes.count, by: 3) {
            guard let time = stamp.date(from: hourTimes[index]) else { continue }
            hours.append(Hour(time: time,
                              temp: int(hourTemps.indices.contains(index) ? hourTemps[index].doubleValue : 0),
                              code: wttrCode(hourCodes.indices.contains(index) ? hourCodes[index].intValue : 0),
                              rainChance: hourRain.indices.contains(index) ? hourRain[index].intValue : 0))
        }

        let daily = json["daily"] as? [String: Any] ?? [:]
        let dayTimes = daily["time"] as? [String] ?? []
        let mins = daily["temperature_2m_min"] as? [NSNumber] ?? []
        let maxs = daily["temperature_2m_max"] as? [NSNumber] ?? []
        let codes = daily["weather_code"] as? [NSNumber] ?? []
        let sunrises = daily["sunrise"] as? [String] ?? []
        let sunsets = daily["sunset"] as? [String] ?? []
        var days: [Day] = []
        for (index, raw) in dayTimes.enumerated() {
            guard let date = dayFormat.date(from: raw) else { continue }
            let next = date.addingTimeInterval(24 * 3600)
            func clock(_ list: [String]) -> String {
                guard list.indices.contains(index) else { return "" }
                return String(list[index].suffix(5))
            }
            days.append(Day(date: date,
                            minTemp: int(mins.indices.contains(index) ? mins[index].doubleValue : 0),
                            maxTemp: int(maxs.indices.contains(index) ? maxs[index].doubleValue : 0),
                            code: wttrCode(codes.indices.contains(index) ? codes[index].intValue : 0),
                            sunrise: clock(sunrises), sunset: clock(sunsets),
                            hours: hours.filter { $0.time >= date && $0.time < next }))
        }
        guard !days.isEmpty else { return nil }

        let compass = ["С", "СВ", "В", "ЮВ", "Ю", "ЮЗ", "З", "СЗ"]
        let degrees = num(current, "wind_direction_10m")
        return WeatherReport(city: city, temp: int(num(current, "temperature_2m")),
                             feelsLike: int(num(current, "apparent_temperature")),
                             code: wttrCode(Int(num(current, "weather_code"))),
                             humidity: int(num(current, "relative_humidity_2m")),
                             wind: int(num(current, "wind_speed_10m")),
                             windDirection: compass[Int((degrees / 45).rounded()) % 8],
                             pressure: int(num(current, "pressure_msl") * 0.750062),
                             uvIndex: int(num(current, "uv_index")),
                             visibility: int(num(current, "visibility") / 1000), days: days)
    }

    /// Код погоды WMO (Open-Meteo) → код wttr.in.
    static func wttrCode(_ wmo: Int) -> Int {
        switch wmo {
        case 0: return 113
        case 1, 2: return 116
        case 3: return 122
        case 45, 48: return 248
        case 51, 53, 55: return 266
        case 56, 57, 66, 67: return 314
        case 61, 80: return 296
        case 63, 81: return 302
        case 65, 82: return 308
        case 71, 85: return 326
        case 73: return 332
        case 75, 77, 86: return 338
        case 95: return 200
        case 96, 99: return 389
        default: return 116
        }
    }

    /// Короткая строка для обзора и голоса — как у wttr.in.
    var shortText: String {
        "\(city): \(temp > 0 ? "+" : "")\(temp)°C, \(description.lowercased()), ветер \(wind) м/с, влажность \(humidity)%"
    }
}
