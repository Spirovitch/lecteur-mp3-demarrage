import SwiftUI

// MARK: - Regroupements par artiste et par album

struct ArtistRoute: Hashable { let name: String }
struct AlbumRoute: Hashable { let title: String }

struct ArtistGroup: Identifiable {
    let name: String
    let tracks: [Track]
    var id: String { name }
    var artworkData: Data? { tracks.compactMap { $0.artworkData }.first }
}

struct AlbumGroup: Identifiable {
    let title: String
    let artist: String
    let tracks: [Track]
    var id: String { title }
    var artworkData: Data? { tracks.compactMap { $0.artworkData }.first }
}

private func albumOrder(_ a: Track, _ b: Track) -> Bool {
    switch (a.trackNumber, b.trackNumber) {
    case let (x?, y?) where x != y:
        return x < y
    case (_?, nil):
        return true
    case (nil, _?):
        return false
    default:
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
}

extension PlayerModel {
    var artistGroups: [ArtistGroup] {
        Dictionary(grouping: tracks, by: { $0.artist })
            .map { ArtistGroup(name: $0.key, tracks: $0.value.sorted(by: albumOrder)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var albumGroups: [AlbumGroup] {
        Dictionary(grouping: tracks, by: { $0.album })
            .map { entry -> AlbumGroup in
                let artists = Set(entry.value.map { $0.artist })
                let artist = artists.count == 1 ? (artists.first ?? "") : "Artistes divers"
                return AlbumGroup(title: entry.key, artist: artist, tracks: entry.value.sorted(by: albumOrder))
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

func trackCountText(_ count: Int) -> String {
    count > 1 ? "\(count) morceaux" : "\(count) morceau"
}

// MARK: - Lignes réutilisables

struct AddToPlaylistMenu: View {
    @ObservedObject var model: PlayerModel
    let trackID: String

    var body: some View {
        Menu("Ajouter à une playlist") {
            if model.playlists.isEmpty {
                Text("Aucune playlist")
            } else {
                ForEach(model.playlists) { playlist in
                    Button(playlist.name) {
                        model.addTracks([trackID], to: playlist.id)
                    }
                }
            }
        }
    }
}

/// Ligne de morceau : un toucher lance la lecture dans la liste `queue`.
struct TrackButtonRow: View {
    @ObservedObject var model: PlayerModel
    let track: Track
    let queue: [Track]
    @State private var confirmDelete = false

    var body: some View {
        Button {
            model.play(track, in: queue)
        } label: {
            TrackRow(track: track, isCurrent: model.current?.id == track.id)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                model.playNext(track)
            } label: {
                Label("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button {
                model.addToQueue(track)
            } label: {
                Label("Ajouter à la file d'attente", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            AddToPlaylistMenu(model: model, trackID: track.id)
            Divider()
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Supprimer de l'app", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
        .confirmationDialog(
            "Supprimer « \(track.title) » de l'app ?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Supprimer", role: .destructive) { model.deleteTrack(track) }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Le fichier importé sera effacé de l'app. L'original dans Fichiers n'est pas touché.")
        }
    }
}

struct ArtistRow: View {
    let artist: ArtistGroup

    var body: some View {
        HStack(spacing: 12) {
            CoverView(data: artist.artworkData)
                .frame(width: 48, height: 48)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .lineLimit(1)
                Text(trackCountText(artist.tracks.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct AlbumRow: View {
    let album: AlbumGroup

    var body: some View {
        HStack(spacing: 12) {
            CoverView(data: album.artworkData)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct AlbumCard: View {
    let album: AlbumGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { CoverView(data: album.artworkData) }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(album.title)
                .font(.subheadline)
                .bold()
                .lineLimit(1)
            Text(album.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Pages de détail

extension View {
    /// Destinations de navigation vers les pages artiste et album.
    func libraryDestinations(model: PlayerModel, onOpenPlayer: @escaping () -> Void) -> some View {
        self
            .navigationDestination(for: ArtistRoute.self) { route in
                ArtistDetailView(model: model, name: route.name, onOpenPlayer: onOpenPlayer)
            }
            .navigationDestination(for: AlbumRoute.self) { route in
                AlbumDetailView(model: model, title: route.title, onOpenPlayer: onOpenPlayer)
            }
    }
}

struct CollectionDetailView: View {
    @ObservedObject var model: PlayerModel
    let title: String
    let subtitle: String
    let artworkData: Data?
    let tracks: [Track]
    let onOpenPlayer: () -> Void

    var body: some View {
        List {
            VStack(spacing: 6) {
                Color.clear
                    .frame(width: 200, height: 200)
                    .overlay { CoverView(data: artworkData) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
                Text(title)
                    .font(.title2)
                    .bold()
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)

            Button {
                if let first = tracks.first {
                    model.play(first, in: tracks)
                }
            } label: {
                Label("Lecture", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .listRowSeparator(.hidden)

            ForEach(tracks) { track in
                TrackButtonRow(model: model, track: track, queue: tracks)
            }
        }
        .listStyle(.plain)
        .appBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerInset(model: model, onOpen: onOpenPlayer)
    }
}

struct ArtistDetailView: View {
    @ObservedObject var model: PlayerModel
    let name: String
    let onOpenPlayer: () -> Void

    var body: some View {
        if let artist = model.artistGroups.first(where: { $0.name == name }) {
            CollectionDetailView(
                model: model,
                title: artist.name,
                subtitle: trackCountText(artist.tracks.count),
                artworkData: artist.artworkData,
                tracks: artist.tracks,
                onOpenPlayer: onOpenPlayer
            )
        }
    }
}

struct AlbumDetailView: View {
    @ObservedObject var model: PlayerModel
    let title: String
    let onOpenPlayer: () -> Void

    var body: some View {
        if let album = model.albumGroups.first(where: { $0.title == title }) {
            CollectionDetailView(
                model: model,
                title: album.title,
                subtitle: album.artist + " · " + trackCountText(album.tracks.count),
                artworkData: album.artworkData,
                tracks: album.tracks,
                onOpenPlayer: onOpenPlayer
            )
        }
    }
}
