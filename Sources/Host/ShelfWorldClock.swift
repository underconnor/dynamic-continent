import Foundation

struct ShelfWorldClock: Equatable, Hashable {
    let id: UUID
    let zoneIdentifier: String
    let cityIdentifier: String?

    init?(id: UUID = UUID(), zoneIdentifier: String, cityIdentifier: String? = nil) {
        guard TimeZone(identifier: zoneIdentifier) != nil else { return nil }
        if let cityIdentifier, cityIdentifier.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression) == nil { return nil }
        self.id = id
        self.zoneIdentifier = zoneIdentifier
        self.cityIdentifier = cityIdentifier
    }

    var timeZone: TimeZone { TimeZone(identifier: zoneIdentifier) ?? .gmt }

    var cityName: String { ShelfWorldClockCity.name(for: zoneIdentifier, city: cityIdentifier, language: .current) }

    var pickerSelection: String { cityIdentifier ?? zoneIdentifier }

    static func offset(for timeZone: TimeZone, at date: Date) -> String {
        let minutes = timeZone.secondsFromGMT(for: date) / 60
        guard minutes != 0 else { return "UTC" }
        let absolute = abs(minutes)
        let sign = minutes < 0 ? "-" : "+"
        return String(format: "UTC%@%02d:%02d", sign, absolute / 60, absolute % 60)
    }

    static func setZone(_ zoneIdentifier: String, cityIdentifier: String? = nil, for original: ShelfWorldClock?,
                        in widgets: [NotchShelfWidget]) -> [NotchShelfWidget]? {
        guard let clock = ShelfWorldClock(id: original?.id ?? UUID(),
                                          zoneIdentifier: zoneIdentifier, cityIdentifier: cityIdentifier) else { return nil }
        guard let original else { return widgets + [.worldClock(clock)] }
        guard let index = widgets.firstIndex(where: { $0.worldClock?.id == original.id }) else { return nil }
        var result = widgets
        result[index] = .worldClock(clock)
        return result
    }
}

struct ShelfWorldClockCity: Identifiable {
    private struct Names: Decodable {
        let country: String
        let ko: String?
        let en: String?
        let aliases: [String]?
    }

    private struct AlternateCity {
        let id: String
        let zone: String
        let en: String
        let ko: String
        var searchTerms = ""

        func name(language: DCLanguage) -> String { language.languageCode == "ko" ? ko : en }
    }

    private static let alternateCities: [AlternateCity] = [
        .init(id: "busan", zone: "Asia/Seoul", en: "Busan", ko: "부산", searchTerms: "Pusan"),
        .init(id: "incheon", zone: "Asia/Seoul", en: "Incheon", ko: "인천"),
        .init(id: "jeju", zone: "Asia/Seoul", en: "Jeju", ko: "제주"),
        .init(id: "osaka", zone: "Asia/Tokyo", en: "Osaka", ko: "오사카"),
        .init(id: "kyoto", zone: "Asia/Tokyo", en: "Kyoto", ko: "교토"),
        .init(id: "sapporo", zone: "Asia/Tokyo", en: "Sapporo", ko: "삿포로"),
        .init(id: "beijing", zone: "Asia/Shanghai", en: "Beijing", ko: "베이징", searchTerms: "Peking 북경"),
        .init(id: "shenzhen", zone: "Asia/Shanghai", en: "Shenzhen", ko: "선전", searchTerms: "심천"),
        .init(id: "guangzhou", zone: "Asia/Shanghai", en: "Guangzhou", ko: "광저우", searchTerms: "Canton 광주"),
        .init(id: "san-francisco", zone: "America/Los_Angeles", en: "San Francisco", ko: "샌프란시스코", searchTerms: "SF Bay Area"),
        .init(id: "seattle", zone: "America/Los_Angeles", en: "Seattle", ko: "시애틀"),
        .init(id: "las-vegas", zone: "America/Los_Angeles", en: "Las Vegas", ko: "라스베이거스", searchTerms: "라스베가스"),
        .init(id: "boston", zone: "America/New_York", en: "Boston", ko: "보스턴"),
        .init(id: "miami", zone: "America/New_York", en: "Miami", ko: "마이애미"),
        .init(id: "washington-dc", zone: "America/New_York", en: "Washington, D.C.", ko: "워싱턴 D.C."),
        .init(id: "mumbai", zone: "Asia/Kolkata", en: "Mumbai", ko: "뭄바이", searchTerms: "Bombay 봄베이"),
        .init(id: "new-delhi", zone: "Asia/Kolkata", en: "New Delhi", ko: "뉴델리", searchTerms: "Delhi 델리"),
    ]

    private static let names: [String: Names] = {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Localization"),
              let data = try? Data(contentsOf: directory.appendingPathComponent("WorldClockCities.json")),
              let names = try? JSONDecoder().decode([String: Names].self, from: data) else { return [:] }
        return names
    }()

    private static let suggestions = [
        "Etc/UTC", "Asia/Seoul", "Asia/Tokyo", "America/New_York", "America/Los_Angeles",
        "Europe/London", "Europe/Paris", "Asia/Shanghai", "Asia/Singapore", "Australia/Sydney",
    ]

    private static let additionalSearchTerms = [
        "Etc/UTC": "GMT Zulu 협정 세계시 그리니치",
        "Asia/Seoul": "KST South Korea Korea 한국",
        "Asia/Tokyo": "JST 도쿄 동경",
        "Asia/Shanghai": "China CST 상해",
        "America/New_York": "NYC eastern ET EST EDT",
        "America/Los_Angeles": "LA 엘에이 Pacific PT PST PDT",
        "America/Chicago": "central CT CST CDT",
        "America/Denver": "mountain MT MST MDT",
        "Europe/London": "UK United Kingdom Britain GMT BST 영국",
        "Asia/Kolkata": "IST 인도 콜카타 Calcutta",
        "Asia/Calcutta": "IST 인도 콜카타 Kolkata",
        "Europe/Kyiv": "Kiev 키이우 키예프",
        "Europe/Kiev": "Kyiv 키이우 키예프",
    ]

    let id: String
    let zoneIdentifier: String
    let cityIdentifier: String?
    let title: String
    let detail: String
    private let searchText: String

    static func name(for identifier: String, city: String? = nil, language: DCLanguage) -> String {
        if let city, let alternative = alternateCities.first(where: { $0.id == city && $0.zone == identifier }) {
            return alternative.name(language: language)
        }
        if isFixedOffset(identifier), let zone = TimeZone(identifier: identifier) {
            return ShelfWorldClock.offset(for: zone, at: .now)
        }
        let localized = language.languageCode == "ko" ? names[identifier]?.ko : names[identifier]?.en
        return localized ?? identifier.split(separator: "/").last
            .map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
    }

    static func choices(language: DCLanguage = .current, including existing: String? = nil, at date: Date = .now) -> [Self] {
        let english = Locale(identifier: "en_US")
        let korean = Locale(identifier: "ko_KR")
        let fixedOffsets = (-12...14).filter { $0 != 0 }.map {
            "Etc/GMT" + ($0 < 0 ? "+" : "-") + String(abs($0))
        }
        var identifiers = Set(TimeZone.knownTimeZoneIdentifiers).union(names.keys).union(fixedOffsets)
        identifiers.remove("GMT")
        identifiers.remove("Etc/GMT")
        identifiers.insert("Etc/UTC")
        // Prefer the modern city spellings when the system supports them.
        for (obsolete, current) in [("Asia/Calcutta", "Asia/Kolkata"), ("Europe/Kiev", "Europe/Kyiv"),
                                   ("Pacific/Ponape", "Pacific/Pohnpei"), ("Pacific/Truk", "Pacific/Chuuk"),
                                   ("Asia/Katmandu", "Asia/Kathmandu"), ("Asia/Rangoon", "Asia/Yangon"),
                                   ("America/Godthab", "America/Nuuk"), ("Pacific/Enderbury", "Pacific/Kanton")] {
            if TimeZone(identifier: current) != nil {
                identifiers.remove(obsolete)
                identifiers.insert(current)
            }
        }
        if let existing { identifiers.insert(existing) }

        func makeChoice(identifier: String, alternate: AlternateCity? = nil) -> Self? {
            guard let zone = TimeZone(identifier: identifier) else { return nil }
            let metadata = names[identifier]
            let enCountry = metadata.flatMap { english.localizedString(forRegionCode: $0.country) }
            let koCountry = metadata.flatMap { korean.localizedString(forRegionCode: $0.country) }
            let country = language.languageCode == "ko" ? koCountry : enCountry
            let offset = ShelfWorldClock.offset(for: zone, at: date)
            let fixedOffset = isFixedOffset(identifier)
            let conventionalIdentifier = fixedOffset ? nil : identifier
            let title = alternate?.name(language: language) ?? name(for: identifier, language: language)
            let aliases = metadata?.aliases?.map { $0.replacingOccurrences(of: "_", with: " ") } ?? []
            let zoneNames = fixedOffset ? [] : [
                zone.abbreviation(for: date),
                zone.localizedName(for: .generic, locale: english), zone.localizedName(for: .generic, locale: korean),
                zone.localizedName(for: .shortStandard, locale: english),
                zone.localizedName(for: .shortDaylightSaving, locale: english),
            ].compactMap { $0 } + aliases
            let searchTerms = [
                alternate?.en ?? name(for: identifier, language: .english),
                alternate?.ko ?? name(for: identifier, language: .korean),
                enCountry, koCountry, metadata?.country, conventionalIdentifier, offset,
                alternate?.searchTerms ?? additionalSearchTerms[identifier],
            ].compactMap { $0 } + zoneNames
            let detailParts = fixedOffset ? [DCText("고정 UTC 오프셋")] : [country, conventionalIdentifier, offset].compactMap { $0 }
            return Self(id: alternate?.id ?? identifier, zoneIdentifier: identifier, cityIdentifier: alternate?.id,
                        title: title, detail: detailParts.joined(separator: " · "),
                        searchText: Self.fold(searchTerms.joined(separator: " ")))
        }
        let zones = identifiers.compactMap { makeChoice(identifier: $0) }
        let otherCities = alternateCities.compactMap { makeChoice(identifier: $0.zone, alternate: $0) }
        let locale = language.locale
        return (zones + otherCities).sorted { lhs, rhs in
            let l = suggestions.firstIndex(of: lhs.id) ?? suggestions.count
            let r = suggestions.firstIndex(of: rhs.id) ?? suggestions.count
            if l != r { return l < r }
            let order = lhs.title.compare(rhs.title, options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    func matches(_ query: String) -> Bool {
        let folded = Self.fold(query)
        let terms = Self.normalizedOffset(folded) ?? folded
        return terms.split(whereSeparator: \.isWhitespace).allSatisfy { searchText.contains($0) }
    }

    static func filter(_ choices: [Self], matching query: String) -> [Self] {
        var matches = choices.filter { $0.matches(query) }
        let exact = normalizedOffset(fold(query)) ?? fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if let index = matches.firstIndex(where: { fold($0.title) == exact }), index > 0 {
            let best = matches.remove(at: index)
            matches.insert(best, at: 0)
        }
        return matches
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
    }

    private static func isFixedOffset(_ identifier: String) -> Bool {
        identifier.hasPrefix("Etc/") || identifier == "UTC" || identifier == "GMT"
    }

    private static func normalizedOffset(_ query: String) -> String? {
        let compact = query.filter { !$0.isWhitespace }.replacingOccurrences(of: "−", with: "-")
        guard compact.hasPrefix("utc") || compact.hasPrefix("gmt") else { return nil }
        let offset = compact.dropFirst(3)
        guard let sign = offset.first, sign == "+" || sign == "-" else { return nil }
        let parts = offset.dropFirst().split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].count <= 2,
              let hours = Int(parts[0]), (0...14).contains(hours) else { return nil }
        let minutes = parts.count == 2 ? Int(parts[1]) : 0
        guard let minutes, (0...59).contains(minutes) else { return nil }
        if hours == 0 && minutes == 0 { return "utc" }
        return String(format: "utc%@%02d:%02d", String(sign), hours, minutes)
    }
}
