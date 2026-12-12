import Foundation
import AVFoundation
import MediaPlayer
import UIKit

struct Track: Identifiable {
    let id: String          // nom du fichier
    let url: URL
    var title: String
    var artist: String
    var artworkData: Data?
}

@MainActor
final class PlayerModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var tracks: [Track] = []
    @Published var current: Track?
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?

    override init() {
        super.init()
        configureAudioSession()
        setupRemoteCommands()
    }

    // MARK: - Bibliothèque

    private var musicFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("Music", isDirectory: true)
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
        let artwork = await firstData(
            [.commonIdentifierArtwork, .id3MetadataAttachedPicture, .iTunesMetadataCoverArt],
            in: items
        )
        return Track(id: url.lastPathComponent, url: url, title: title, artist: artist, artworkData: artwork)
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

    // MARK: - Lecture

    func play(_ track: Track) {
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
              let i = tracks.firstIndex(where: { $0.id == cur.id }),
              i + 1 < tracks.count else { return }
        play(tracks[i + 1])
    }

    func previous() {
        guard let cur = current,
              let i = tracks.firstIndex(where: { $0.id == cur.id }) else { return }
        if (player?.currentTime ?? 0) > 3 || i == 0 {
            seek(to: 0)
        } else {
            play(tracks[i - 1])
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
              let i = tracks.firstIndex(where: { $0.id == cur.id }),
              i + 1 < tracks.count else {
            isPlaying = false
            progress = 0
            timer?.invalidate()
            updateNowPlaying()
            return
        }
        play(tracks[i + 1])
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
