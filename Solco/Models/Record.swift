import Foundation

/// Un brano di un disco. `audioFile` è il file importato dall'utente, se c'è.
struct Track: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var position: String
    var title: String
    var duration: TimeInterval?
    var audioFile: String?

    /// Lettera del lato: "A" per A1, "C" per C2.
    var side: String {
        guard let first = position.first, first.isLetter else { return "A" }
        return String(first).uppercased()
    }
}

/// Un vinile della collezione.
struct Record: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var barcode: String?
    var title: String
    var artist: String
    var year: String?
    var country: String?
    var label: String?
    var catalogNumber: String?
    var format: String?
    var sourceURL: String?
    var pressing: Pressing
    var tracks: [Track]
    var hasFront = false
    var hasBack = false
    /// Cresce quando si scansiona la propria copertina, così tutte le schermate si aggiornano.
    var coverVersion: Int?
    var addedAt = Date()

    var sides: [String] {
        var seen: [String] = []
        for track in tracks where !seen.contains(track.side) { seen.append(track.side) }
        return seen.isEmpty ? ["A", "B"] : seen.sorted()
    }

    var discCount: Int { max(1, (sides.count + 1) / 2) }

    /// Nome del lato mostrato da un disco: faccia 0 davanti, faccia 1 dietro.
    func sideName(disc: Int, face: Int) -> String {
        let index = disc * 2 + face
        if index < sides.count { return sides[index] }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String(letters[min(index, letters.count - 1)])
    }

    func tracks(onSide side: String) -> [Track] { tracks.filter { $0.side == side } }

    var playableTracks: [Track] { tracks.filter { $0.audioFile != nil } }

    /// Giri al minuto reali, quando il formato li dichiara.
    var rpm: Double {
        let text = (format ?? "").lowercased()
        if text.contains("45 rpm") { return 45 }
        if text.contains("78 rpm") { return 78 }
        return 100.0 / 3.0
    }
}

extension TimeInterval {
    var clock: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(self.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
