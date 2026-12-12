import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit

struct Track: Identifiable {
    let id: String          // nom du fichier
    let url: URL
    var title: String
    var artist: String
    var album: String
    var trackNumber: Int?
    var artworkData: Data?
}

struct Playlist: Identifiable, Codable {
    var id = UUID()
    var name: String
    var trackIDs: [String] = []
}

@MainActor
final class PlayerModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var tracks: [Track] = []
    @Published var playlists: [Playlist] = []
    @Published var current: Track?
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var queue: [Track] = []

    override init() {
        super.init()
        configureAudioSession()
        setupRemoteCommands()
        loadPlaylists()
    }

    // MARK: - Bibliothèque

    private var documentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var musicFolder: URL {
        let folder = documentsFolder.appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func loadLibrary() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: musicFolder, includingPropertiesForKeys: nil)) ?? []
        let supported = ["mp3", "m4a", "aac", "wav", "flac"]
        var loaded: [Track] = []
        for file in files where supported.contains(file.pathExtension.lowercased()) {
            loaded.append(await Self.readTrack(at: file))
        }
        tracks = sorted(loaded)
    }

    func importFiles(_ urls: [URL]) async {
        for url in urls {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

            let destination = musicFolder.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) { continue }
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                print("Import impossible : \(error)")
                continue
            }
            let track = await Self.readTrack(at: destination)
            tracks.append(track)
        }
        tracks = sorted(tracks)
    }

    private func sorted(_ list: [Track]) -> [Track] {
        list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    nonisolated static func readTrack(at url: URL) async -> Track {
        let asset = AVURLAsset(url: url)
        let common = (try? await asset.load(.commonMetadata)) ?? []
        let all = (try? await asset.load(.metadata)) ?? []
        let items = common + all

        let fileName = url.deletingPathExtension().lastPathComponent
        let title = await firstString(
            [.commonIdentifierTitle, .id3MetadataTitleDescription, .iTunesMetadataSongName],
            in: items
        ) ?? fileName
        let artist = await firstString(
            [.commonIdentifierArtist, .id3MetadataLeadPerformer, .id3MetadataBand, .iTunesMetadataArtist],
            in: items
        ) ?? "Artiste inconnu"
        let album = await firstString(
            [.commonIdentifierAlbumName, .id3MetadataAlbumTitle, .iTunesMetadataAlbum],
            in: items
        ) ?? "Album inconnu"
        var trackNumber: Int?
        if let text = await firstString([.id3MetadataTrackNumber], in: items),
           let first = text.split(separator: "/").first {
            trackNumber = Int(first.trimmingCharacters(in: .whitespaces))
        }
        let artwork = await firstData(
            [.commonIdentifierArtwork, .id3MetadataAttachedPicture, .iTunesMetadataCoverArt],
            in: items
        )
        return Track(
            id: url.lastPathComponent,
            url: url,
            title: title,
            artist: artist,
            album: album,
            trackNumber: trackNumber,
            artworkData: artwork
        )
    }

    nonisolated private static func firstString(_ identifiers: [AVMetadataIdentifier], in items: [AVMetadataItem]) async -> String? {
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let value = try? await item.load(.stringValue), !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    nonisolated private static func firstData(_ identifiers: [AVMetadataIdentifier], in items: [AVMetadataItem]) async -> Data? {
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let value = try? await item.load(.dataValue) {
                    return value
                }
            }
        }
        return nil
    }

    // MARK: - Playlists

    private var playlistsFile: URL {
        documentsFolder.appendingPathComponent("playlists.json")
    }

    private func loadPlaylists() {
        guard let data = try? Data(contentsOf: playlistsFile),
              let decoded = try? JSONDecoder().decode([Playlist].self, from: data) else { return }
        playlists = decoded
    }

    private func savePlaylists() {
        if let data = try? JSONEncoder().encode(playlists) {
            try? data.write(to: playlistsFile, options: .atomic)
        }
    }

    /// Morceaux d'une playlist, dans l'ordre (les fichiers supprimés sont ignorés).
    func playlistTracks(_ playlist: Playlist) -> [Track] {
        playlist.trackIDs.compactMap { id in tracks.first { $0.id == id } }
    }

    func createPlaylist(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Ma playlist" : trimmed
        playlists.append(Playlist(name: finalName))
        savePlaylists()
    }

    func deletePlaylists(at offsets: IndexSet) {
        playlists.remove(atOffsets: offsets)
        savePlaylists()
    }

    func addTracks(_ ids: [String], to playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        for id in ids where !playlists[i].trackIDs.contains(id) {
            playlists[i].trackIDs.append(id)
        }
        savePlaylists()
    }

    func removeTracks(at offsets: IndexSet, from playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let shown = playlistTracks(playlists[i])
        let idsToRemove = offsets.map { shown[$0].id }
        playlists[i].trackIDs.removeAll { idsToRemove.contains($0) }
        savePlaylists()
    }

    func moveTracks(from source: IndexSet, to destination: Int, in playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var ids = playlistTracks(playlists[i]).map { $0.id }
        ids.move(fromOffsets: source, toOffset: destination)
        playlists[i].trackIDs = ids
        savePlaylists()
    }

    // MARK: - Lecture

    /// Joue un morceau. `list` est la liste dans laquelle on enchaîne (bibliothèque par défaut).
    func play(_ track: Track, in list: [Track]? = nil) {
        queue = list ?? tracks
        try? AVAudioSession.sharedInstance().setActive(true)
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: track.url)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            newPlayer.play()
            player = newPlayer
            current = track
            duration = newPlayer.duration
            progress = 0
            isPlaying = true
            startTimer()
            updateNowPlaying()
        } catch {
            print("Impossible de lire \(track.title) : \(error)")
        }
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard let p = player else {
            if let first = tracks.first { play(first) }
            return
        }
        p.play()
        isPlaying = true
        startTimer()
        updateNowPlaying()
    }

    func next() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }),
              i + 1 < queue.count else { return }
        play(queue[i + 1], in: queue)
    }

    func previous() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else { return }
        if (player?.currentTime ?? 0) > 3 || i == 0 {
            seek(to: 0)
        } else {
            play(queue[i - 1], in: queue)
        }
    }

    func seek(to time: Double) {
        guard let p = player else { return }
        p.currentTime = min(max(time, 0), p.duration)
        progress = p.currentTime
        updateNowPlaying()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.trackDidFinish() }
    }

    private func trackDidFinish() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }),
              i + 1 < queue.count else {
            isPlaying = false
            progress = 0
            timer?.invalidate()
            updateNowPlaying()
            return
        }
        play(queue[i + 1], in: queue)
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        if let p = player { progress = p.currentTime }
    }

    // MARK: - Audio en arrière-plan et écran verrouillé

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Session audio : \(error)")
        }
    }

    private func updateNowPlaying() {
        guard let track = current, let p = player else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: p.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: p.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: p.isPlaying ? 1.0 : 0.0
        ]
        if let data = track.artworkData, let image = UIImage(data: data) {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(image)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    nonisolated private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}
