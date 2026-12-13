import SwiftUI
import UniformTypeIdentifiers

enum LibrarySection: String, CaseIterable, Identifiable {
    case titres = "Titres"
    case artistes = "Artistes"
    case albums = "Albums"

    var id: String { rawValue }
}

struct LibraryView: View {
    @ObservedObject var model: PlayerModel
    let onOpenPlayer: () -> Void
    @State private var showImporter = false
    @State private var section: LibrarySection = .titres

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
                    VStack(spacing: 0) {
                        Picker("Affichage", selection: $section) {
                            ForEach(LibrarySection.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        .padding(.bottom, 8)

                        switch section {
                        case .titres:
                            TrackListView(model: model, tracks: model.tracks)
                        case .artistes:
                            ArtistsListView(model: model)
                        case .albums:
                            AlbumsGridView(model: model)
                        }
                    }
                }
            }
            .appBackground()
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
            .libraryDestinations(model: model, onOpenPlayer: onOpenPlayer)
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

struct TrackListView: View {
    @ObservedObject var model: PlayerModel
    let tracks: [Track]

    var body: some View {
        List(tracks) { track in
            TrackButtonRow(model: model, track: track, queue: tracks)
        }
        .listStyle(.plain)
    }
}

struct ArtistsListView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        List(model.artistGroups) { artist in
            NavigationLink(value: ArtistRoute(name: artist.name)) {
                ArtistRow(artist: artist)
            }
        }
        .listStyle(.plain)
    }
}

struct AlbumsGridView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                ForEach(model.albumGroups) { album in
                    NavigationLink(value: AlbumRoute(title: album.title)) {
                        AlbumCard(album: album)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }
}
