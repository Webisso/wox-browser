import Foundation
import Observation

/// Merkez Bankası'nın bir günlük kur tablosu. Değerler 1 birimin lira karşılığıdır.
nonisolated struct RateTable: Codable, Equatable, Sendable {
    struct Rate: Codable, Equatable, Sendable { var buying: Double, selling: Double }
    /// "24.12.2026"
    var date: String
    var rates: [String: Rate]

    /// `code`'un `base` cinsinden değeri (satış kuru).
    func value(_ code: String, in base: String) -> Double? {
        guard let a = lira(code), let b = lira(base), b > 0 else { return nil }
        return a / b
    }

    private func lira(_ code: String) -> Double? { code == "TRY" ? 1 : rates[code]?.selling }

    static func parse(_ xml: Data) -> RateTable? {
        let reader = Reader(), parser = XMLParser(data: xml)
        parser.delegate = reader
        guard parser.parse(), !reader.table.date.isEmpty, !reader.table.rates.isEmpty else { return nil }
        return reader.table
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var table = RateTable(date: "", rates: [:])
        private var code = "", unit = 1.0, buying = 0.0, selling = 0.0, text = ""

        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            text = ""
            if name == "Tarih_Date" { table.date = a["Tarih"] ?? "" }
            if name == "Currency" { code = a["Kod"] ?? ""; unit = 1; buying = 0; selling = 0 }
        }

        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }

        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            switch name {
            case "Unit": unit = max(number ?? 1, 1)
            case "ForexBuying": buying = number ?? 0
            case "ForexSelling": selling = number ?? 0
            case "Currency" where !code.isEmpty && selling > 0:
                table.rates[code] = Rate(buying: (buying > 0 ? buying : selling) / unit, selling: selling / unit)
            default: break
            }
        }
    }
}

/// Hava durumu için seçilen yer.
nonisolated struct City: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var region: String
    var latitude: Double
    var longitude: Double
    var timeZone: String
    var id: String { "\(latitude),\(longitude)" }
}

nonisolated struct Weather: Codable, Equatable, Sendable {
    struct Hour: Codable, Equatable, Sendable { var time: Date, temperature: Double, code: Int, isDay: Bool }
    struct Day: Codable, Equatable, Sendable { var date: Date, code: Int, low: Double, high: Double, sunrise: Date, sunset: Date }

    var fetched: Date
    var timeZone: String
    var temperature: Double, feelsLike: Double, humidity: Double, wind: Double
    var code: Int, isDay: Bool
    var hours: [Hour]
    var days: [Day]

    static func parse(_ data: Data, now: Date = .now) throws -> Weather {
        struct Reply: Decodable {
            struct Current: Decodable { let temperature_2m, apparent_temperature, relative_humidity_2m, wind_speed_10m: Double; let is_day, weather_code: Int }
            struct Hourly: Decodable { let time: [Double]; let temperature_2m: [Double?]; let weather_code, is_day: [Int?] }
            struct Daily: Decodable { let time: [Double]; let weather_code: [Int?]; let temperature_2m_max, temperature_2m_min, sunrise, sunset: [Double?] }
            let timezone: String, current: Current, hourly: Hourly, daily: Daily
        }
        let r = try JSONDecoder().decode(Reply.self, from: data), h = r.hourly, d = r.daily
        func date(_ v: Double) -> Date { Date(timeIntervalSince1970: v) }
        let hours = zip(h.time.indices, h.time).compactMap { i, t -> Hour? in
            guard let temperature = h.temperature_2m[safe: i] ?? nil, let code = h.weather_code[safe: i] ?? nil else { return nil }
            return Hour(time: date(t), temperature: temperature, code: code, isDay: (h.is_day[safe: i] ?? nil) != 0)
        }
        let days = zip(d.time.indices, d.time).compactMap { i, t -> Day? in
            guard let code = d.weather_code[safe: i] ?? nil, let high = d.temperature_2m_max[safe: i] ?? nil, let low = d.temperature_2m_min[safe: i] ?? nil else { return nil }
            return Day(date: date(t), code: code, low: low, high: high, sunrise: date((d.sunrise[safe: i] ?? nil) ?? 0), sunset: date((d.sunset[safe: i] ?? nil) ?? 0))
        }
        return Weather(fetched: now, timeZone: r.timezone, temperature: r.current.temperature_2m, feelsLike: r.current.apparent_temperature,
                       humidity: r.current.relative_humidity_2m, wind: r.current.wind_speed_10m, code: r.current.weather_code, isDay: r.current.is_day != 0, hours: hours, days: days)
    }

    /// WMO hava kodunun simgesi ve adı.
    static func look(_ code: Int, isDay: Bool = true) -> (symbol: String, name: String) {
        switch code {
        case 0: (isDay ? "sun.max.fill" : "moon.stars.fill", "Açık")
        case 1: (isDay ? "sun.max.fill" : "moon.stars.fill", "Çoğunlukla açık")
        case 2: (isDay ? "cloud.sun.fill" : "cloud.moon.fill", "Parçalı bulutlu")
        case 3: ("cloud.fill", "Kapalı")
        case 45, 48: ("cloud.fog.fill", "Sisli")
        case 51...57: ("cloud.drizzle.fill", "Çiseleme")
        case 61, 63, 80, 81: ("cloud.rain.fill", "Yağmurlu")
        case 65, 82: ("cloud.heavyrain.fill", "Kuvvetli yağmur")
        case 66, 67: ("cloud.sleet.fill", "Karla karışık yağmur")
        case 71...77, 85, 86: ("cloud.snow.fill", "Karlı")
        case 95...99: ("cloud.bolt.rain.fill", "Fırtına")
        default: ("cloud.fill", "Bulutlu")
        }
    }
}

nonisolated extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Widget'ların internetten aldığı veriler; bütün profiller paylaşır. Son veri diskte kalır, sayfa beklemeden açılır.
/// İstek yalnızca ilgili widget ekrandayken yapılır.
@Observable
final class WidgetData {
    private struct Saved: Codable {
        var tables: [RateTable] = []
        var ratesChecked: Date?
        var weather: [String: Weather] = [:]
    }

    /// Eskiden yeniye son iş günleri.
    private(set) var tables: [RateTable] = []
    private(set) var weather: [String: Weather] = [:]
    private(set) var ratesFailed = false
    private(set) var weatherFailed = false
    @ObservationIgnored private var ratesChecked: Date?
    @ObservationIgnored private var weatherTried: [String: Date] = [:]
    @ObservationIgnored private var isLoadingRates = false
    @ObservationIgnored private let file: JSONFile<Saved>?
    @ObservationIgnored private let load: (URL) async throws -> (Data, Int)

    static let days = 7

    init(file: URL? = nil, load: @escaping (URL) async throws -> (Data, Int) = WidgetData.fetch) {
        self.file = file.map { JSONFile(url: $0) }
        self.load = load
        guard let old = self.file?.load() else { return }
        tables = old.tables
        weather = old.weather
        ratesChecked = old.ratesChecked
    }

    var latest: RateTable? { tables.last }
    var previous: RateTable? { tables.dropLast().last }

    // MARK: Kurlar

    /// Tablo günde bir kez (iş günleri 15.30'da) yayımlanır; saatte birden sık sorulmaz.
    func refreshRates(now: Date = .now) async {
        guard !isLoadingRates, ratesChecked.map({ now.timeIntervalSince($0) > (ratesFailed ? 120 : 3600) || now < $0 }) ?? true else { return }
        isLoadingRates = true
        defer { isLoadingRates = false }
        ratesChecked = now
        guard let (data, status) = try? await load(URL(string: "https://www.tcmb.gov.tr/kurlar/today.xml")!), status == 200, let today = RateTable.parse(data) else {
            return ratesFailed = true
        }
        ratesFailed = false
        keep(today)

        // Önceki günler bir kez indirilir; tatil günlerinin dosyası yoktur.
        guard let start = Self.day(today.date) else { return }
        var day = start, tries = 0
        while tables.count(where: { Self.day($0.date)! <= start }) < Self.days, tries < 14 {
            tries += 1
            day = Self.calendar.date(byAdding: .day, value: -1, to: day)!
            if Self.calendar.isDateInWeekend(day) || tables.contains(where: { Self.day($0.date) == day }) { continue }
            guard let (data, status) = try? await load(Self.archive(day)) else { break }
            if status == 200, let t = RateTable.parse(data) { keep(t) }
        }
        save()
    }

    private func keep(_ t: RateTable) {
        guard Self.day(t.date) != nil else { return }
        tables.removeAll { $0.date == t.date }
        tables = Array((tables + [t]).sorted { Self.day($0.date)! < Self.day($1.date)! }.suffix(Self.days))
        save()
    }

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }()

    static func day(_ text: String) -> Date? {
        let p = text.split(separator: ".").compactMap { Int($0) }
        return p.count == 3 ? calendar.date(from: DateComponents(year: p[2], month: p[1], day: p[0])) : nil
    }

    static func archive(_ day: Date) -> URL {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return URL(string: String(format: "https://www.tcmb.gov.tr/kurlar/%04d%02d/%02d%02d%04d.xml", c.year!, c.month!, c.day!, c.month!, c.year!))!
    }

    // MARK: Hava

    /// Yarım saatten eskiyse yeniler.
    func refreshWeather(_ city: City, now: Date = .now) async {
        if let old = weather[city.id], (0..<1800).contains(now.timeIntervalSince(old.fetched)) { return }
        if let tried = weatherTried[city.id], (0..<60).contains(now.timeIntervalSince(tried)) { return }
        weatherTried[city.id] = now
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", city.latitude)), .init(name: "longitude", value: String(format: "%.2f", city.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,is_day,weather_code"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"),
            .init(name: "forecast_days", value: "6"), .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"),
        ]
        guard let (data, status) = try? await load(c.url!), status == 200, let new = try? Weather.parse(data, now: now) else { return weatherFailed = true }
        weatherFailed = false
        // Şehir değiştirdikçe eskiler birikmesin.
        weather = weather.filter { now.timeIntervalSince($0.value.fetched) < 86400 }
        weather[city.id] = new
        save()
    }

    func searchCity(_ name: String) async -> [City] {
        struct Reply: Decodable {
            struct Place: Decodable { let name: String; let latitude, longitude: Double; let timezone, country, admin1: String? }
            let results: [Place]?
        }
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "8"), .init(name: "language", value: "tr")]
        guard name.count > 1, let (data, _) = try? await load(c.url!), let r = try? JSONDecoder().decode(Reply.self, from: data) else { return [] }
        return (r.results ?? []).map { p in
            City(name: p.name, region: [p.admin1 == p.name ? nil : p.admin1, p.country].compactMap(\.self).joined(separator: ", "),
                 latitude: p.latitude, longitude: p.longitude, timeZone: p.timezone ?? "Europe/Istanbul")
        }
    }

    private func save() { try? file?.save(Saved(tables: tables, ratesChecked: ratesChecked, weather: weather)) }

    // Çerez taşımayan, diske bir şey yazmayan bağlantı.
    private static let session = URLSession(configuration: .ephemeral)

    static func fetch(_ url: URL) async throws -> (Data, Int) {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: r)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 200)
    }
}
