import SwiftUI
import UIKit

struct RGB: Codable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(hex: Int) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    static let vinylBlack = RGB(hex: 0x0B0B0C)

    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
    var color: Color { Color(red: r, green: g, blue: b) }
    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    func mixed(with other: RGB, _ t: Double) -> RGB {
        RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }
}

/// Aspetto reale della stampa, letto dal testo del catalogo. Non è modificabile dall'utente.
struct Pressing: Codable, Hashable, Sendable {
    enum Pattern: String, Codable, Sendable {
        case solid, splatter, marbled, split, picture
    }

    var pattern: Pattern = .solid
    var translucent = false
    var colors: [RGB] = [.vinylBlack]
    /// Vero solo quando il catalogo dichiara davvero un colore.
    var declared = false
    var text: String?

    static let unknown = Pressing()

    /// Aspetto di un singolo disco: nei doppi "Red / Blue" ogni disco ha il suo colore.
    func look(disc: Int, of count: Int) -> Pressing {
        guard pattern == .solid, colors.count > 1 else { return self }
        var copy = self
        if count > 1 {
            copy.colors = [colors[disc % colors.count]]
        } else {
            copy.pattern = .marbled
        }
        return copy
    }

    var mainColor: RGB { colors.first ?? .vinylBlack }
}

extension Pressing {
    private static let names: [(String, Int)] = [
        ("black ice", 0x3A3D42), ("coke bottle clear", 0xA9CDBE), ("coke bottle green", 0x8DBFA6),
        ("coke bottle", 0x9CC7B2), ("sky blue", 0x7FBFE8), ("baby blue", 0x9CCDEB), ("light blue", 0x8AC2E6),
        ("royal blue", 0x2146B5), ("cobalt blue", 0x1141A6), ("cobalt", 0x1141A6), ("navy blue", 0x16244F),
        ("navy", 0x16244F), ("dark blue", 0x182C6B), ("electric blue", 0x1667F2), ("sea blue", 0x1F7FA8),
        ("blood red", 0x8C0F14), ("dark red", 0x7D1218), ("oxblood", 0x5A1015), ("ruby red", 0x9E1030),
        ("ruby", 0x9E1030), ("cherry red", 0xB4142B), ("dark green", 0x14482C), ("forest green", 0x1C5230),
        ("olive green", 0x66692C), ("olive", 0x66692C), ("mint green", 0xA6DEC4), ("mint", 0xA6DEC4),
        ("light green", 0x97D67F), ("lime green", 0x9FD92E), ("lime", 0x9FD92E), ("neon green", 0x59F03A),
        ("neon yellow", 0xEEF52B), ("neon orange", 0xFF6A1F), ("neon pink", 0xFF3D9A), ("hot pink", 0xF23A8C),
        ("light pink", 0xF5BED0), ("baby pink", 0xF6C4D3), ("dark purple", 0x3B1B5C), ("milky clear", 0xE6E8E6),
        ("milky white", 0xF1EFE8), ("bone white", 0xE9E1CE), ("off white", 0xEFE9DB), ("ultra clear", 0xE9EEF0),
        ("crystal clear", 0xE9EEF0), ("root beer", 0x5B2C14), ("beer", 0xC98425),
        ("black", 0x0B0B0C), ("white", 0xF2F1EC), ("red", 0xC0161C), ("blue", 0x1F55B8), ("green", 0x1E8344),
        ("yellow", 0xF3CD1E), ("orange", 0xEE6C1B), ("purple", 0x5E2A8C), ("violet", 0x6A35A3),
        ("lavender", 0xB8A2DA), ("lilac", 0xC3A6DB), ("pink", 0xEE7FA9), ("magenta", 0xC91D7B),
        ("turquoise", 0x26B5AE), ("teal", 0x12797C), ("aqua", 0x4CC6CE), ("cyan", 0x23B4DC), ("gold", 0xB98B2E),
        ("golden", 0xC0912F), ("silver", 0xB4B7BB), ("grey", 0x85878A), ("gray", 0x85878A), ("brown", 0x5E3A20),
        ("amber", 0xC9771A), ("bronze", 0x8A5A2B), ("copper", 0xA8592F), ("beige", 0xD9C7A2), ("cream", 0xEFE4C6),
        ("ivory", 0xF0E8D3), ("bone", 0xE5DCC6), ("burgundy", 0x5F1023), ("maroon", 0x5D1420), ("coral", 0xF0705A),
        ("peach", 0xF4B28C), ("salmon", 0xEE8E7C), ("sand", 0xD3BA8C), ("tan", 0xC39A6B), ("smoke", 0x5B5E62),
        ("smokey", 0x5B5E62), ("clear", 0xE9EEF0), ("transparent", 0xE9EEF0),
        ("nero", 0x0B0B0C), ("bianco", 0xF2F1EC), ("rosso", 0xC0161C), ("blu", 0x1F55B8), ("verde", 0x1E8344),
        ("giallo", 0xF3CD1E), ("arancione", 0xEE6C1B), ("viola", 0x5E2A8C), ("rosa", 0xEE7FA9),
        ("azzurro", 0x7FBFE8), ("argento", 0xB4B7BB), ("oro", 0xB98B2E), ("trasparente", 0xE9EEF0)
    ].sorted { $0.0.count > $1.0.count }

    private static func contains(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "\\b(?:\(pattern))\\b", options: .regularExpression) != nil
    }

    /// Legge il colore dal testo del catalogo, per esempio "Red Translucent, 180 Gram".
    static func parse(_ raw: String?) -> Pressing {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unknown }
        var text = raw.lowercased()

        var result = Pressing()
        if contains(text, "splatter|splattered|speckled|speckle|sprinkle|spritz") {
            result.pattern = .splatter
        } else if contains(text, "marble|marbled|swirl|swirled|galaxy|smoke|smokey|smoky|nebula|cloudy|marmorizzato") {
            result.pattern = .marbled
        } else if contains(text, "split|half|half/half|tri-color|tricolor|striped|stripes|quad") {
            result.pattern = .split
        } else if contains(text, "picture disc|picture vinyl") {
            result.pattern = .picture
        }
        result.translucent = contains(text, "translucent|transparent|clear|see-through|trasparente|traslucido|coke bottle")

        var found: [(Int, RGB)] = []
        for (name, hex) in names {
            let expression = "\\b\(NSRegularExpression.escapedPattern(for: name))\\b"
            while let range = text.range(of: expression, options: .regularExpression) {
                found.append((text.distance(from: text.startIndex, to: range.lowerBound), RGB(hex: hex)))
                text.replaceSubrange(range, with: String(repeating: "_", count: name.count))
            }
        }
        found.sort { $0.0 < $1.0 }

        var colors: [RGB] = []
        for (_, color) in found where !colors.contains(color) { colors.append(color) }

        // "Transparent red" è un rosso trasparente, non un disco a due colori.
        let glass = RGB(hex: 0xE9EEF0)
        if result.pattern == .solid, colors.count > 1 { colors.removeAll { $0 == glass } }

        result.declared = !colors.isEmpty || result.pattern == .picture
        if colors.isEmpty { colors = [.vinylBlack] }
        if colors.count == 1, result.pattern != .picture {
            // Un effetto con un solo colore dichiarato: il secondo colore è una sua sfumatura.
            if result.pattern == .marbled || result.pattern == .splatter {
                let base = colors[0]
                colors.append(base.luminance > 0.4 ? base.mixed(with: RGB(0, 0, 0), 0.35) : base.mixed(with: RGB(1, 1, 1), 0.3))
            } else {
                result.pattern = .solid
            }
        }
        result.colors = colors
        result.text = raw
        if !result.declared { result.pattern = .solid; result.translucent = false; result.text = nil }
        return result
    }
}
