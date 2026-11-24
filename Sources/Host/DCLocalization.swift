import Foundation

enum DCLanguage: String, CaseIterable, Identifiable {
    case system, korean, english
    static let defaultsKey = "dcApplicationLanguage"
    var id: Self { self }
    static var current: Self {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    var languageCode: String {
        switch self {
        case .korean: return "ko"
        case .english: return "en"
        case .system:
            let supported = Locale.preferredLanguages.lazy.map { Locale(identifier: $0).language.languageCode?.identifier }
                .compactMap { $0 }.first { $0 == "ko" || $0 == "en" }
            return supported ?? "en"
        }
    }

    var title: String {
        switch self {
        case .system: return DCText("시스템 언어")
        case .korean: return "한국어"
        case .english: return "English"
        }
    }

    var locale: Locale {
        let region = Locale.autoupdatingCurrent.region?.identifier ?? (languageCode == "ko" ? "KR" : "US")
        return Locale(identifier: languageCode + "_" + region)
    }
}

extension Notification.Name {
    static let dcMenuBarVisibilityDidChange = Notification.Name("DynamicContinentMenuBarVisibilityDidChange")
    static let dcLanguageDidChange = Notification.Name("DynamicContinentLanguageDidChange")
}

private enum DCTranslations {
    static let english: [String: String] = {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Localization"),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [:] }
        var result: [String: String] = [:]
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.lastPathComponent.hasSuffix("-en.json") {
            guard let data = try? Data(contentsOf: file),
                  let strings = try? JSONDecoder().decode([String: String].self, from: data) else { continue }
            result.merge(strings, uniquingKeysWith: { first, _ in first })
        }
        return result
    }()
}

func DCText(_ korean: String) -> String {
    guard DCLanguage.current.languageCode == "en" else { return korean }
    return DCTranslations.english[korean] ?? korean
}

func DCText(_ korean: String, _ arguments: CVarArg...) -> String {
    String(format: DCText(korean), locale: DCLanguage.current.locale, arguments: arguments)
}
