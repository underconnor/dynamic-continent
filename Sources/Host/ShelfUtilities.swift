import AppKit
import SwiftUI
import RegexBuilder

enum ShelfColorCode {
    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
            Int((min(1, max(0, $0)) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }
}

enum ShelfUnitFamily: String, CaseIterable, Identifiable {
    case length = "길이", temperature = "온도", mass = "무게"
    var id: Self { self }

    var units: [Dimension] {
        switch self {
        case .length: [UnitLength.centimeters, UnitLength.inches, UnitLength.meters, UnitLength.feet, UnitLength.kilometers, UnitLength.miles]
        case .temperature: [UnitTemperature.celsius, UnitTemperature.fahrenheit, UnitTemperature.kelvin]
        case .mass: [UnitMass.kilograms, UnitMass.pounds, UnitMass.grams, UnitMass.ounces]
        }
    }

    func convert(_ text: String, from: Int, to: Int, locale: Locale = .current) -> Double? {
        let valueText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let localizedNumber = Regex { FloatingPointFormatStyle<Double>.number.locale(locale) }
        guard units.indices.contains(from), units.indices.contains(to),
              let number = valueText.wholeMatch(of: localizedNumber)?.output, number.isFinite else { return nil }
        let output = Measurement(value: number, unit: units[from]).converted(to: units[to]).value
        return output.isFinite ? output : nil
    }
}

struct ShelfUnitConverter: View {
    @State private var family = ShelfUnitFamily.length
    @State private var source = 0
    @State private var target = 1
    @State private var input = "1"
    @State private var copiedResult = false
    @Environment(\.locale) private var locale

    private var result: String? {
        family.convert(input, from: source, to: target, locale: locale).map {
            $0.formatted(.number.locale(locale).precision(.significantDigits(1...9)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(DCText("단위 변환")).font(.headline)
            Picker(DCText("측정 종류"), selection: $family) {
                ForEach(ShelfUnitFamily.allCases) { Text(DCText($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack {
                TextField(DCText("값"), text: $input)
                    .accessibilityLabel(DCText("변환할 값"))
                unitPicker(DCText("원래 단위"), selection: $source)
            }
            Divider()
            HStack {
                Text(result ?? "—").font(.title2).monospacedDigit().textSelection(.enabled)
                    .accessibilityLabel(result.map { DCText("변환 결과 %@", $0) } ?? DCText("숫자를 입력하세요"))
                Spacer()
                unitPicker(DCText("결과 단위"), selection: $target)
                Button {
                    guard let result else { return }
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    let value = result + " " + family.units[target].symbol
                    if pasteboard.setString(value, forType: .string) {
                        copiedResult = true
                        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                            userInfo: [.announcement: DCText("%@ 복사됨", value), .priority: NSAccessibilityPriorityLevel.medium.rawValue])
                    }
                } label: {
                    Image(systemName: copiedResult ? "checkmark" : "document.on.document")
                }
                .disabled(result == nil)
                .help(DCText(copiedResult ? "복사됨" : "결과 복사"))
                .accessibilityLabel(DCText(copiedResult ? "복사됨" : "결과 복사"))
            }
        }
        .padding(18).frame(width: 310)
        .onChange(of: family) { source = 0; target = 1; copiedResult = false }
        .onChange(of: result) { copiedResult = false }
        .onChange(of: target) { copiedResult = false }
    }

    private func unitPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(family.units.indices, id: \.self) { index in
                Text(family.units[index].symbol).tag(index)
            }
        }
        .labelsHidden().fixedSize().accessibilityLabel(title)
    }
}
