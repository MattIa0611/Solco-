import Foundation

/// Un'edizione trovata nei cataloghi, prima di entrare nella collezione.
struct Candidate: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case musicBrainz(String)
        case discogs(Int)
    }

    var source: Source
    var title: String
    var artist: String
    var year: String?
    var country: String?
    var label: String?
    var catalogNumber: String?
    var format: String?
    var colorText: String?
    var thumbURL: URL?

    var id: Source { source }

    var detail: String {
        [year, country, label, catalogNumber].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Dati completi di un'edizione, con le immagini della confezione.
struct CatalogRecord: Sendable {
    var record: Record
    var front: Data?
    var back: Data?
}

enum CatalogError: LocalizedError {
    case offline
    case badToken
    case busy
    case server(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .offline: "Nessuna connessione. Controlla la rete e riprova."
        case .badToken: "Discogs non accetta il token. Controllalo nelle impostazioni."
        case .busy: "Il catalogo è molto occupato. Riprova tra qualche secondo."
        case .server(let code): "Il catalogo non risponde (errore \(code)). Riprova tra poco."
        case .unreadable: "Il catalogo ha dato una risposta che non riesco a leggere."
        }
    }
}

actor Catalog {
    static let shared = Catalog()

    private let session: URLSession
    private var nextMusicBrainzSlot = Date.distantPast

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60
        configuration.httpAdditionalHeaders = ["User-Agent": "Solco/1.0 (app personale per collezione di vinili)"]
        session = URLSession(configuration: configuration)
    }

    // MARK: - Ricerca

    /// Il token Discogs dà le informazioni migliori sul colore; senza, si usa MusicBrainz.
    func search(barcode: String) async throws -> [Candidate] {
        if let token = Keychain.discogsToken {
            let found = try await discogsSearch([URLQueryItem(name: "barcode", value: barcode)], token: token)
            if !found.isEmpty { return found }
        }
        let codes = Self.variants(of: barcode)
        return try await musicBrainzSearch("barcode:(\(codes.joined(separator: " OR ")))")
    }

    func search(text: String) async throws -> [Candidate] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return [] }
        if let token = Keychain.discogsToken {
            let items = [URLQueryItem(name: "q", value: words), URLQueryItem(name: "format", value: "Vinyl")]
            let found = try await discogsSearch(items, token: token)
            if !found.isEmpty { return found }
        }
        // Ricerca naturale: "artista titolo" in qualsiasi ordine, con i vinili per primi.
        let natural = try await musicBrainzSearch(words, natural: true)
        if !natural.isEmpty { return natural }
        let safe = words.map { $0.isLetter || $0.isNumber ? $0 : " " }
        let vinyl = "format:vinyl OR format:\"12\\\" vinyl\" OR format:\"10\\\" vinyl\" OR format:\"7\\\" vinyl\""
        let found = try await musicBrainzSearch("(\(String(safe))) AND (\(vinyl))")
        return found.isEmpty ? try await musicBrainzSearch(String(safe)) : found
    }

    /// Lo stesso codice può essere salvato come UPC a 12 cifre o EAN a 13.
    static func variants(of barcode: String) -> [String] {
        let digits = barcode.filter(\.isNumber)
        var result = [digits]
        if digits.count == 13, digits.hasPrefix("0") { result.append(String(digits.dropFirst())) }
        if digits.count == 12 { result.append("0" + digits) }
        return result
    }

    // MARK: - Dettagli

    func load(_ candidate: Candidate, barcode: String?) async throws -> CatalogRecord {
        switch candidate.source {
        case .musicBrainz(let id): return try await loadMusicBrainz(id, candidate: candidate, barcode: barcode)
        case .discogs(let id): return try await loadDiscogs(id, candidate: candidate, barcode: barcode)
        }
    }

    // MARK: - Rete

    private func fetch(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw CatalogError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw CatalogError.badToken
        case 429, 503: throw CatalogError.busy
        default: throw CatalogError.server(status)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw CatalogError.unreadable }
    }

    private func image(_ string: String?) async -> Data? {
        guard let string, let url = URL(string: string) else { return nil }
        guard let data = try? await fetch(url), data.count > 1000 else { return nil }
        return data
    }

    // MARK: - MusicBrainz

    /// MusicBrainz ammette una richiesta al secondo.
    private func musicBrainz<T: Decodable>(_ path: String, _ items: [URLQueryItem], as type: T.Type) async throws -> T {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/\(path)")!
        components.queryItems = items + [URLQueryItem(name: "fmt", value: "json")]
        // Quando è affollato rifiuta la richiesta: si riprova da soli, con attese crescenti.
        for wait in [1.5, 3.0, 5.0] {
            try await waitForSlot()
            do {
                return try decode(type, try await fetch(components.url!, headers: ["Accept": "application/json"]))
            } catch CatalogError.busy {
                try await Task.sleep(for: .seconds(wait))
            }
        }
        try await waitForSlot()
        return try decode(type, try await fetch(components.url!, headers: ["Accept": "application/json"]))
    }

    private func waitForSlot() async throws {
        let now = Date()
        let slot = max(now, nextMusicBrainzSlot)
        nextMusicBrainzSlot = slot.addingTimeInterval(1.2)
        let delay = slot.timeIntervalSince(now)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
    }

    private func musicBrainzSearch(_ query: String, natural: Bool = false) async throws -> [Candidate] {
        var items = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "limit", value: natural ? "100" : "25")]
        if natural { items.append(URLQueryItem(name: "dismax", value: "true")) }
        let result = try await musicBrainz("release/", items, as: MBSearch.self)
        let vinyl = result.releases.filter { release in
            (release.media ?? []).contains { ($0.format ?? "").localizedCaseInsensitiveContains("vinyl") }
        }
        let releases = vinyl.isEmpty ? result.releases : vinyl
        return Self.unique(releases.map { release in
            Candidate(
                source: .musicBrainz(release.id),
                title: release.title,
                artist: release.artistName,
                year: release.date.map { String($0.prefix(4)) },
                country: release.country,
                label: release.labelInfo?.first?.label?.name,
                catalogNumber: release.labelInfo?.first?.catalogNumber,
                format: release.formatText,
                colorText: release.disambiguation,
                thumbURL: URL(string: "https://coverartarchive.org/release/\(release.id)/front-250")
            )
        })
    }

    private func scans(of id: String) async -> (front: Data?, back: Data?) {
        async let front = image("https://coverartarchive.org/release/\(id)/front-1200")
        async let back = image("https://coverartarchive.org/release/\(id)/back-1200")
        return (await front, await back)
    }

    /// Un'altra scheda della stessa stampa: devono coincidere codice a barre, numero di catalogo e anno.
    private func sameEdition(as record: Record, excluding id: String?) async -> String? {
        guard let barcode = record.barcode, !barcode.isEmpty,
              let number = record.catalogNumber.map(Self.plain), !number.isEmpty, let year = record.year,
              let list = try? await musicBrainzSearch("barcode:(\(Self.variants(of: barcode).joined(separator: " OR ")))")
        else { return nil }
        for item in list {
            guard case .musicBrainz(let other) = item.source, other != id, item.year == year,
                  item.catalogNumber.map(Self.plain) == number else { continue }
            return other
        }
        return nil
    }

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func loadMusicBrainz(_ id: String, candidate: Candidate, barcode: String?) async throws -> CatalogRecord {
        let include = URLQueryItem(name: "inc", value: "recordings+artist-credits+labels")
        let release = try await musicBrainz("release/\(id)", [include], as: MBRelease.self)

        var tracks: [Track] = []
        for (index, medium) in (release.media ?? []).enumerated() {
            let raw = (medium.tracks ?? []).map {
                Track(position: $0.number ?? "", title: $0.title, duration: $0.length.map { Double($0) / 1000 })
            }
            tracks += Self.assignSides(raw, disc: index)
        }

        var record = Record(
            barcode: barcode ?? release.barcode,
            title: release.title,
            artist: release.artistName,
            pressing: Pressing.parse(release.disambiguation),
            tracks: tracks
        )
        record.year = release.date.map { String($0.prefix(4)) } ?? candidate.year
        record.country = release.country
        record.label = release.labelInfo?.first?.label?.name
        record.catalogNumber = release.labelInfo?.first?.catalogNumber
        record.format = release.formatText
        record.sourceURL = "https://musicbrainz.org/release/\(id)"

        // Mai la copertina generica dell'album: potrebbe essere di un'altra stampa.
        var (front, back) = await scans(of: id)
        if front == nil, let twin = await sameEdition(as: record, excluding: id) {
            let other = await scans(of: twin)
            front = other.front
            back = back ?? other.back
        }
        return CatalogRecord(record: record, front: front, back: back)
    }

    // MARK: - Discogs

    private func discogsHeaders(_ token: String?) -> [String: String] {
        guard let token else { return [:] }
        return ["Authorization": "Discogs token=\(token)"]
    }

    private func discogsSearch(_ items: [URLQueryItem], token: String) async throws -> [Candidate] {
        var components = URLComponents(string: "https://api.discogs.com/database/search")!
        components.queryItems = items + [
            URLQueryItem(name: "type", value: "release"),
            URLQueryItem(name: "per_page", value: "25")
        ]
        let data = try await fetch(components.url!, headers: discogsHeaders(token))
        let result = try decode(DGSearch.self, data)
        let vinyl = result.results.filter { ($0.format ?? []).contains { $0.localizedCaseInsensitiveContains("vinyl") } }
        return Self.unique((vinyl.isEmpty ? result.results : vinyl).map { item in
            let parts = item.title.components(separatedBy: " - ")
            let artist = parts.count > 1 ? Self.cleanArtist(parts[0]) : ""
            let title = parts.count > 1 ? parts.dropFirst().joined(separator: " - ") : item.title
            return Candidate(
                source: .discogs(item.id),
                title: title,
                artist: artist,
                year: item.year,
                country: item.country,
                label: item.label?.first,
                catalogNumber: item.catno,
                format: item.format?.joined(separator: ", "),
                colorText: Self.colorText(item.formats),
                thumbURL: item.thumb.flatMap { URL(string: $0) }
            )
        })
    }

    private func loadDiscogs(_ id: Int, candidate: Candidate, barcode: String?) async throws -> CatalogRecord {
        let url = URL(string: "https://api.discogs.com/releases/\(id)")!
        let release = try decode(DGRelease.self, try await fetch(url, headers: discogsHeaders(Keychain.discogsToken)))

        let raw = (release.tracklist ?? []).filter { ($0.type ?? "track") == "track" }.map {
            Track(position: $0.position ?? "", title: $0.title, duration: Self.seconds($0.duration))
        }
        let artist = (release.artists ?? []).reduce(into: "") { text, item in
            text += Self.cleanArtist(item.name)
            if let join = item.join, !join.isEmpty { text += join == "," ? ", " : " \(join) " }
        }

        var record = Record(
            barcode: barcode,
            title: release.title,
            artist: artist.isEmpty ? candidate.artist : artist.trimmingCharacters(in: .whitespaces),
            pressing: Pressing.parse(Self.colorText(release.formats)),
            tracks: Self.assignSides(raw, disc: 0)
        )
        record.year = release.year.flatMap { $0 > 0 ? String($0) : nil } ?? candidate.year
        record.country = release.country
        record.label = release.labels?.first?.name
        record.catalogNumber = release.labels?.first?.catno
        record.format = (release.formats ?? []).map { format in
            ([format.name] + (format.descriptions ?? [])).joined(separator: ", ")
        }.joined(separator: " + ")
        record.sourceURL = "https://www.discogs.com/release/\(id)"

        // Le immagini Discogs sono piccole: la scansione grande si usa solo se è della stessa identica edizione.
        var front: Data?
        var back: Data?
        if let twin = await sameEdition(as: record, excluding: nil) { (front, back) = await scans(of: twin) }
        let images = release.images ?? []
        if front == nil {
            front = await image((images.first { $0.type == "primary" } ?? images.first)?.uri)
        }
        if back == nil, let second = images.first(where: { $0.type == "secondary" }), second.isSquare {
            back = await image(second.uri)
        }
        return CatalogRecord(record: record, front: front, back: back)
    }

    // MARK: - Utilità

    private static func unique(_ list: [Candidate]) -> [Candidate] {
        var seen = Set<String>()
        return list.filter { item in
            let key = [item.artist, item.title, item.detail, item.format ?? "", item.colorText ?? ""]
                .joined(separator: "|").lowercased()
            return seen.insert(key).inserted
        }
    }

    private static func cleanArtist(_ name: String) -> String {
        name.replacingOccurrences(of: "\\s\\(\\d+\\)$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "*", with: "")
    }

    private static func colorText(_ formats: [DGFormat]?) -> String? {
        let texts = (formats ?? []).filter { $0.name.localizedCaseInsensitiveContains("vinyl") }
            .flatMap { format -> [String] in
                let special = (format.descriptions ?? []).filter { $0 == "Picture Disc" }
                return [format.text].compactMap { $0 } + special
            }
        return texts.isEmpty ? nil : texts.joined(separator: " / ")
    }

    private static func seconds(_ text: String?) -> TimeInterval? {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// I brani numerati 1, 2, 3 vengono divisi tra i due lati a metà della durata.
    static func assignSides(_ tracks: [Track], disc: Int) -> [Track] {
        guard !tracks.isEmpty, !tracks.contains(where: { $0.position.first?.isLetter == true }) else { return tracks }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let first = String(letters[min(disc * 2, 24)])
        let second = String(letters[min(disc * 2 + 1, 25)])
        let total = tracks.reduce(0) { $0 + ($1.duration ?? 200) }
        var elapsed: TimeInterval = 0
        var counts = [first: 0, second: 0]
        return tracks.map { track in
            let side = elapsed < total / 2 ? first : second
            elapsed += track.duration ?? 200
            counts[side, default: 0] += 1
            var copy = track
            copy.position = "\(side)\(counts[side] ?? 1)"
            return copy
        }
    }
}

// MARK: - Risposte dei cataloghi

private struct MBSearch: Decodable { var releases: [MBRelease] }

private struct MBRelease: Decodable {
    struct Credit: Decodable { var name: String; var joinphrase: String? }
    struct Name: Decodable { var name: String }
    struct LabelInfo: Decodable {
        var catalogNumber: String?
        var label: Name?
        enum CodingKeys: String, CodingKey { case catalogNumber = "catalog-number", label }
    }
    struct Medium: Decodable { var format: String?; var tracks: [MBTrack]? }
    struct MBTrack: Decodable { var number: String?; var title: String; var length: Int? }

    var id: String
    var title: String
    var disambiguation: String?
    var date: String?
    var country: String?
    var barcode: String?
    var artistCredit: [Credit]?
    var labelInfo: [LabelInfo]?
    var media: [Medium]?

    enum CodingKeys: String, CodingKey {
        case id, title, disambiguation, date, country, barcode, media
        case artistCredit = "artist-credit"
        case labelInfo = "label-info"
    }

    var artistName: String { (artistCredit ?? []).map { $0.name + ($0.joinphrase ?? "") }.joined() }

    var formatText: String? {
        let formats = (media ?? []).compactMap(\.format)
        guard let first = formats.first else { return nil }
        return formats.count > 1 ? "\(formats.count) × \(first)" : first
    }
}

private struct DGFormat: Decodable { var name: String; var text: String?; var descriptions: [String]? }

private struct DGSearch: Decodable {
    struct Item: Decodable {
        var id: Int
        var title: String
        var year: String?
        var country: String?
        var label: [String]?
        var catno: String?
        var format: [String]?
        var formats: [DGFormat]?
        var thumb: String?
    }
    var results: [Item]
}

private struct DGRelease: Decodable {
    struct Artist: Decodable { var name: String; var join: String? }
    struct Label: Decodable { var name: String; var catno: String? }
    struct Item: Decodable {
        var position: String?
        var type: String?
        var title: String
        var duration: String?
        enum CodingKeys: String, CodingKey { case position, title, duration, type = "type_" }
    }
    struct Picture: Decodable {
        var type: String?
        var uri: String?
        var width: Int?
        var height: Int?
        var isSquare: Bool {
            guard let width, let height, height > 0 else { return false }
            return abs(Double(width) / Double(height) - 1) < 0.08
        }
    }
    var title: String
    var year: Int?
    var country: String?
    var artists: [Artist]?
    var labels: [Label]?
    var formats: [DGFormat]?
    var tracklist: [Item]?
    var images: [Picture]?
}
