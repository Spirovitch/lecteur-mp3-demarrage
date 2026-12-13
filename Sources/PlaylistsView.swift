import SwiftUI

// MARK: - Liste des playlists

struct PlaylistsView: View {
    @ObservedObject var model: PlayerModel
    let onOpenPlayer: () -> Void
    @State private var showNewPlaylist = false
    @State private var newName = ""
    @State private var showRename = false
    @State private var renamingID: UUID?
    @State private var renameText = ""

    private func startRename(_ playlist: Playlist) {
        renamingID = playlist.id
        renameText = playlist.name
        showRename = true
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.playlists.isEmpty {
                    ContentUnavailableView(
                        "Aucune playlist",
                        systemImage: "square.stack",
                        description: Text("Touche + pour en créer une.")
                    )
                } else {
                    List {
                        ForEach(model.playlists) { playlist in
                            NavigationLink(value: playlist.id) {
                                PlaylistRow(
                                    name: playlist.name,
                                    count: model.playlistTracks(playlist).count
                                )
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    startRename(playlist)
                                } label: {
                                    Label("Renommer", systemImage: "pencil")
                                }
                                .tint(.orange)
                            }
                            .contextMenu {
                                Button {
                                    startRename(playlist)
                                } label: {
                                    Label("Renommer", systemImage: "pencil")
                                }
                            }
                        }
                        .onDelete { offsets in
                            model.deletePlaylists(at: offsets)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .appBackground()
            .navigationTitle("Playlists")
            .navigationDestination(for: UUID.self) { id in
                PlaylistDetailView(model: model, playlistID: id, onOpenPlayer: onOpenPlayer)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newName = ""
                        showNewPlaylist = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert("Nouvelle playlist", isPresented: $showNewPlaylist) {
                TextField("Nom", text: $newName)
                Button("Annuler", role: .cancel) { }
                Button("Créer") { model.createPlaylist(named: newName) }
            }
            .miniPlayerInset(model: model, onOpen: onOpenPlayer)
        }
        .alert("Renommer la playlist", isPresented: $showRename) {
            TextField("Nom", text: $renameText)
            Button("Annuler", role: .cancel) { }
            Button("Renommer") {
                if let id = renamingID {
                    model.renamePlaylist(id, to: renameText)
                }
            }
        }
    }
}

struct PlaylistRow: View {
    let name: String
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(white: 0.2))
                Image(systemName: "music.note.list")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1)
                Text(count > 1 ? "\(count) morceaux" : "\(count) morceau")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Détail d'une playlist

struct PlaylistDetailView: View {
    @ObservedObject var model: PlayerModel
    let playlistID: UUID
    let onOpenPlayer: () -> Void
    @State private var showAddTracks = false

    private var playlist: Playlist? {
        model.playlists.first { $0.id == playlistID }
    }

    var body: some View {
        if let playlist {
            content(for: playlist)
        }
    }

    private func content(for playlist: Playlist) -> some View {
        let items = model.playlistTracks(playlist)
        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "Playlist vide",
                    systemImage: "music.note",
                    description: Text("Touche + pour ajouter des morceaux.")
                )
            } else {
                List {
                    Button {
                        if let first = items.first {
                            model.play(first, in: items)
                        }
                    } label: {
                        Label("Lecture", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowSeparator(.hidden)

                    ForEach(items) { track in
                        Button {
                            model.play(track, in: items)
                        } label: {
                            TrackRow(track: track, isCurrent: model.current?.id == track.id)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        model.removeTracks(at: offsets, from: playlistID)
                    }
                    .onMove { source, destination in
                        model.moveTracks(from: source, to: destination, in: playlistID)
                    }
                }
                .listStyle(.plain)
            }
        }
        .appBackground()
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddTracks = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddTracks) {
            AddTracksView(model: model, playlistID: playlistID)
                .preferredColorScheme(.dark)
        }
        .miniPlayerInset(model: model, onOpen: onOpenPlayer)
    }
}

// MARK: - Ajout de morceaux à une playlist

struct AddTracksView: View {
    @ObservedObject var model: PlayerModel
    let playlistID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<String>()

    var body: some View {
        NavigationStack {
            List(model.tracks, selection: $selection) { track in
                TrackRow(track: track, isCurrent: false)
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(.active))
            .appBackground()
            .navigationTitle("Ajouter des morceaux")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ajouter") {
                        let ids = model.tracks.map { $0.id }.filter { selection.contains($0) }
                        model.addTracks(ids, to: playlistID)
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
    }
}
