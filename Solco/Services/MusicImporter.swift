import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Copia nell'app i file scelti e li abbina ai brani del disco.
enum MusicImporter {
    struct Imported: Sendable {
        var file: String
        var title: String
        var number: Int?
        var duration: TimeInterval?
    }

    static func copy(_ urls: [URL], into id: UUID) async throws -> [Imported] {
        try await Task.detached(priority: .userInitiated) {
            let folder = Folders.music(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var result: [Imported] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                for file in audioFiles(at: url) {
                    let name = freeName(file.lastPathComponent, in: folder)
                    try FileManager.default.copyItem(at: file, to: folder.appending(path: name))
                    result.append(await describe(folder.appending(path: name)))
                }
            }
            return result
        }.value
    }

    private static func audioFiles(at url: URL) -> [URL] {
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return [url] }
        let content = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return content
            .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audio) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func freeName(_ name: String, in folder: URL) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var index = 2
        while FileManager.default.fileExists(atPath: folder.appending(path: candidate).path) {
            candidate = "\(base) \(index).\(ext)"
            index += 1
        }
        return candidate
    }

    private static func describe(_ url: URL) async -> Imported {
        let asset = AVURLAsset(url: url)
        let base = url.deletingPathExtension().lastPathComponent
        var title: String?
        var number: Int?
        if let items = try? await asset.load(.metadata) {
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierTitle).first {
                title = try? await item.load(.stringValue)
            }
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .id3MetadataTrackNumber).first,
               let text = try? await item.load(.stringValue) {
                number = Int(text.prefix { $0.isNumber })
            }
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .iTunesMetadataTrackNumber).first,
               let data = try? await item.load(.dataValue), data.count >= 4 {
                number = Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])
            }
        }
        if number == nil { number = Int(base.prefix { $0.isNumber }) }
        let duration = (try? await asset.load(.duration))?.seconds
        return Imported(
            file: url.lastPathComponent,
            title: title ?? base.replacingOccurrences(of: "^\\d+[\\s._-]+", with: "", options: .regularExpression),
            number: number,
            duration: duration
        )
    }

    /// Prima per titolo, poi per numero di brano, poi in ordine. Non scambia mai due brani già riconosciuti.
    static func assign(_ files: [Imported], to record: inout Record) {
        if record.tracks.isEmpty {
            let ordered = files.sorted { ($0.number ?? .max, $0.file) < ($1.number ?? .max, $1.file) }
            let tracks = ordered.map { Track(position: "", title: $0.title, duration: $0.duration, audioFile: $0.file) }
            record.tracks = Catalog.assignSides(tracks, disc: 0)
            return
        }

        var remaining = files
        func give(_ fileIndex: Int, to trackIndex: Int) {
            let file = remaining.remove(at: fileIndex)
            record.tracks[trackIndex].audioFile = file.file
            if record.tracks[trackIndex].duration == nil { record.tracks[trackIndex].duration = file.duration }
        }

        for index in record.tracks.indices where record.tracks[index].audioFile == nil {
            let wanted = plain(record.tracks[index].title)
            guard !wanted.isEmpty else { continue }
            if let match = remaining.firstIndex(where: { plain($0.title) == wanted })
                ?? remaining.firstIndex(where: { wanted.count > 3 && plain($0.title).contains(wanted) }) {
                give(match, to: index)
            }
        }
        for index in record.tracks.indices where record.tracks[index].audioFile == nil {
            if let match = remaining.firstIndex(where: { $0.number == index + 1 }) { give(match, to: index) }
        }
        for index in record.tracks.indices where record.tracks[index].audioFile == nil && !remaining.isEmpty {
            give(0, to: index)
        }
        // File in più: diventano brani aggiuntivi, così non si perde nulla.
        let lastSide = record.sides.last ?? "A"
        for file in remaining {
            let count = record.tracks(onSide: lastSide).count + 1
            record.tracks.append(
                Track(position: "\(lastSide)\(count)", title: file.title, duration: file.duration, audioFile: file.file))
        }
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "\\(.*?\\)|\\[.*?\\]", with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }
}
