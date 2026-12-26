import SwiftUI

struct CollectionView: View {
    enum Order: String, CaseIterable {
        case added = "Aggiunti di recente"
        case artist = "Artista"
        case title = "Titolo"
        case year = "Anno"
    }

    @Environment(Library.self) private var library
    @Environment(Player.self) private var player

    @State private var path: [UUID] = []
    @State private var query = ""
    @AppStorage("ordine") private var order = Order.added
    @State private var scanning = false
    @State private var settings = false
    @State private var problemSeen = false
    @Namespace private var covers

    private var shown: [Record] {
        let found = query.isEmpty ? library.records : library.records.filter {
            "\($0.title) \($0.artist) \($0.label ?? "") \($0.year ?? "")".localizedStandardContains(query)
        }
        switch order {
        case .added: return found.sorted { $0.addedAt > $1.addedAt }
        case .artist: return found.sorted { $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
        case .title: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .year: return found.sorted { ($0.year ?? "9999") < ($1.year ?? "9999") }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("I miei vinili")
                .toolbar { toolbar }
                .navigationDestination(for: UUID.self) { id in
                    StageView(id: id).navigationTransition(.zoom(sourceID: id, in: covers))
                }
        }
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { id in path = [id] }
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .alert("Attenzione", isPresented: .constant(library.loadProblem != nil && !problemSeen)) {
            Button("OK") { problemSeen = true }
        } message: {
            Text(library.loadProblem ?? "")
        }
        #if DEBUG
        .task { await Demo.run(library, player, path: $path) }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if library.records.isEmpty {
            ContentUnavailableView {
                Label("Nessun vinile", systemImage: "opticaldisc")
            } description: {
                Text("Scansiona il codice a barre di un disco per iniziare.")
            } actions: {
                Button("Scansiona un vinile", systemImage: "barcode.viewfinder") { scanning = true }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18)], spacing: 26) {
                    ForEach(shown) { record in
                        NavigationLink(value: record.id) {
                            RecordCell(record: record)
                                .matchedTransitionSource(id: record.id, in: covers)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
                .animation(.smooth, value: shown.map(\.id))
            }
            .searchable(text: $query, prompt: "Cerca nella collezione")
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .safeAreaInset(edge: .bottom) {
                if let record = player.record, let track = player.track {
                    MiniPlayer(record: record, track: track) { path = [record.id] }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Altro", systemImage: "ellipsis") {
                Picker("Ordina per", selection: $order) {
                    ForEach(Order.allCases, id: \.self) { Text($0.rawValue) }
                }
                Button("Impostazioni", systemImage: "gearshape") { settings = true }
            }
        }
        if !library.records.isEmpty {
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Scansiona un vinile", systemImage: "barcode.viewfinder") { scanning = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// Copertina con il bordo del disco, nel suo colore vero, che spunta a destra.
private struct RecordCell: View {
    let record: Record

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GeometryReader { space in
                let side = space.size.width * 0.9
                ZStack(alignment: .leading) {
                    Circle()
                        .fill(record.pressing.mainColor.color)
                        .stroke(.white.opacity(0.14), lineWidth: 1)
                        .frame(width: side * 0.95, height: side * 0.95)
                        .offset(x: space.size.width - side * 0.95)
                    CoverImage(record: record)
                        .frame(width: side, height: side)
                        .clipShape(.rect(cornerRadius: 3))
                        .shadow(color: .black.opacity(0.3), radius: 6, x: 3, y: 3)
                }
                .frame(height: side)
            }
            .aspectRatio(1 / 0.9, contentMode: .fit)

            VStack(alignment: .leading, spacing: 1) {
                Text(record.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(record.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct MiniPlayer: View {
    @Environment(Player.self) private var player
    let record: Record
    let track: Track
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    CoverImage(record: record)
                        .id(record.id)
                        .frame(width: 42, height: 42)
                        .clipShape(.rect(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(record.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button(player.isPlaying ? "Pausa" : "Riproduci",
                   systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                player.isPlaying ? player.pause() : player.resume()
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(width: 44, height: 44)
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}
