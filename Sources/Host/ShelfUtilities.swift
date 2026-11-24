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

    static func format(_ value: Double, locale: Locale, significantDigits: Int) -> String {
        let magnitude = abs(value)
        let format = FloatingPointFormatStyle<Double>.number.locale(locale)
        if magnitude >= 1e7 || (magnitude != 0 && magnitude < 0.001) {
            return value.formatted(format.precision(.significantDigits(1...significantDigits)).notation(.scientific))
        }
        let integerDigits = magnitude >= 1 ? Int(floor(log10(magnitude))) + 1 : 1
        return value.formatted(format.precision(.significantDigits(1...max(integerDigits, significantDigits))))
    }
}

struct ShelfUnitConverter: View {
    @State private var family = ShelfUnitFamily.length
    @State private var source = 0
    @State private var target = 1
    @State private var input = "1"
    @State private var copiedChangeCount: Int?
    @Environment(\.locale) private var locale

    private var result: Double? {
        family.convert(input, from: source, to: target, locale: locale)
    }

    var body: some View {
        let displayValue = result.map { ShelfUnitFamily.format($0, locale: locale, significantDigits: 5) }
        let copyValue = result.map { ShelfUnitFamily.format($0, locale: locale, significantDigits: 9) }
        VStack(alignment: .leading, spacing: 8) {
            Picker(DCText("측정 종류"), selection: $family) {
                ForEach(ShelfUnitFamily.allCases) { Text(DCText($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 6) {
                TextField(DCText("값"), text: $input)
                    .font(.system(.body).monospacedDigit())
                    .accessibilityLabel(DCText("변환할 값"))
                unitPicker(DCText("원래 단위"), selection: $source)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(displayValue ?? "—")
                    .font(.system(.body, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .help(copyValue ?? DCText("숫자를 입력하세요"))
                    .textSelection(.enabled)
                    .accessibilityLabel(displayValue.map { DCText("변환 결과 %@", $0 + " " + family.units[target].symbol) }
                                        ?? DCText("숫자를 입력하세요"))
                unitPicker(DCText("결과 단위"), selection: $target)
                Button {
                    guard let copyValue else { return }
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    let value = copyValue + " " + family.units[target].symbol
                    if pasteboard.setString(value, forType: .string) {
                        copiedChangeCount = pasteboard.changeCount
                        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                            userInfo: [.announcement: DCText("%@ 복사됨", value), .priority: NSAccessibilityPriorityLevel.medium.rawValue])
                    }
                } label: {
                    Image(systemName: copiedChangeCount != nil ? "checkmark" : "document.on.document")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(result == nil)
                .help(DCText(copiedChangeCount != nil ? "복사됨" : "결과 복사"))
                .accessibilityLabel(DCText(copiedChangeCount != nil ? "복사됨" : "결과 복사"))
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: family) { source = 0; target = 1; copiedChangeCount = nil }
        .onChange(of: result) { copiedChangeCount = nil }
        .onChange(of: target) { copiedChangeCount = nil }
        .task(id: copiedChangeCount) {
            guard copiedChangeCount != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedChangeCount = nil }
        }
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
