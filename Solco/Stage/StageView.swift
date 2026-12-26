import SwiftUI
import UniformTypeIdentifiers

/// Pagina di un disco: la confezione in 3D con i comandi in Liquid Glass.
struct StageView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    let id: UUID

    @State private var scene = StageScene.shared
    @State private var showInfo = false
    @State private var importing = false
    @State private var importProblem: String?
    @Namespace private var glass

    var body: some View {
        ZStack {
            StageContainer(scene: scene).ignoresSafeArea()
            if let record = library.record(id) {
                VStack(spacing: 14) {
                    Spacer()
                    controls(record)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let record = library.record(id), record.discCount > 1 {
                    Menu("Disco \(scene.disc + 1)", systemImage: "opticaldisc") {
                        ForEach(0..<record.discCount, id: \.self) { index in
                            Button("Disco \(index + 1)") { scene.choose(disc: index) }
                        }
                    }
                }
                Button("Brani e dettagli", systemImage: "music.note.list") { showInfo = true }
            }
        }
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
        .onChange(of: library.record(id)) { refresh() }
        .onChange(of: player.isPlaying) { followMusic() }
        .onChange(of: player.track) { followMusic() }
        .onDisappear { scene.leave() }
        .sheet(isPresented: $showInfo) {
            InfoSheet(id: id) { dismiss() }
        }
        .musicImporter(isPresented: $importing, record: id, problem: $importProblem)
        .alert("Musica non importata", isPresented: .constant(importProblem != nil)) {
            Button("OK") { importProblem = nil }
        } message: {
            Text(importProblem ?? "")
        }
    }

    private func refresh() {
        guard let record = library.record(id) else { return }
        scene.show(record)
        player.refresh(record)
        followMusic()
    }

    private func followMusic() {
        let mine = player.record?.id == id
        scene.spinning = mine && player.isPlaying
        if mine, let side = player.track?.side { scene.present(side: side) }
    }

    // MARK: - Comandi

    private func controls(_ record: Record) -> some View {
        VStack(spacing: 14) {
            if let problem = scene.problem ?? player.problem {
                Text(problem)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
            }
            GlassEffectContainer(spacing: 18) {
                switch scene.phase {
                case .closed, .returning:
                    closedControls(record)
                case .opening:
                    openingControls
                case .out:
                    outControls(record)
                }
            }
        }
        .animation(.smooth(duration: 0.45), value: scene.phase)
    }

    private func closedControls(_ record: Record) -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text(record.title).font(.title2.weight(.bold)).lineLimit(2)
                Text(record.artist).font(.body).lineLimit(1).opacity(0.8)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 8)

            Button { scene.open() } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .frame(width: 78, height: 78)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .glassEffect(.regular.interactive(), in: .circle)
            .glassEffectID("play", in: glass)
            .disabled(!scene.ready || scene.phase == .returning)
            .accessibilityLabel("Apri la confezione")
        }
        .frame(maxWidth: .infinity)
    }

    private var openingControls: some View {
        HStack(spacing: 12) {
            Button { scene.close() } label: {
                Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 54, height: 54)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Richiudi la confezione")

            Button { scene.pullOut() } label: {
                Label("Trascina fuori il disco", systemImage: "arrow.right")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .frame(height: 54)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("play", in: glass)
            .accessibilityLabel("Estrai il disco")
        }
        .foregroundStyle(.white)
    }

    private func outControls(_ record: Record) -> some View {
        let mine = player.record?.id == record.id
        return VStack(spacing: 14) {
            if mine, let track = player.track {
                NowPlaying(track: track)
            } else if record.playableTracks.isEmpty {
                Button { importing = true } label: {
                    Label("Aggiungi la tua musica", systemImage: "plus")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .frame(height: 50)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            }

            HStack(spacing: 4) {
                control("Riponi il disco", "arrow.down.left.square") {
                    if mine { player.pause() }
                    scene.close()
                }
                control("Brano precedente", "backward.fill") { player.skip(-1) }
                    .disabled(!mine)
                Button {
                    player.toggle(record, side: record.sideName(disc: scene.disc, face: scene.face))
                } label: {
                    Image(systemName: mine && player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 72, height: 64)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(record.playableTracks.isEmpty)
                .accessibilityLabel(mine && player.isPlaying ? "Pausa" : "Riproduci")
                control("Brano successivo", "forward.fill") { player.skip(1) }
                    .disabled(!mine)
                control("Gira il disco", "arrow.trianglehead.2.clockwise.rotate.90") { scene.turnOver() }
            }
            .padding(.horizontal, 10)
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("play", in: glass)
        }
        .foregroundStyle(.white)
    }

    private func control(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 56, height: 64)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Brano in corso con la barra per spostarsi.
private struct NowPlaying: View {
    @Environment(Player.self) private var player
    let track: Track
    @State private var scrub: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = max(player.duration, 1)
            let time = scrub ?? player.currentTime
            VStack(spacing: 6) {
                HStack {
                    Text(track.position).foregroundStyle(.secondary)
                    Text(track.title).lineLimit(1)
                    Spacer()
                    Text("\(time.clock) / \(duration.clock)").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                Slider(value: Binding(get: { min(time, duration) }, set: { scrub = $0 }), in: 0...duration) { editing in
                    if !editing, let target = scrub {
                        player.seek(to: target)
                        scrub = nil
                    }
                }
                .tint(.white)
                .accessibilityLabel("Posizione nel brano")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}

// MARK: - Importazione

extension View {
    func musicImporter(isPresented: Binding<Bool>, record: UUID, problem: Binding<String?>) -> some View {
        modifier(MusicImport(isPresented: isPresented, record: record, problem: problem))
    }
}

private struct MusicImport: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var isPresented: Bool
    let record: UUID
    @Binding var problem: String?
    @State private var working = false

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.audio, .folder],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            let files = try await MusicImporter.copy(urls, into: record)
                            if files.isEmpty {
                                problem = "Non ho trovato file audio nella selezione."
                            } else {
                                library.update(record) { MusicImporter.assign(files, to: &$0) }
                            }
                        } catch {
                            problem = "Non riesco a copiare i file. Se sono su iCloud, scaricali prima nell'app File."
                        }
                    }
                case .failure:
                    problem = "Non riesco ad aprire i file scelti."
                }
            }
            .overlay {
                if working {
                    ProgressView("Importo la musica…")
                        .padding(24)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26))
                }
            }
    }
}
