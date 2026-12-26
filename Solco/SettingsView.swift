import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token = Keychain.discogsToken ?? ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Token personale", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link("Crea il token gratuito su Discogs",
                         destination: URL(string: "https://www.discogs.com/settings/developers")!)
                } header: {
                    Text("Colori reali da Discogs")
                } footer: {
                    Text("Discogs descrive il colore di quasi ogni edizione. Senza token l'app usa MusicBrainz, che spesso non lo indica. Il token resta solo su questo iPhone.")
                }
                Section {
                    Link("MusicBrainz", destination: URL(string: "https://musicbrainz.org")!)
                    Link("Cover Art Archive", destination: URL(string: "https://coverartarchive.org")!)
                    Link("Discogs", destination: URL(string: "https://www.discogs.com")!)
                } header: {
                    Text("Da dove arrivano i dati")
                } footer: {
                    Text("Questa app usa l'API di Discogs ma non è affiliata, sponsorizzata o approvata da Discogs.")
                }
                Section {
                    Text("Collezione, copertine e musica sono nell'app File, in Su iPhone, cartella Solco. Copiala per averne una riserva.")
                        .font(.subheadline)
                }
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine", systemImage: "checkmark") {
                        Keychain.discogsToken = token
                        dismiss()
                    }
                }
            }
        }
    }
}
