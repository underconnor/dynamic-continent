import AppKit

@main
enum ShelfUtilityChecks {
    static func main() {
        let en = Locale(identifier: "en_US"), de = Locale(identifier: "de_DE")
        func expect(_ actual: Double?, _ value: Double, tolerance: Double = 1e-6) {
            precondition(actual.map { abs($0 - value) <= tolerance } == true)
        }
        expect(ShelfUnitFamily.length.convert("2.54", from: 0, to: 1, locale: en), 1)
        expect(ShelfUnitFamily.length.convert(" 2,54 ", from: 0, to: 1, locale: de), 1)
        expect(ShelfUnitFamily.length.convert("1.234", from: 0, to: 0, locale: de), 1234)
        expect(ShelfUnitFamily.length.convert("1,234", from: 0, to: 0, locale: Locale(identifier: "ko_KR")), 1234)
        precondition(ShelfUnitFamily.length.convert("1,23.45", from: 0, to: 0, locale: de) == nil)
        expect(ShelfUnitFamily.temperature.convert("-40", from: 0, to: 1), -40)
        expect(ShelfUnitFamily.temperature.convert("32", from: 1, to: 0), 0)
        expect(ShelfUnitFamily.temperature.convert("0", from: 0, to: 2), 273.15)
        expect(ShelfUnitFamily.mass.convert("1", from: 1, to: 2), 453.59237, tolerance: 0.001)
        for invalid in ["not a number", "", "nan", "inf", "3cm", "1e9999"] {
            precondition(ShelfUnitFamily.length.convert(invalid, from: 0, to: 1) == nil)
        }
        precondition(ShelfUnitFamily.length.convert("1", from: -1, to: 0) == nil)
        precondition(ShelfUnitFamily.mass.convert("1", from: 0, to: 6) == nil)
        precondition(ShelfColorCode.hex(NSColor(srgbRed: 0.5, green: 0.25, blue: 1, alpha: 1)) == "#8040FF")
        precondition(ShelfColorCode.hex(.black) == "#000000")
        precondition(ShelfColorCode.hex(.white) == "#FFFFFF")
        print("PASS conversion, locale, finite/invalid inputs, RGB code and rounding")
    }
}
