import AppKit
import Foundation

/// Runs only in the private press container. The product reads these using its usual preferences and SessionStore.
@main @MainActor
enum PressSeed {
    static func main() throws {
        guard let identifier = Bundle.main.bundleIdentifier,
              ["ko", "en"].contains(String(identifier.suffix(2))),
              identifier.hasPrefix("kr.flyjung.DynamicContinent.QA.Press039.") else { exit(2) }
        let language = String(identifier.suffix(2))
        let korean = language == "ko"
        let defaults = UserDefaults.standard
        let disabled = ["distributionAutomaticChecks", "distributionShareStatistics", "codexUsageLiveEnabled",
                        "claudeQuotaEnabled", "antigravityQuotaEnabled", "showCodexInShelf", "showClaudeInShelf",
                        "showAntigravityInShelf", "shelfWeatherUsesCurrentLocation", "showsMenuBarIcon",
                        "showAIUsageTab", "nativeActivityEnabled"]
        for key in disabled { defaults.set(false, forKey: key) }
        let values: [String: String] = [
            "dcApplicationLanguage": korean ? "korean" : "english", "shelfOpeningScreen": "home",
            "shelfHoverPlacement": "manual", "shelfCloseDelay": "fourSeconds", "shelfTheme": "island",
            "shelfDashboardWidgets": "date,worldClock|17E18AE4-A785-429F-B094-B6EB96851055|Europe/Paris|paris,quickNote,tray",
            "shelfControlTools": "quickNote,calendar,translator,prompter", "lastNotchShelfPage": "dashboard",
            "shelfQuickNote": korean ? "디자인 리뷰 · 금요일 오후" : "Design review · Friday afternoon"
        ]
        for (name, value) in values { defaults.set(value, forKey: name) }
        defaults.set(true, forKey: "shelfTranslatorEnabled")
        defaults.set(2, forKey: "shelfHomeColumns")
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        guard root.path.contains("/Containers/" + identifier + "/") else { exit(3) }
        let files = root.appendingPathComponent("Press Fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let first = files.appendingPathComponent(korean ? "촬영 노트.txt" : "Production notes.txt")
        let second = files.appendingPathComponent(korean ? "디자인 브리프.md" : "Design brief.md")
        try "Example file written solely for the Dynamic Continent demo.".write(to: first, atomically: true, encoding: .utf8)
        try "# Studio\n\nPrepare the weekly design review.".write(to: second, atomically: true, encoding: .utf8)
        let store = try SessionStore(directory: root.appendingPathComponent("DynamicContinent", isDirectory: true))
        if store.session.files.isEmpty {
            let report = try store.add([first, second])
            guard report.added == 2 else { exit(4) }
        }
        guard defaults.synchronize(), store.session.files.count == 2 else { exit(5) }
        print("seeded \(language): two original demo files, world clock, date and note")
    }
}
