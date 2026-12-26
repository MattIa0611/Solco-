import SwiftUI

@main
struct SolcoApp: App {
    @State private var library = Library()
    @State private var player = Player()

    var body: some Scene {
        WindowGroup {
            CollectionView()
                .environment(library)
                .environment(player)
                .task {
                    // La scena 3D si prepara subito: aprendo un disco è già pronta.
                    try? await Task.sleep(for: .milliseconds(400))
                    _ = StageScene.shared
                }
        }
    }
}
