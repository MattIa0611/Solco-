import SwiftUI
import UIKit

struct ScannerView: View {
    enum Step: Equatable {
        case aiming
        case searching
        case adding
        case choosing([Candidate])
        case added(Record)
        case duplicate(Record)
        case notFound
        case failed(String)
    }

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let onOpen: (UUID) -> Void

    @State private var camera = ScannerCamera()
    @State private var access: ScannerCamera.Access?
    @State private var step: Step = .aiming
    @State private var barcode: String?
    @State private var torch = false
    @State private var manual = false
    @State private var typed = ""
    @State private var work: Task<Void, Never>?
    @State private var editions: [Candidate] = []
    @State private var scanningCover: Record?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if access == .granted {
                CameraPreview(session: camera.session).ignoresSafeArea()
                frame
            }
            VStack(spacing: 0) {
                topBar
                Spacer()
                card
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .task {
            camera.onCode = { code in found(code) }
            access = await camera.start()
        }
        .onDisappear {
            work?.cancel()
            camera.stop()
        }
        .alert("Cerca un vinile", isPresented: $manual) {
            TextField("Codice a barre o titolo", text: $typed)
            Button("Cerca") { searchTyped() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Scrivi le cifre sotto il codice a barre, oppure artista e titolo.")
        }
        .fullScreenCover(item: $scanningCover) { record in
            CoverScanner { front, back in
                library.setCover(front: front, back: back, for: record.id)
                if let updated = library.record(record.id) { step = .added(updated) }
                scanningCover = nil
                Task { access = await camera.start() }
            }
            .ignoresSafeArea()
        }
        .sensoryFeedback(trigger: step) { _, new in
            switch new {
            case .added: .success
            case .notFound, .failed: .error
            case .searching: .impact(weight: .medium)
            default: nil
            }
        }
    }

    // MARK: - Parti

    private var topBar: some View {
        HStack {
            Button("Chiudi", systemImage: "xmark") { dismiss() }
            Spacer()
            Button("Scrivi a mano", systemImage: "keyboard") { typed = ""; manual = true }
            if access == .granted {
                Button(torch ? "Spegni la luce" : "Accendi la luce",
                       systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill") {
                    torch.toggle()
                    camera.setTorch(torch)
                }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var frame: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(.white.opacity(step == .aiming ? 0.9 : 0.25), lineWidth: 3)
            .frame(width: 290, height: 170)
            .animation(.smooth, value: step)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var card: some View {
        Group {
            switch step {
            case .aiming:
                aimingCard
            case .searching:
                waiting("Cerco questo disco…")
            case .adding:
                waiting("Scarico copertina e brani…")
            case .choosing(let list):
                chooser(list)
            case .added(let record):
                result(record, title: "Aggiunto alla collezione", undo: true)
            case .duplicate(let record):
                result(record, title: "Ce l'hai già", undo: false)
            case .notFound:
                message("Nessun disco trovato", "Prova a cercarlo per artista e titolo.", button: "Cerca per titolo") {
                    typed = ""
                    manual = true
                }
            case .failed(let text):
                message("Ricerca non riuscita", text, button: "Riprova") {
                    if let barcode { search(barcode) } else { step = .aiming }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .animation(.smooth(duration: 0.35), value: step)
    }

    @ViewBuilder
    private var aimingCard: some View {
        switch access {
        case .denied:
            message("La fotocamera è disattivata", "Attivala nelle impostazioni dell'iPhone per scansionare.",
                    button: "Apri Impostazioni") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .unavailable:
            message("Nessuna fotocamera", "Puoi comunque scrivere il codice o il titolo.", button: "Scrivi a mano") {
                manual = true
            }
        default:
            Text("Inquadra il codice a barre sul retro della copertina")
                .font(.headline)
                .multilineTextAlignment(.center)
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).font(.headline)
        }
    }

    private func message(_ title: String, _ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                if step != .aiming {
                    Button("Nuova scansione") { reset() }.buttonStyle(.glass)
                }
                Button(button, action: action).buttonStyle(.glassProminent)
            }
        }
    }

    private func result(_ record: Record, title: String, undo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                CoverImage(record: record)
                    .id(record.id)
                    .frame(width: 112, height: 112)
                    .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline).foregroundStyle(.secondary)
                    Text(record.title).font(.headline).lineLimit(2)
                    Text(record.artist).font(.subheadline).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if undo { coverCheck(record) }
            HStack {
                Button("Scansiona un altro") { reset() }.buttonStyle(.glass)
                Spacer()
                Button("Apri") {
                    dismiss()
                    onOpen(record.id)
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    /// La copertina deve essere quella che l'utente ha in mano: qui può confrontarla e correggerla.
    @ViewBuilder
    private func coverCheck(_ record: Record) -> some View {
        if !record.hasFront {
            Text("Il catalogo non ha la foto di questa edizione.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Menu(record.hasFront ? "La copertina non è uguale alla tua?" : "Aggiungi la copertina") {
            if CoverScanner.isAvailable {
                Button("Scansiona la mia copertina", systemImage: "viewfinder") {
                    camera.stop()
                    scanningCover = record
                }
            }
            if editions.count > 1 {
                Button("Scegli un'altra edizione", systemImage: "square.stack") {
                    library.remove(record.id)
                    step = .choosing(editions)
                }
            }
            Button("Togli dalla collezione", systemImage: "trash", role: .destructive) {
                library.remove(record.id)
                reset()
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.glass)
    }

    private func chooser(_ list: [Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quale edizione hai?").font(.headline)
            Text("Confronta copertina, anno, etichetta e colore con il disco che hai in mano.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(list) { candidate in
                        Button { add(candidate) } label: { CandidateRow(candidate: candidate) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 330)
            .scrollBounceBehavior(.basedOnSize)
            Button("Nessuna di queste") { reset() }.buttonStyle(.glass)
        }
    }

    // MARK: - Azioni

    private func reset() {
        work?.cancel()
        barcode = nil
        step = .aiming
    }

    private func found(_ code: String) {
        guard step == .aiming, !manual else { return }
        search(code)
    }

    private func searchTyped() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let digits = text.filter(\.isNumber)
        if digits.count >= 8, text.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }) {
            search(digits)
        } else {
            barcode = nil
            run { try await Catalog.shared.search(text: text) }
        }
    }

    private func search(_ code: String) {
        barcode = code
        if let owned = library.existing(barcode: code) {
            step = .duplicate(owned)
            return
        }
        run { try await Catalog.shared.search(barcode: code) }
    }

    private func run(_ query: @escaping @Sendable () async throws -> [Candidate]) {
        work?.cancel()
        step = .searching
        work = Task {
            do {
                let list = try await query()
                guard !Task.isCancelled else { return }
                editions = list
                if list.isEmpty {
                    step = .notFound
                } else if list.count == 1, barcode != nil {
                    add(list[0])
                } else {
                    step = .choosing(list)
                }
            } catch {
                guard !Task.isCancelled else { return }
                step = .failed(error.localizedDescription)
            }
        }
    }

    private func add(_ candidate: Candidate) {
        work?.cancel()
        step = .adding
        let code = barcode
        work = Task {
            do {
                let item = try await Catalog.shared.load(candidate, barcode: code)
                guard !Task.isCancelled else { return }
                step = .added(try library.add(item))
            } catch {
                guard !Task.isCancelled else { return }
                step = .failed(error.localizedDescription)
            }
        }
    }
}

private struct CandidateRow: View {
    let candidate: Candidate

    var body: some View {
        let pressing = Pressing.parse(candidate.colorText)
        HStack(spacing: 12) {
            AsyncImage(url: candidate.thumbURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(width: 72, height: 72)
            .clipShape(.rect(cornerRadius: 5))

            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(candidate.artist).font(.footnote).lineLimit(1)
                Text(candidate.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                if let color = candidate.colorText, !color.isEmpty {
                    HStack(spacing: 6) {
                        if pressing.declared {
                            Circle().fill(pressing.mainColor.color)
                                .stroke(.white.opacity(0.4), lineWidth: 1)
                                .frame(width: 12, height: 12)
                        }
                        Text(color).font(.footnote).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}
