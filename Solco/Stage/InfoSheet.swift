import PhotosUI
import SwiftUI

struct InfoSheet: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    let id: UUID
    let onDelete: () -> Void

    @State private var importing = false
    @State private var problem: String?
    @State private var confirming = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            if let record = library.record(id) {
                List {
                    music(record)
                    ForEach(record.sides, id: \.self) { side in
                        let tracks = record.tracks(onSide: side)
                        if !tracks.isEmpty {
                            Section("Lato \(side)") {
                                ForEach(tracks) { row($0, record) }
                            }
                        }
                    }
                    details(record)
                    Section {
                        Button("Elimina dalla collezione", systemImage: "trash", role: .destructive) { confirming = true }
                    }
                }
                .navigationTitle(record.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fine", systemImage: "checkmark") { dismiss() }
                    }
                }
                .confirmationDialog("Eliminare \(record.title)?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Elimina disco e musica importata", role: .destructive) {
                        if player.record?.id == id { player.stop() }
                        dismiss()
                        onDelete()
                        library.remove(id)
                    }
                } message: {
                    Text("I file musicali originali fuori dall'app non vengono toccati.")
                }
                .musicImporter(isPresented: $importing, record: id, problem: $problem)
                .alert("Musica non importata", isPresented: .constant(problem != nil)) {
                    Button("OK") { problem = nil }
                } message: {
                    Text(problem ?? "")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { library.setFront(data, for: id) }
            }
        }
    }

    private func music(_ record: Record) -> some View {
        Section {
            Button("Importa file o una cartella", systemImage: "square.and.arrow.down") { importing = true }
            if !record.hasFront {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Aggiungi la foto della tua copertina", systemImage: "photo")
                }
            }
        } footer: {
            Text("I file vengono copiati nell'app e abbinati ai brani dal titolo o dal numero.")
        }
    }

    private func row(_ track: Track, _ record: Record) -> some View {
        let current = player.track?.id == track.id && player.record?.id == record.id
        return Button { player.play(track, of: record) } label: {
            HStack(spacing: 12) {
                Text(track.position).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 28, alignment: .leading)
                Text(track.title).foregroundStyle(track.audioFile == nil ? .secondary : .primary)
                Spacer()
                if current {
                    Image(systemName: "speaker.wave.2.fill")
                        .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        .accessibilityLabel("In riproduzione")
                }
                if let duration = track.duration {
                    Text(duration.clock).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .disabled(track.audioFile == nil)
        .swipeActions {
            if let file = track.audioFile {
                Button("Togli il file", systemImage: "minus.circle", role: .destructive) { detach(file, track, record) }
            }
        }
    }

    private func detach(_ file: String, _ track: Track, _ record: Record) {
        library.update(record.id) { item in
            guard let index = item.tracks.firstIndex(where: { $0.id == track.id }) else { return }
            item.tracks[index].audioFile = nil
        }
        if let updated = library.record(record.id) { player.refresh(updated) }
        try? FileManager.default.removeItem(at: Folders.audio(record.id, file))
    }

    private func details(_ record: Record) -> some View {
        Section {
            field("Anno", record.year)
            field("Paese", record.country)
            field("Etichetta", record.label)
            field("Catalogo", record.catalogNumber)
            field("Formato", record.format)
            field("Codice a barre", record.barcode)
            HStack {
                Text("Colore del disco")
                Spacer()
                HStack(spacing: -6) {
                    ForEach(Array(record.pressing.colors.enumerated()), id: \.offset) { _, color in
                        Circle().fill(color.color).stroke(.secondary, lineWidth: 0.5).frame(width: 20, height: 20)
                    }
                }
                .accessibilityHidden(true)
                Text(record.pressing.text ?? "Nero").foregroundStyle(.secondary)
            }
            if let link = record.sourceURL.flatMap({ URL(string: $0) }) {
                Link("Scheda del catalogo", destination: link)
            }
        } header: {
            Text("Questa edizione")
        } footer: {
            if !record.pressing.declared {
                Text("Il catalogo non indica un colore, quindi il disco è mostrato nero.")
            }
        }
    }

    @ViewBuilder
    private func field(_ name: String, _ value: String?) -> some View {
        if let value, !value.isEmpty { LabeledContent(name, value: value) }
    }
}
