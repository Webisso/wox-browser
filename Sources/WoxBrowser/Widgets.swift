import SwiftUI
import UniformTypeIdentifiers

/// Yeni sekmeye konabilen küçük kutular.
enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case clockDigital, clockAnalog, clockFlip, clockWorld
    case weatherNow, weatherHours, weatherDays, weatherDetail
    case moneyList, moneySingle, moneyConverter, moneyTrend
    case calendarDay, calendarMonth, calendarWeek, calendarYear
    var id: Self { self }

    enum Group: String, CaseIterable, Identifiable {
        case clock = "Saat", weather = "Hava Durumu", money = "Döviz", calendar = "Takvim"
        var id: Self { self }
        var kinds: [WidgetKind] { WidgetKind.allCases.filter { $0.group == self } }
    }

    var group: Group {
        switch self {
        case .clockDigital, .clockAnalog, .clockFlip, .clockWorld: .clock
        case .weatherNow, .weatherHours, .weatherDays, .weatherDetail: .weather
        case .moneyList, .moneySingle, .moneyConverter, .moneyTrend: .money
        case .calendarDay, .calendarMonth, .calendarWeek, .calendarYear: .calendar
        }
    }

    var name: String {
        switch self {
        case .clockDigital: "Dijital"
        case .clockAnalog: "Analog"
        case .clockFlip: "Kartlı"
        case .clockWorld: "Dünya saatleri"
        case .weatherNow: "Şu an"
        case .weatherHours: "Saatlik"
        case .weatherDays: "5 günlük"
        case .weatherDetail: "Ayrıntılı"
        case .moneyList: "Kur listesi"
        case .moneySingle: "Tek kur"
        case .moneyConverter: "Çevirici"
        case .moneyTrend: "Son günler"
        case .calendarDay: "Bugün"
        case .calendarMonth: "Ay"
        case .calendarWeek: "Hafta"
        case .calendarYear: "Yıl"
        }
    }

    var isWide: Bool {
        switch self {
        case .clockDigital, .clockFlip, .clockWorld, .weatherHours, .weatherDays, .weatherDetail, .moneyConverter, .moneyTrend, .calendarWeek: true
        default: false
        }
    }

    static let side: CGFloat = 164, gap: CGFloat = 14
    var width: CGFloat { isWide ? Self.side * 2 + Self.gap : Self.side }
}

/// Widget'ların ortak seçenekleri. Her profilin kendisininkidir.
struct WidgetOptions: Codable, Equatable {
    var is24Hour = true
    var showsSeconds = true
    /// Saat dilimi kimlikleri.
    var worldClocks = ["Europe/London", "America/New_York", "Asia/Tokyo"]
    var city: City?
    var usesFahrenheit = false
    /// Fiyatların yazıldığı para birimi.
    var base = "TRY"
    /// Gösterilen para birimleri; ilki "Tek kur" ve "Son günler"de kullanılır.
    var currencies = ["USD", "EUR", "GBP"]
    var startsOnSunday = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        is24Hour = read(.is24Hour, is24Hour)
        showsSeconds = read(.showsSeconds, showsSeconds)
        worldClocks = read(.worldClocks, worldClocks)
        city = (try? c.decodeIfPresent(City.self, forKey: .city)) ?? nil
        usesFahrenheit = read(.usesFahrenheit, usesFahrenheit)
        base = read(.base, base)
        currencies = read(.currencies, currencies)
        startsOnSunday = read(.startsOnSunday, startsOnSunday)
    }

    /// Ana para birimi listede kendisiyle karşılaştırılmaz.
    var shownCurrencies: [String] {
        let list = currencies.filter { $0 != base }
        return list.isEmpty ? [base == "TRY" ? "USD" : "TRY"] : list
    }

    func temperature(_ celsius: Double) -> String { "\(Int((usesFahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()))°" }

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Self.turkish
        c.firstWeekday = startsOnSunday ? 1 : 2
        return c
    }

    static let turkish = Locale(identifier: "tr_TR")

    func time(_ date: Date, in zone: TimeZone = .autoupdatingCurrent) -> (hour: String, minute: String, second: String, half: String) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.hour, .minute, .second], from: date), h = p.hour ?? 0
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        return (two(is24Hour ? h : (h + 11) % 12 + 1), two(p.minute), two(p.second), is24Hour ? "" : h < 12 ? "ÖÖ" : "ÖS")
    }

    static let currencyNames = [
        "TRY": "Türk lirası", "USD": "ABD doları", "EUR": "Euro", "GBP": "İngiliz sterlini", "CHF": "İsviçre frangı", "JPY": "Japon yeni",
        "CAD": "Kanada doları", "AUD": "Avustralya doları", "SEK": "İsveç kronu", "NOK": "Norveç kronu", "DKK": "Danimarka kronu", "SAR": "Suudi riyali",
        "KWD": "Kuveyt dinarı", "RUB": "Rus rublesi", "CNY": "Çin yuanı", "RON": "Rumen leyi", "BGN": "Bulgar levası", "AZN": "Azerbaycan manatı",
        "QAR": "Katar riyali", "AED": "BAE dirhemi", "KRW": "Güney Kore wonu", "PKR": "Pakistan rupisi", "KZT": "Kazak tengesi", "IRR": "İran riyali",
    ]
    static let currencyOrder = ["TRY", "USD", "EUR", "GBP", "CHF", "JPY", "CAD", "AUD", "SEK", "NOK", "DKK", "SAR", "KWD", "AED", "QAR", "AZN", "RUB", "CNY", "KRW", "RON", "KZT", "PKR"]
    static func symbol(_ code: String) -> String { ["TRY": "₺", "USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥", "CNY": "¥", "RUB": "₽", "KRW": "₩"][code] ?? code }

    /// Küçük değerlerde daha çok basamak.
    static func money(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(v < 1 ? 4 : v < 100_000 ? 2 : 0)).locale(turkish))
    }

    static func zoneName(_ id: String) -> String {
        if let known = zones.first(where: { $0.id == id }) { return known.name }
        return id.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? id
    }

    static let zones: [(id: String, name: String)] = [
        ("Europe/Istanbul", "İstanbul"), ("Europe/London", "Londra"), ("Europe/Berlin", "Berlin"), ("Europe/Paris", "Paris"), ("Europe/Amsterdam", "Amsterdam"),
        ("Europe/Madrid", "Madrid"), ("Europe/Rome", "Roma"), ("Europe/Athens", "Atina"), ("Europe/Moscow", "Moskova"), ("Asia/Baku", "Bakü"), ("Asia/Dubai", "Dubai"),
        ("Asia/Riyadh", "Riyad"), ("Asia/Kolkata", "Yeni Delhi"), ("Asia/Singapore", "Singapur"), ("Asia/Shanghai", "Şanghay"), ("Asia/Seoul", "Seul"), ("Asia/Tokyo", "Tokyo"),
        ("Australia/Sydney", "Sidney"), ("America/New_York", "New York"), ("America/Toronto", "Toronto"), ("America/Chicago", "Chicago"), ("America/Los_Angeles", "Los Angeles"),
        ("America/Sao_Paulo", "São Paulo"), ("Africa/Cairo", "Kahire"),
    ]
}

/// Sığdıkça yan yana dizip her satırı ortalar.
nonisolated struct CenteredFlow: Layout {
    var gap: CGFloat = 14

    private func rows(_ width: CGFloat, _ views: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(Int, CGSize)]] = [], used: CGFloat = 0
        for (i, v) in views.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if rows.isEmpty || used + gap + s.width > width { rows.append([]); used = -gap }
            rows[rows.count - 1].append((i, s))
            used += gap + s.width
        }
        return rows
    }

    private func height(_ row: [(index: Int, size: CGSize)]) -> CGFloat { row.map(\.size.height).max() ?? 0 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 760, rows = rows(width, subviews)
        return CGSize(width: width, height: rows.reduce(0) { $0 + height($1) } + gap * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - (row.reduce(0) { $0 + $1.size.width } + gap * CGFloat(row.count - 1)) / 2
            for (i, s) in row {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
                x += s.width + gap
            }
            y += height(row) + gap
        }
    }
}

/// Yeni sekmedeki widget'lar; sürüklenerek sıralanır.
struct WidgetBoard: View {
    let start: StartStore
    @Environment(ProfileManager.self) private var manager
    @State private var target: WidgetKind?

    var body: some View {
        let kinds = start.design.widgets
        CenteredFlow {
            ForEach(kinds) { kind in
                WidgetCard(kind: kind, options: start.design.widgetOptions, data: manager.widgets)
                    .overlay { if target == kind { RoundedRectangle(cornerRadius: 20).strokeBorder(.tint, lineWidth: 2) } }
                    .onDrag { NSItemProvider(object: kind.rawValue as NSString) }
                    .dropDestination(for: String.self) { items, _ in drop(items.first, on: kind) } isTargeted: { on in
                        if on { target = kind } else if target == kind { target = nil }
                    }
                    .contextMenu {
                        Button("Widget Ayarları…") { manager.showSettings(.widgets) }
                        Button("Kaldır") { withAnimation(.snappy(duration: 0.2)) { start.design.widgets.removeAll { $0 == kind } } }
                    }
            }
        }
        .frame(maxWidth: WidgetKind.side * 4 + WidgetKind.gap * 3)
        .modifier(WidgetRefresh(kinds: kinds, city: start.design.widgetOptions.city, data: manager.widgets))
    }

    private func drop(_ raw: String?, on kind: WidgetKind) -> Bool {
        guard let moved = raw.flatMap(WidgetKind.init), let from = start.design.widgets.firstIndex(of: moved), let to = start.design.widgets.firstIndex(of: kind), from != to else { return false }
        withAnimation(.snappy(duration: 0.2)) { start.design.widgets.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
        return true
    }
}

/// Ekrandaki widget'ların verisini taze tutar; görünmeyince durur.
struct WidgetRefresh: ViewModifier {
    let kinds: [WidgetKind]
    let city: City?
    let data: WidgetData

    func body(content: Content) -> some View {
        let groups = Set(kinds.map(\.group)), wantsRates = groups.contains(.money), wantsWeather = groups.contains(.weather)
        content.task(id: "\(wantsRates)|\(wantsWeather)|\(city?.id ?? "")") {
            while !Task.isCancelled, wantsRates || (wantsWeather && city != nil) {
                async let rates: Void = wantsRates ? data.refreshRates() : ()
                if wantsWeather, let city { await data.refreshWeather(city) }
                await rates
                try? await Task.sleep(for: .seconds(130))
            }
        }
    }
}

/// Bir widget ve kutusu.
struct WidgetCard: View {
    let kind: WidgetKind
    let options: WidgetOptions
    let data: WidgetData

    var body: some View {
        Group {
            switch kind.group {
            case .clock: ClockWidget(kind: kind, options: options)
            case .calendar: CalendarWidget(kind: kind, options: options)
            case .weather: WeatherWidget(kind: kind, options: options, data: data)
            case .money: MoneyWidget(kind: kind, options: options, data: data)
            }
        }
        .padding(16)
        .frame(width: kind.width, height: WidgetKind.side)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 20))
        .contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(kind.group.rawValue): \(kind.name)")
    }
}

// MARK: Saat

private struct ClockWidget: View {
    let kind: WidgetKind
    let options: WidgetOptions

    var body: some View {
        // Saniye gösterilmiyorsa dakikada bir çizilir.
        let seconds = kind == .clockAnalog || (options.showsSeconds && kind != .clockWorld)
        if seconds {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down)), by: 1)) { face($0.date) }
        } else {
            TimelineView(.everyMinute) { face($0.date) }
        }
    }

    @ViewBuilder private func face(_ now: Date) -> some View {
        let t = options.time(now)
        switch kind {
        case .clockAnalog: AnalogClock(date: now, showsSeconds: options.showsSeconds)
        case .clockFlip:
            HStack(spacing: 8) {
                card(t.hour)
                card(t.minute)
                if options.showsSeconds { card(t.second) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) { Text(t.half).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
        case .clockWorld:
            HStack(spacing: 6) {
                ForEach(options.worldClocks.prefix(4), id: \.self) { id in
                    let zone = TimeZone(identifier: id) ?? .current, z = options.time(now, in: zone)
                    VStack(spacing: 7) {
                        AnalogClock(date: now, zone: zone, showsSeconds: false, isSmall: true).frame(width: 58, height: 58)
                        Text(WidgetOptions.zoneName(id)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        Text("\(z.hour):\(z.minute)\(z.half.isEmpty ? "" : " ")\(z.half)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        default:
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(t.hour):\(t.minute)").font(.system(size: 66, weight: .light, design: .rounded)).monospacedDigit()
                    if options.showsSeconds || !options.is24Hour {
                        Text(options.showsSeconds ? t.second : t.half).font(.system(size: 22, weight: .regular, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Text(now.formatted(.dateTime.day().month(.wide).weekday(.wide).locale(WidgetOptions.turkish))).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func card(_ text: String) -> some View {
        Text(text).font(.system(size: options.showsSeconds ? 52 : 68, weight: .bold, design: .rounded)).monospacedDigit()
            .contentTransition(.numericText()).animation(.snappy(duration: 0.3), value: text)
            .frame(maxWidth: .infinity).frame(height: 104)
            .background(.quaternary, in: .rect(cornerRadius: 14))
            .overlay { Rectangle().fill(.background.opacity(0.5)).frame(height: 1.5) }
    }
}

private struct AnalogClock: View {
    let date: Date
    var zone = TimeZone.autoupdatingCurrent
    let showsSeconds: Bool
    var isSmall = false

    var body: some View {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.hour, .minute, .second], from: date)
        let s = Double(p.second ?? 0), m = Double(p.minute ?? 0), h = Double(p.hour ?? 0)
        return Canvas { g, size in
            let r = min(size.width, size.height) / 2, center = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ turn: Double, _ length: CGFloat) -> CGPoint {
                CGPoint(x: center.x + sin(turn * 2 * .pi) * length, y: center.y - cos(turn * 2 * .pi) * length)
            }
            func hand(_ turn: Double, _ length: CGFloat, _ width: CGFloat, _ style: GraphicsContext.Shading, tail: CGFloat = 0) {
                var line = Path()
                line.move(to: point(turn, -tail))
                line.addLine(to: point(turn, length))
                g.stroke(line, with: style, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            g.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)), with: .style(.quaternary))
            for i in 0..<(isSmall ? 12 : 60) {
                let isHour = isSmall || i % 5 == 0, turn = Double(i) / (isSmall ? 12 : 60)
                var tick = Path()
                tick.move(to: point(turn, r * 0.92))
                tick.addLine(to: point(turn, r * (isHour ? 0.8 : 0.87)))
                g.stroke(tick, with: .style(isHour ? .primary : .tertiary), style: StrokeStyle(lineWidth: isSmall ? 1 : isHour ? 2 : 1, lineCap: .round))
            }
            hand((h.truncatingRemainder(dividingBy: 12) + m / 60) / 12, r * 0.5, isSmall ? 2.5 : 5, .style(.primary))
            hand((m + s / 60) / 60, r * 0.74, isSmall ? 2 : 3.5, .style(.primary))
            if showsSeconds { hand(s / 60, r * 0.8, 1.5, .color(.orange), tail: r * 0.16) }
            let dot = isSmall ? 2.0 : 4.0
            g.fill(Path(ellipseIn: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2)), with: .color(.orange))
        }
        .accessibilityElement()
        .accessibilityLabel(String(format: "%02d:%02d", Int(h), Int(m)))
    }
}

// MARK: Takvim

struct CalendarWidget: View {
    let kind: WidgetKind
    let options: WidgetOptions

    var body: some View { TimelineView(.everyMinute) { page($0.date) } }

    private func text(_ d: Date, _ f: Date.FormatStyle) -> String { d.formatted(f.locale(WidgetOptions.turkish)) }

    @ViewBuilder private func page(_ now: Date) -> some View {
        let cal = options.calendar
        switch kind {
        case .calendarMonth: month(now, cal)
        case .calendarWeek: week(now, cal)
        case .calendarYear: year(now, cal)
        default:
            VStack(spacing: 0) {
                Text(text(now, .dateTime.weekday(.wide))).font(.system(size: 15, weight: .semibold)).foregroundStyle(.red)
                Text("\(cal.component(.day, from: now))").font(.system(size: 72, weight: .medium, design: .rounded)).monospacedDigit().frame(height: 82)
                Text(text(now, .dateTime.month(.wide).year())).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Ayın günleri; ilk satırdaki boşluklar `nil`.
    static func cells(_ now: Date, _ cal: Calendar) -> [Int?] {
        let first = cal.dateInterval(of: .month, for: now)!.start
        let blanks = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: blanks) + cal.range(of: .day, in: .month, for: now)!.map { $0 }
    }

    private static func dayNames(_ cal: Calendar) -> [String] {
        let names = ["Pa", "Pt", "Sa", "Ça", "Pe", "Cu", "Ct"]
        return (0..<7).map { names[(cal.firstWeekday - 1 + $0) % 7] }
    }

    private func month(_ now: Date, _ cal: Calendar) -> some View {
        let today = cal.component(.day, from: now), cells = Self.cells(now, cal), names = Self.dayNames(cal)
        return VStack(spacing: 5) {
            Text(text(now, .dateTime.month(.wide).year())).font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 3)
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { ForEach(names, id: \.self) { Text($0).font(.system(size: 9)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 14) } }
                ForEach(0..<(cells.count + 6) / 7, id: \.self) { r in
                    GridRow {
                        ForEach(0..<7, id: \.self) { c in
                            let day = cells[safe: r * 7 + c] ?? nil
                            Text(day.map(String.init) ?? "").font(.system(size: 10, weight: day == today ? .bold : .regular)).monospacedDigit()
                                .foregroundStyle(day == today ? .white : .primary)
                                .frame(width: 18, height: 16)
                                .background { if day == today { Capsule().fill(.red) } }
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func week(_ now: Date, _ cal: Calendar) -> some View {
        let start = cal.dateInterval(of: .weekOfYear, for: now)!.start, names = Self.dayNames(cal)
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(text(now, .dateTime.month(.wide).year())).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(isoWeek(now)). hafta").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let day = cal.date(byAdding: .day, value: i, to: start)!, isToday = cal.isDate(day, inSameDayAs: now)
                    VStack(spacing: 9) {
                        Text(names[i]).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text("\(cal.component(.day, from: day))").font(.system(size: 16, weight: isToday ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(isToday ? .white : .primary).frame(width: 34, height: 34).background { if isToday { Circle().fill(.red) } }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func isoWeek(_ d: Date) -> Int { Calendar(identifier: .iso8601).component(.weekOfYear, from: d) }

    private func year(_ now: Date, _ cal: Calendar) -> some View {
        let year = cal.dateInterval(of: .year, for: now)!, total = cal.range(of: .day, in: .year, for: now)!.count
        let day = cal.dateComponents([.day], from: year.start, to: now).day! + 1, part = Double(day) / Double(total)
        return ZStack {
            Circle().stroke(.quaternary, lineWidth: 11)
            Circle().trim(from: 0, to: part).stroke(.tint, style: StrokeStyle(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text(String(cal.component(.year, from: now))).font(.system(size: 12)).foregroundStyle(.secondary)
                Text("%\(Int(part * 100))").font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(total == day ? "son gün" : "\(total - day) gün kaldı").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(5)
    }
}

// MARK: Hava durumu

private struct WeatherWidget: View {
    let kind: WidgetKind
    let options: WidgetOptions
    let data: WidgetData
    @Environment(ProfileManager.self) private var manager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let city = options.city {
            if let w = data.weather[city.id] {
                TimelineView(.everyMinute) { view(w, city, $0.date) }
            } else if data.weatherFailed {
                WidgetNote(symbol: "wifi.slash", text: "Hava durumu alınamadı")
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        } else {
            Button { manager.showSettings(.widgets) } label: { WidgetNote(symbol: "location", text: "Şehir seç") }.buttonStyle(.plain)
        }
    }

    private func icon(_ code: Int, _ isDay: Bool, _ size: CGFloat) -> some View {
        Image(systemName: Weather.look(code, isDay: isDay).symbol).symbolRenderingMode(.multicolor).font(.system(size: size))
            // Beyaz bulut açık zeminde kaybolmasın.
            .shadow(color: .black.opacity(scheme == .light ? 0.35 : 0), radius: 1.2).frame(height: size * 1.25)
    }

    private func label(_ d: Date, _ w: Weather, _ f: Date.FormatStyle) -> String {
        var f = f.locale(WidgetOptions.turkish)
        f.timeZone = TimeZone(identifier: w.timeZone) ?? .current
        return d.formatted(f)
    }

    private func clock(_ d: Date, _ w: Weather) -> String {
        let t = options.time(d, in: TimeZone(identifier: w.timeZone) ?? .current)
        return "\(t.hour):\(t.minute)"
    }

    /// Eski veri açıkken bile bugün ilk sırada kalsın.
    private func days(_ w: Weather, _ now: Date) -> [Weather.Day] { w.days.filter { $0.date.addingTimeInterval(86400) > now } }

    @ViewBuilder private func view(_ w: Weather, _ city: City, _ now: Date) -> some View {
        let days = days(w, now), look = Weather.look(w.code, isDay: w.isDay)
        switch kind {
        case .weatherHours:
            VStack(alignment: .leading, spacing: 0) {
                head(w, city)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(w.hours.filter { $0.time > now }.prefix(6), id: \.time) { h in
                        VStack(spacing: 5) {
                            Text(options.time(h.time, in: TimeZone(identifier: w.timeZone) ?? .current).hour).font(.system(size: 11)).foregroundStyle(.secondary)
                            icon(h.code, h.isDay, 17)
                            Text(options.temperature(h.temperature)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        case .weatherDays:
            let shown = Array(days.prefix(5)), low = shown.map(\.low).min() ?? 0, high = max(shown.map(\.high).max() ?? 1, low + 1)
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.date) { i, d in
                    HStack(spacing: 10) {
                        Text(i == 0 ? "Bugün" : label(d.date.addingTimeInterval(43200), w, .dateTime.weekday(.abbreviated))).font(.system(size: 12, weight: .medium)).frame(width: 44, alignment: .leading)
                        icon(d.code, true, 14).frame(width: 24)
                        Text(options.temperature(d.low)).foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                        GeometryReader { g in
                            let scale = g.size.width / (high - low)
                            Capsule().fill(.quaternary)
                            Capsule().fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(6, (d.high - d.low) * scale)).offset(x: (d.low - low) * scale)
                        }
                        .frame(height: 5)
                        Text(options.temperature(d.high)).frame(width: 30, alignment: .trailing)
                    }
                    .font(.system(size: 12)).monospacedDigit().frame(maxHeight: .infinity)
                }
            }
        case .weatherDetail:
            VStack(alignment: .leading, spacing: 0) {
                head(w, city)
                Spacer(minLength: 0)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    GridRow {
                        fact("thermometer.medium", "Hissedilen", options.temperature(w.feelsLike))
                        fact("humidity", "Nem", "%\(Int(w.humidity.rounded()))")
                    }
                    GridRow {
                        fact("wind", "Rüzgâr", "\(Int(w.wind.rounded())) km/sa")
                        if let d = days.first { fact(now < d.sunrise || now > d.sunset ? "sunrise" : "sunset", now < d.sunrise || now > d.sunset ? "Doğuş" : "Batış", clock(now > d.sunset ? (days[safe: 1] ?? d).sunrise : now < d.sunrise ? d.sunrise : d.sunset, w)) }
                    }
                }
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                Text(city.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack(alignment: .center) {
                    Text(options.temperature(w.temperature)).font(.system(size: 46, weight: .light, design: .rounded)).monospacedDigit()
                    Spacer(minLength: 0)
                    icon(w.code, w.isDay, 28)
                }
                Spacer(minLength: 0)
                Text(look.name).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
                if let d = days.first { Text("\(options.temperature(d.high)) / \(options.temperature(d.low))").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func head(_ w: Weather, _ city: City) -> some View {
        HStack(spacing: 10) {
            icon(w.code, w.isDay, 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(city.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(Weather.look(w.code, isDay: w.isDay).name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(options.temperature(w.temperature)).font(.system(size: 34, weight: .light, design: .rounded)).monospacedDigit()
        }
    }

    private func fact(_ symbol: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.system(size: 12)).lineLimit(1).frame(maxWidth: .infinity)
    }
}

private struct WidgetNote: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(.tint)
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
    }
}

// MARK: Döviz

struct MoneyWidget: View {
    let kind: WidgetKind
    let options: WidgetOptions
    let data: WidgetData
    @State private var amount = "100"
    @State private var from: String?
    @State private var isReversed = false

    var body: some View {
        if let table = data.latest {
            view(table)
        } else if data.ratesFailed {
            WidgetNote(symbol: "wifi.slash", text: "Kurlar alınamadı")
        } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }

    private var base: String { options.base }

    /// Bir önceki iş gününe göre yüzde değişim.
    private func change(_ code: String, _ table: RateTable) -> Double? {
        guard let now = table.value(code, in: base), let old = data.previous?.value(code, in: base), old > 0 else { return nil }
        return (now / old - 1) * 100
    }

    private func arrow(_ c: Double, size: CGFloat = 11) -> some View {
        let isFlat = abs(c) < 0.005
        return HStack(spacing: 2) {
            if !isFlat { Image(systemName: c > 0 ? "arrow.up" : "arrow.down").font(.system(size: size - 2.5, weight: .bold)) }
            Text("%\(abs(c).formatted(.number.precision(.fractionLength(2)).locale(WidgetOptions.turkish)))").font(.system(size: size)).monospacedDigit()
        }
        .foregroundStyle(isFlat ? AnyShapeStyle(.secondary) : AnyShapeStyle(c > 0 ? .green : .red))
        .accessibilityLabel(isFlat ? "değişmedi" : c > 0 ? "yükseldi" : "düştü")
    }

    private func price(_ code: String, _ table: RateTable) -> String { table.value(code, in: base).map(WidgetOptions.money) ?? "–" }

    @ViewBuilder private func view(_ table: RateTable) -> some View {
        let first = options.shownCurrencies[0]
        switch kind {
        case .moneySingle:
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(first).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if let c = change(first, table) { arrow(c) }
                }
                Spacer(minLength: 0)
                Text("\(price(first, table)) \(WidgetOptions.symbol(base))").font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(WidgetOptions.currencyNames[first] ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if base == "TRY", let r = table.rates[first] {
                    Text("Alış \(WidgetOptions.money(r.buying))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                } else { stamp(table) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .moneyConverter: converter(table)
        case .moneyTrend: trend(first, table)
        default:
            VStack(spacing: 0) {
                ForEach(options.shownCurrencies.prefix(4), id: \.self) { code in
                    HStack(spacing: 6) {
                        Text(code).font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 2)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(price(code, table)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                            if let c = change(code, table), options.shownCurrencies.count < 4 { arrow(c, size: 10) }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                stamp(table).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func stamp(_ table: RateTable) -> some View { Text("TCMB · \(table.date)").font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1) }

    // MARK: Çevirici

    static func number(_ text: String) -> Double? {
        // "1.250,50" ve "12.5" ikisi de okunur.
        let t = text.filter { !$0.isWhitespace }
        let dots = t.count { $0 == "." }, isThousands = t.contains(",") || dots > 1 || (dots == 1 && t.split(separator: ".").last?.count == 3 && !t.hasPrefix("0."))
        return Double((isThousands ? t.replacing(".", with: "") : t).replacing(",", with: "."))
    }

    private func converter(_ table: RateTable) -> some View {
        let code = from.flatMap { $0 == base ? nil : $0 } ?? options.shownCurrencies[0]
        let a = isReversed ? base : code, b = isReversed ? code : base
        let result = Self.number(amount).flatMap { n in table.value(a, in: b).map { n * $0 } }
        let codes = WidgetOptions.currencyOrder.filter { $0 != base && ($0 == "TRY" || table.rates[$0] != nil) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Tutar", text: $amount).labelsHidden().textFieldStyle(.plain).font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit()
                unit(a, code, codes)
            }
            .padding(.horizontal, 12).frame(height: 42).background(.quaternary, in: .rect(cornerRadius: 11))
            HStack(spacing: 10) {
                Text(result.map(WidgetOptions.money) ?? "–").font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).textSelection(.enabled)
                Spacer(minLength: 0)
                unit(b, code, codes)
            }
            .padding(.horizontal, 12).frame(height: 42)
            HStack {
                stamp(table)
                Spacer()
                Button { isReversed.toggle() } label: { Label("Yön değiştir", systemImage: "arrow.up.arrow.down").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(.tint)
            }
        }
    }

    @ViewBuilder private func unit(_ shown: String, _ code: String, _ codes: [String]) -> some View {
        if shown == code {
            Menu {
                ForEach(codes, id: \.self) { c in Button("\(c) · \(WidgetOptions.currencyNames[c] ?? c)") { from = c } }
            } label: {
                HStack(spacing: 4) { Text(shown); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)) }.font(.system(size: 14, weight: .semibold)).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        } else { Text(shown).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary) }
    }

    // MARK: Son günler

    private func trend(_ code: String, _ table: RateTable) -> some View {
        let points = data.tables.compactMap { t in t.value(code, in: base).map { (t.date, $0) } }, values = points.map(\.1)
        let low = values.min() ?? 0, high = values.max() ?? 1, span = max(high - low, high * 0.0005), total = values.count > 1 ? (values.last! / values[0] - 1) * 100 : 0
        let color = total >= 0 ? Color.green : .red
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(code)/\(base)").font(.system(size: 14, weight: .semibold))
                Text(price(code, table)).font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
                Spacer()
                if values.count > 1 { arrow(total, size: 12) }
            }
            if values.count > 1 {
                GeometryReader { g in
                    let spots = values.enumerated().map { i, v in
                        CGPoint(x: g.size.width * CGFloat(i) / CGFloat(values.count - 1), y: 4 + (g.size.height - 8) * (1 - (v - low) / span))
                    }
                    Path { p in p.addLines(spots); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); p.addLine(to: CGPoint(x: 0, y: g.size.height)); p.closeSubpath() }
                        .fill(LinearGradient(colors: [color.opacity(0.3), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { $0.addLines(spots) }.stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    Circle().fill(color).frame(width: 7, height: 7).position(spots.last!)
                }
                .accessibilityHidden(true)
            } else { Spacer() }
            HStack {
                Text(points.first.map { String($0.0.prefix(5)) } ?? "")
                Spacer()
                Text("TCMB · \(table.date)")
            }
            .font(.system(size: 9.5)).foregroundStyle(.tertiary)
        }
    }
}
