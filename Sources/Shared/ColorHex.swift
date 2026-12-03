import SwiftUI

extension Color {
    /// Init from an "RRGGBB" hex string. Falls back to gray on bad input.
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        // Every character must be a hex digit: Scanner returns true after consuming any hex
        // *prefix* (so "12XY56" would scan as 0x12) and also accepts a "0x" prefix — both
        // must fall back to gray, not produce a garbage color.
        guard cleaned.count == 6, cleaned.allSatisfy(\.isHexDigit),
              Scanner(string: cleaned).scanHexInt64(&value) else {
            self = .gray; return
        }
        let r = Double((value & 0xFF0000) >> 16) / 255
        let g = Double((value & 0x00FF00) >> 8) / 255
        let b = Double(value & 0x0000FF) / 255
        self = Color(red: r, green: g, blue: b)
    }
}
