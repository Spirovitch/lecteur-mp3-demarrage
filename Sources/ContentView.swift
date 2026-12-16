import SwiftUI

struct ContentView: View {
    @StateObject private var model = PlayerModel()
    @State private var showNowPlaying = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            HomeView(model: model, stats: model.stats) { showNowPlaying = true }
                .tabItem { Label("Accueil", systemImage: "house.fill") }
            LibraryView(model: model) { showNowPlaying = true }
                .tabItem { Label("Bibliothèque", systemImage: "music.note.list") }
            SearchView(model: model) { showNowPlaying = true }
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
            PlaylistsView(model: model) { showNowPlaying = true }
                .tabItem { Label("Playlists", systemImage: "square.stack") }
            StatsView(model: model, stats: model.stats) { showNowPlaying = true }
                .tabItem { Label("Stats", systemImage: "chart.bar.fill") }
        }
        .tint(.green)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView(model: model)
                .presentationDragIndicator(.visible)
        }
        .task {
            await model.loadLibrary()
            model.restoreState()
            await model.stats.syncNow()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.stats.syncNow() }
            } else {
                model.saveState()
            }
        }
    }
}

extension View {
    /// Place le mini-lecteur au-dessus de la barre d'onglets.
    func miniPlayerInset(model: PlayerModel, onOpen: @escaping () -> Void) -> some View {
        safeAreaInset(edge: .bottom) {
            MiniPlayer(model: model, onOpen: onOpen)
        }
    }
}

struct CoverView: View {
    let data: Data?

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color(white: 0.2)
                Image(systemName: "music.note")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            CoverView(data: track.artworkData)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .foregroundStyle(isCurrent ? Color.green : Color.primary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }
}

struct MiniPlayer: View {
    @ObservedObject var model: PlayerModel
    let onOpen: () -> Void

    var body: some View {
        if let track = model.current {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    Button(action: onOpen) {
                        HStack(spacing: 12) {
                            CoverView(data: track.artworkData)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline)
                                    .bold()
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    Button { model.previous() } label: {
                        Image(systemName: "backward.fill")
                    }
                    Button { model.togglePlayPause() } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .frame(width: 32)
                    }
                    Button { model.next() } label: {
                        Image(systemName: "forward.fill")
                    }
                }
                ProgressView(value: model.progress, total: max(model.duration, 1))
                    .tint(.green)
            }
            .buttonStyle(.plain)
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }
}
