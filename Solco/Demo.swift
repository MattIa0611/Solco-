#if DEBUG
import SwiftUI
import UIKit

/// Dischi inventati per le immagini di controllo fatte dalla compilazione. Non esiste nella versione installata.
@MainActor
enum Demo {
    static func run(_ library: Library, _ player: Player, path: Binding<[UUID]>) async {
        guard let mode = ProcessInfo.processInfo.environment["SOLCO_DEMO"] else { return }
        let samples: [(String, String, String?, Int, Int)] = [
            ("Maree Basse", "Lido Nord", "Blue Translucent", 0x123A63, 0xF2A65A),
            ("Ottone", "Quartetto Vela", nil, 0xD8B13C, 0x20201E),
            ("Rosso Fermo", "Anita Corsi", "Red, White Splatter", 0xB3261E, 0xF4E9DC),
            ("Serra", "Le Felci", "Green Marbled", 0x1F4D36, 0xDDE5B6)
        ]
        var records: [Record] = []
        for sample in samples {
            let tracks = ["A1", "A2", "A3", "A4", "B1", "B2", "B3"].enumerated().map { index, position in
                Track(position: position, title: "Brano \(index + 1)", duration: Double(170 + index * 37))
            }
            var record = Record(title: sample.0, artist: sample.1, pressing: Pressing.parse(sample.2), tracks: tracks)
            record.label = "Prova"
            record.year = "2026"
            let image = art(RGB(hex: sample.3), RGB(hex: sample.4))
            try? image.jpegData(compressionQuality: 0.95)?.write(to: Folders.front(record.id))
            record.hasFront = true
            records.append(record)
        }
        library.replaceForDemo(records)
        guard mode != "collection" else { return }
        if mode == "catalogo" { await checkCatalog(); return }
        let choice = mode == "out" || mode == "musica" ? 1 : mode == "splatter" ? 2 : 0
        if mode == "musica" {
            library.update(records[choice].id) { record in
                for index in record.tracks.indices {
                    let name = "\(index).wav"
                    try? FileManager.default.createDirectory(at: Folders.music(record.id), withIntermediateDirectories: true)
                    try? tone().write(to: Folders.audio(record.id, name))
                    record.tracks[index].audioFile = name
                }
            }
        }
        path.wrappedValue = [records[choice].id]
        while !StageScene.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        StageScene.shared.pose(mode == "splatter" || mode == "musica" ? "out" : mode)
        if mode == "musica", let record = library.record(records[choice].id) {
            try? await Task.sleep(for: .seconds(3))
            // Parte da un brano del lato B: il disco deve girarsi da solo.
            player.play(record.tracks[4], of: record)
        }
    }

    /// Silenzio da un minuto in formato WAV.
    private static func tone() -> Data {
        let rate: UInt32 = 8000
        let count = rate * 60
        var data = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add(36 + count)
        data.append(Data("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(rate); add(rate); add(UInt16(1)); add(UInt16(8))
        data.append(Data("data".utf8))
        add(count)
        data.append(Data(repeating: 128, count: Int(count)))
        return data
    }

    /// Prova dal vivo i cataloghi e scrive l'esito in un file letto dalla compilazione.
    private static func checkCatalog() async {
        var lines: [String] = []
        for code in ["5099902987613", "888837168618", "0603497859481", "0000000000000"] {
            do {
                let found = try await Catalog.shared.search(barcode: code)
                lines.append("\(code): \(found.count) edizioni")
                for item in found.prefix(4) { lines.append("   \(item.artist) - \(item.title) | \(item.detail) | \(item.format ?? "-") | \(item.colorText ?? "-")") }
                if let first = found.first {
                    let full = try await Catalog.shared.load(first, barcode: code)
                    let sides = full.record.sides.joined()
                    lines.append("   brani \(full.record.tracks.count) lati \(sides) fronte \(full.front?.count ?? 0) retro \(full.back?.count ?? 0)")
                }
            } catch { lines.append("\(code): errore \(error.localizedDescription)") }
        }
        do {
            let found = try await Catalog.shared.search(text: "Fleetwood Mac Rumours")
            lines.append("testo: \(found.count) edizioni, prima: \(found.first?.title ?? "-")")
        } catch { lines.append("testo: errore \(error.localizedDescription)") }
        for text in ["Red Translucent, 180 Gram", "Black, Half Speed Mastered", "Clear With Blue Splatter", "Red / Blue", "180 Gram", "Transparent orange", "coke bottle clear"] {
            let p = Pressing.parse(text)
            lines.append("colore \(text): \(p.pattern) trasparente \(p.translucent) colori \(p.colors.count) dichiarato \(p.declared)")
        }
        try? lines.joined(separator: "\n").write(to: Folders.root.appending(path: "prova.txt"), atomically: true, encoding: .utf8)
    }

    private static func art(_ back: RGB, _ ink: RGB) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1200), format: format).image { context in
            back.uiColor.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
            ink.uiColor.setFill()
            for index in 0..<7 {
                let y = 260 + CGFloat(index) * 120
                context.fill(CGRect(x: 120, y: y, width: 960 - CGFloat(index) * 110, height: 44))
            }
        }
    }
}
#endif
