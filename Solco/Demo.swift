#if DEBUG
import SwiftUI
import UIKit

/// Dischi inventati per le immagini di controllo fatte dalla compilazione. Non esiste nella versione installata.
@MainActor
enum Demo {
    static func run(_ library: Library, path: Binding<[UUID]>) async {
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
        let choice = mode == "out" ? 1 : mode == "splatter" ? 2 : 0
        path.wrappedValue = [records[choice].id]
        while !StageScene.shared.ready { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        StageScene.shared.pose(mode == "splatter" ? "out" : mode)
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
