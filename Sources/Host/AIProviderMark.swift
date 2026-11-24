import SwiftUI

struct AIProviderMark: View {
    enum Provider: String { case codex, claude, antigravity }
    let provider: Provider

    private static let images: [Provider: NSImage] = {
        var result: [Provider: NSImage] = [:]
        for (provider, ext) in [(Provider.codex, "png"), (.claude, "svg")] {
            if let url = Bundle.main.url(forResource: provider.rawValue, withExtension: ext, subdirectory: "ProviderMarks"),
               let image = NSImage(contentsOf: url) {
                result[provider] = image
            }
        }
        return result
    }()

    var body: some View {
        Group {
            if let image = Self.images[provider] {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else if provider == .antigravity {
                Image(systemName: "chart.bar.xaxis").resizable().scaledToFit()
            }
        }
        .accessibilityHidden(true)
    }
}
