import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var model: PlayerModel
    let onOpenPlayer: () -> Void
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Group {
                if model.tracks.isEmpty {
                    ContentUnavailableView(
                        "Aucun morceau",
                        systemImage: "music.note",
                        description: Text("Touche + pour importer des MP3 depuis l'app Fichiers.")
                    )
                } else {
                    List(model.tracks) { track in
                        Button {
                            model.play(track)
                        } label: {
                            TrackRow(track: track, isCurrent: model.current?.id == track.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Menu("Ajouter à une playlist") {
                                if model.playlists.isEmpty {
                                    Text("Aucune playlist")
                                } else {
                                    ForEach(model.playlists) { playlist in
                                        Button(playlist.name) {
                                            model.addTracks([track.id], to: playlist.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Bibliothèque")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .miniPlayerInset(model: model, onOpen: onOpenPlayer)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await model.importFiles(urls) }
            }
        }
    }
}
