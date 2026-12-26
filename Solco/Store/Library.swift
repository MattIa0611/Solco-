import Foundation
import Observation

/// Cartelle dell'app. Stanno in Documenti, quindi si vedono e si copiano dall'app File.
enum Folders {
    static let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let covers = root.appending(path: "Copertine", directoryHint: .isDirectory)
    static let music = root.appending(path: "Musica", directoryHint: .isDirectory)
    static let collection = root.appending(path: "collezione.json")

    static func prepare() {
        for folder in [covers, music] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    static func front(_ id: UUID) -> URL { covers.appending(path: "\(id.uuidString)-fronte.jpg") }
    static func back(_ id: UUID) -> URL { covers.appending(path: "\(id.uuidString)-retro.jpg") }
    static func music(_ id: UUID) -> URL { music.appending(path: id.uuidString, directoryHint: .isDirectory) }
    static func audio(_ id: UUID, _ name: String) -> URL { music(id).appending(path: name) }
}

/// La collezione, salvata a ogni modifica.
@MainActor
@Observable
final class Library {
    private(set) var records: [Record] = []
    private(set) var loadProblem: String?

    init() {
        Folders.prepare()
        load()
    }

    func record(_ id: UUID) -> Record? { records.first { $0.id == id } }

    func existing(barcode: String) -> Record? {
        let codes = Set(Catalog.variants(of: barcode))
        return records.first { record in
            guard let own = record.barcode else { return false }
            return !codes.isDisjoint(with: Catalog.variants(of: own))
        }
    }

    @discardableResult
    func add(_ item: CatalogRecord) throws -> Record {
        var record = item.record
        if let front = item.front {
            try front.write(to: Folders.front(record.id), options: .atomic)
            record.hasFront = true
        }
        if let back = item.back {
            try back.write(to: Folders.back(record.id), options: .atomic)
            record.hasBack = true
        }
        records.insert(record, at: 0)
        do {
            try write()
        } catch {
            records.removeAll { $0.id == record.id }
            throw error
        }
        return record
    }

    /// Sostituisce le foto con la scansione della copertina che l'utente ha in mano.
    func setCover(front: Data?, back: Data?, for id: UUID) {
        let savedFront = front.map { (try? $0.write(to: Folders.front(id), options: .atomic)) != nil } ?? false
        let savedBack = back.map { (try? $0.write(to: Folders.back(id), options: .atomic)) != nil } ?? false
        guard savedFront || savedBack else { return }
        ImageStore.shared.forget(id)
        update(id) { record in
            if savedFront { record.hasFront = true }
            if savedBack { record.hasBack = true }
            record.coverVersion = (record.coverVersion ?? 0) + 1
        }
    }

    func update(_ id: UUID, _ change: (inout Record) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        save()
    }

    func remove(_ id: UUID) {
        records.removeAll { $0.id == id }
        save()
        ImageStore.shared.forget(id)
        for url in [Folders.front(id), Folders.back(id), Folders.music(id)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Disco

    private func load() {
        guard let data = try? Data(contentsOf: Folders.collection) else { return }
        do {
            records = try JSONDecoder().decode([Record].self, from: data)
        } catch {
            // Mai sovrascrivere una collezione illeggibile: se ne tiene una copia.
            let copy = Folders.root.appending(path: "collezione-da-recuperare.json")
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: Folders.collection, to: copy)
            loadProblem = "Non riesco a leggere la collezione salvata. Ne ho messo una copia nell'app File, cartella Solco."
        }
    }

    private func write() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(records).write(to: Folders.collection, options: .atomic)
    }

    private func save() {
        do {
            try write()
        } catch {
            loadProblem = "Non riesco a salvare la collezione. Controlla lo spazio libero sull'iPhone."
        }
    }

    #if DEBUG
    func replaceForDemo(_ demo: [Record]) { records = demo }
    #endif
}
