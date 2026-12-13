import SwiftUI

struct HomeView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var stats: StatsStore
    let onOpenPlayer: () -> Void
    @State private var showSettings = false

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Bonjour"
        case 12..<18: return "Bon après-midi"
        default: return "Bonsoir"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if model.tracks.isEmpty {
                    ContentUnavailableView(
                        "Bienvenue",
                        systemImage: "music.note.house",
                        description: Text("Importe des morceaux depuis l'onglet Bibliothèque pour remplir ton accueil.")
                    )
                    .padding(.top, 60)
                } else {
                    content
                }
            }
            .appBackground()
            .navigationTitle(greeting)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(model: model)
            }
            .libraryDestinations(model: model, onOpenPlayer: onOpenPlayer)
            .navigationDestination(for: UUID.self) { id in
                PlaylistDetailView(model: model, playlistID: id, onOpenPlayer: onOpenPlayer)
            }
            .miniPlayerInset(model: model, onOpen: onOpenPlayer)
        }
    }

    private var content: some View {
        let recent = model.recentTracks
        let playlists = Array(model.playlists.prefix(6))

        // Artistes préférés d'après les statistiques, sinon les premiers artistes de la bibliothèque
        let allArtists = model.artistGroups
        let ranked = stats.summary(for: .all).artists
        let favorites = ranked.compactMap { entry in
            allArtists.first { $0.name == entry.id }
        }
        let hasStats = !favorites.isEmpty
        let artists = Array((hasStats ? favorites : allArtists).prefix(12))
        let albums = Array(model.albumGroups.prefix(12))

        return VStack(alignment: .leading, spacing: 28) {
            if !playlists.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: playlist.id) {
                            PlaylistShortcut(
                                name: playlist.name,
                                artworkData: model.playlistTracks(playlist).compactMap { $0.artworkData }.first
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }

            if !recent.isEmpty {
                section("Écoutés récemment") {
                    ForEach(recent.prefix(15)) { track in
                        Button {
                            model.play(track, in: recent)
                        } label: {
                            HomeCard(artworkData: track.artworkData, title: track.title, subtitle: track.artist)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !artists.isEmpty {
                section(hasStats ? "Tes artistes préférés" : "Artistes") {
                    ForEach(artists) { artist in
                        NavigationLink(value: ArtistRoute(name: artist.name)) {
                            HomeCard(
                                artworkData: artist.artworkData,
                                title: artist.name,
                                subtitle: trackCountText(artist.tracks.count),
                                circular: true
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !albums.isEmpty {
                section("Tes albums") {
                    ForEach(albums) { album in
                        NavigationLink(value: AlbumRoute(title: album.title)) {
                            HomeCard(artworkData: album.artworkData, title: album.title, subtitle: album.artist)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3)
                .bold()
                .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    content()
                }
                .padding(.horizontal)
            }
        }
    }
}

struct HomeCard: View {
    let artworkData: Data?
    let title: String
    let subtitle: String
    var circular = false
    var size: CGFloat = 130

    private var textAlignment: Alignment {
        circular ? .center : .leading
    }

    var body: some View {
        VStack(spacing: 6) {
            Color.clear
                .frame(width: size, height: size)
                .overlay { CoverView(data: artworkData) }
                .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))
            Text(title)
                .font(.subheadline)
                .bold()
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: textAlignment)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: textAlignment)
            }
        }
        .frame(width: size)
    }
}

struct PlaylistShortcut: View {
    let name: String
    let artworkData: Data?

    var body: some View {
        HStack(spacing: 10) {
            CoverView(data: artworkData)
                .frame(width: 52, height: 52)
                .clipped()
            Text(name)
                .font(.subheadline)
                .bold()
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
