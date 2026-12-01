import SwiftUI

struct AIProviderMark: View {
    enum Provider: String, CaseIterable {
        case codex, claude, antigravity

        fileprivate var artwork: (light: String, dark: String) {
            switch self {
            case .codex: ("OAI_OpenAI-Blossom_Black", "OAI_OpenAI-Blossom_White")
            case .claude: ("Claude Spark - Clay", "Claude Spark - Clay")
            case .antigravity: ("antigravity-icon__full-color", "antigravity-icon__white")
            }
        }
    }

    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    private static let images: [String: NSImage] = {
        let names = Set(Provider.allCases.flatMap { [$0.artwork.light, $0.artwork.dark] })
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "ProviderMarks"),
                  let image = NSImage(contentsOf: url) else { return nil }
            return (name, image)
        })
    }()

    var body: some View {
        let artwork = provider.artwork
        let name = colorScheme == .dark ? artwork.dark : artwork.light
        Group {
            if let image = Self.images[name] {
                Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
            } else {
                Image(systemName: "chart.bar.xaxis").resizable().scaledToFit()
            }
        }
        .accessibilityHidden(true)
    }
}
