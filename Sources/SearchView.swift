import SwiftUI

struct SearchView: View {
    @ObservedObject var model: PlayerModel
    let onOpenPlayer: () -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    ContentUnavailableView(
                        "Rechercher",
                        systemImage: "magnifyingglass",
                        description: Text("Titres, artistes ou albums de ta bibliothèque.")
                    )
                } else {
                    results(for: text)
                }
            }
            .appBackground()
            .navigationTitle("Recherche")
            .searchable(text: $query, prompt: "Titres, artistes, albums")
            .libraryDestinations(model: model, onOpenPlayer: onOpenPlayer)
            .miniPlayerInset(model: model, onOpen: onOpenPlayer)
        }
    }

    private func results(for text: String) -> some View {
        let artists = model.artistGroups.filter { $0.name.localizedStandardContains(text) }
        let albums = model.albumGroups.filter { $0.title.localizedStandardContains(text) }
        let tracks = model.tracks.filter {
            $0.title.localizedStandardContains(text)
                || $0.artist.localizedStandardContains(text)
                || $0.album.localizedStandardContains(text)
        }

        return Group {
            if artists.isEmpty && albums.isEmpty && tracks.isEmpty {
                ContentUnavailableView.search(text: text)
            } else {
                List {
                    if !artists.isEmpty {
                        Section("Artistes") {
                            ForEach(artists) { artist in
                                NavigationLink(value: ArtistRoute(name: artist.name)) {
                                    ArtistRow(artist: artist)
                                }
                            }
                        }
                    }
                    if !albums.isEmpty {
                        Section("Albums") {
                            ForEach(albums) { album in
                                NavigationLink(value: AlbumRoute(title: album.title)) {
                                    AlbumRow(album: album)
                                }
                            }
                        }
                    }
                    if !tracks.isEmpty {
                        Section("Titres") {
                            ForEach(tracks) { track in
                                TrackButtonRow(model: model, track: track, queue: tracks)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
