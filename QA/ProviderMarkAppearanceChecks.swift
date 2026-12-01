import AppKit
import SwiftUI

@main
@MainActor
private enum ProviderMarkAppearanceChecks {
    private struct Sample {
        let provider: AIProviderMark.Provider
        let title: String
        let light: String
        let dark: String
    }

    private static let sizes: [CGFloat] = [17, 19, 22]
    private static let samples = [
        Sample(provider: .codex, title: "Codex", light: "OAI_OpenAI-Blossom_Black", dark: "OAI_OpenAI-Blossom_White"),
        Sample(provider: .claude, title: "Claude", light: "Claude Spark - Clay", dark: "Claude Spark - Clay"),
        Sample(provider: .antigravity, title: "Antigravity", light: "antigravity-icon__full-color", dark: "antigravity-icon__white"),
    ]

    static func main() throws {
        guard CommandLine.arguments.count == 2,
              Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.ProviderMarks" else { exit(2) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let variant = scheme == .light ? "light" : "dark"
            let background = scheme == .light ? Color.white : Color(white: 0.07)
            for sample in samples {
                let name = scheme == .light ? sample.light : sample.dark
                guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "ProviderMarks"),
                      let original = NSImage(contentsOf: url) else {
                    fatalError("Missing original provider artwork: \(name)")
                }
                for size in sizes {
                    let app = render(AIProviderMark(provider: sample.provider)
                        .frame(width: size, height: size).background(background).environment(\.colorScheme, scheme))
                    let reference = render(Image(nsImage: original).renderingMode(.original).resizable().scaledToFit()
                        .frame(width: size, height: size).background(background).environment(\.colorScheme, scheme))
                    guard let pixels = app.dataProvider?.data, let expected = reference.dataProvider?.data else {
                        fatalError("Could not read provider pixels")
                    }
                    precondition(CFEqual(pixels, expected),
                                 "\(sample.title) \(Int(size))pt \(variant) differs from the unmodified press mark")
                    print("PASS \(sample.title) \(Int(size))pt \(variant) matches the original press mark")
                }
            }
            let picture = render(preview(background: background).environment(\.colorScheme, scheme))
            let bitmap = NSBitmapImageRep(cgImage: picture)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: output.appendingPathComponent("provider-marks-\(variant).png"))
        }
    }

    private static func preview(background: Color) -> some View {
        HStack(alignment: .top, spacing: 22) {
            ForEach(sizes, id: \.self) { size in
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(Int(size)) pt").font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(samples, id: \.title) { sample in
                        HStack(spacing: 9) {
                            AIProviderMark(provider: sample.provider).frame(width: size, height: size)
                            Text(sample.title).font(.system(size: 13, weight: .medium))
                        }
                        .frame(height: 27)
                    }
                }
            }
        }
        .padding(20)
        .background(background)
    }

    private static func render(_ view: some View) -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.cgImage!
    }
}
