import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = PlayerModel()
    @State private var showImporter = false
    @State private var showNowPlaying = false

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
            .safeAreaInset(edge: .bottom) {
                if model.current != nil {
                    MiniPlayer(model: model) { showNowPlaying = true }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView(model: model)
                .presentationDragIndicator(.visible)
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
        .task { await model.loadLibrary() }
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
