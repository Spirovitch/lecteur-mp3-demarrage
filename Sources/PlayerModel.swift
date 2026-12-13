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

enum RepeatMode: String, Codable {
    case off, all, one
}

/// État de lecture sauvegardé pour reprendre là où on s'était arrêté.
struct PlaybackState: Codable {
    var currentID: String
    var position: Double
    var queueIDs: [String]
    var originalQueueIDs: [String]
    var isShuffled: Bool
    var repeatMode: RepeatMode
}

@MainActor
final class PlayerModel: NSObject, ObservableObject {
    @Published var tracks: [Track] = []
    @Published var playlists: [Playlist] = []
    @Published var current: Track?
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var isShuffled = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var upNext: [Track] = []
    @Published private(set) var recentIDs: [String] = []
    /// Durée du fondu enchaîné en secondes (0 = désactivé).
    @Published var crossfadeSeconds: Int = 0 {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: Self.crossfadeKey) }
    }
    /// Égaliseur : 10 bandes (32 Hz à 16 kHz), de -12 à +12 dB.
    @Published var eqEnabled = false {
        didSet {
            UserDefaults.standard.set(eqEnabled, forKey: Self.eqEnabledKey)
            applyEQ()
        }
    }
    @Published var eqGains: [Float] = Array(repeating: 0, count: 10) {
        didSet {
            UserDefaults.standard.set(eqGains.map { Double($0) }, forKey: Self.eqGainsKey)
            applyEQ()
        }
    }

    private var player: EnginePlayer?
    private var timer: Timer?
    private var queue: [Track] = []           // ordre de lecture réel
    private var originalQueue: [Track] = []   // ordre d'origine (sans aléatoire)
    private var tickCount = 0
    private var lastTickPosition: Double?
    private var playedSeconds: Double = 0
    private var playCounted = false
    private var outgoingPlayer: EnginePlayer?   // morceau qui s'éteint pendant un fondu
    private var resumeAfterInterruption = false
    let stats = StatsStore()
    private static let stateKey = "playbackState"
    private static let recentKey = "recentTrackIDs"
    private static let crossfadeKey = "crossfadeSeconds"
    private static let eqEnabledKey = "eqEnabled"
    private static let eqGainsKey = "eqGains"

    override init() {
        super.init()
        configureAudioSession()
        setupRemoteCommands()
        loadPlaylists()
        recentIDs = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        crossfadeSeconds = UserDefaults.standard.integer(forKey: Self.crossfadeKey)
        eqEnabled = UserDefaults.standard.bool(forKey: Self.eqEnabledKey)
        if let saved = UserDefaults.standard.array(forKey: Self.eqGainsKey) as? [Double], saved.count == 10 {
            eqGains = saved.map { Float($0) }
        }
        applyEQ()
        observeAudioEvents()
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

    /// Supprime un morceau de l'app (le fichier importé est effacé, l'original dans Fichiers n'est pas touché).
    func deleteTrack(_ track: Track) {
        if current?.id == track.id {
            player?.stop()
            cancelOutgoing()
            player = nil
            timer?.invalidate()
            current = nil
            isPlaying = false
            progress = 0
            duration = 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        removeFromQueues(track.id)
        try? FileManager.default.removeItem(at: track.url)
        tracks.removeAll { $0.id == track.id }
        recentIDs.removeAll { $0 == track.id }
        UserDefaults.standard.set(recentIDs, forKey: Self.recentKey)
        for i in playlists.indices {
            playlists[i].trackIDs.removeAll { $0 == track.id }
        }
        savePlaylists()
        refreshUpNext()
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

    func renamePlaylist(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = trimmed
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
        let source = list ?? tracks
        originalQueue = source
        if isShuffled {
            queue = [track] + source.filter { $0.id != track.id }.shuffled()
        } else {
            queue = source
        }
        startPlayback(of: track)
    }

    private func startPlayback(of track: Track, crossfade fade: Double = 0) {
        try? AVAudioSession.sharedInstance().setActive(true)
        do {
            let newPlayer = try EnginePlayer(url: track.url)
            try newPlayer.prepareToPlay()
            newPlayer.onFinished = { [weak self, weak newPlayer] in
                guard let self, let finished = newPlayer, self.player === finished else { return }
                self.trackDidFinish()
            }

            if fade > 0, let old = player {
                // Fondu enchaîné : l'ancien morceau s'éteint pendant que le nouveau monte
                cancelOutgoing()
                old.onFinished = nil
                outgoingPlayer = old
                old.setVolume(0, fadeDuration: fade)
                newPlayer.volume = 0
                newPlayer.play()
                newPlayer.setVolume(1, fadeDuration: fade)
                scheduleOutgoingStop(after: fade + 0.3)
            } else {
                cancelOutgoing()
                player?.stop()
                newPlayer.play()
            }
            player = newPlayer
            current = track
            duration = newPlayer.duration
            progress = 0
            lastTickPosition = nil
            playedSeconds = 0
            playCounted = false
            isPlaying = true
            startTimer()
            updateNowPlaying()
            refreshUpNext()
            markRecent(track)
        } catch {
            print("Impossible de lire \(track.title) : \(error)")
        }
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player?.pause()
        cancelOutgoing()
        isPlaying = false
        updateNowPlaying()
        saveState()
    }

    func resume() {
        guard let p = player else {
            if let first = tracks.first { play(first) }
            return
        }
        p.volume = 1
        p.play()
        isPlaying = true
        startTimer()
        updateNowPlaying()
    }

    func next() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else { return }
        if i + 1 < queue.count {
            startPlayback(of: queue[i + 1])
        } else if repeatMode == .all, let first = queue.first {
            startPlayback(of: first)
        }
    }

    func previous() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else { return }
        if (player?.currentTime ?? 0) > 3 || i == 0 {
            seek(to: 0)
        } else {
            startPlayback(of: queue[i - 1])
        }
    }

    func seek(to time: Double) {
        guard let p = player else { return }
        p.currentTime = min(max(time, 0), p.duration)
        progress = p.currentTime
        lastTickPosition = p.currentTime
        updateNowPlaying()
        saveState()
    }

    private func trackDidFinish() {
        if repeatMode == .one, let cur = current {
            startPlayback(of: cur)
            return
        }
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else {
            stopPlayback()
            return
        }
        if i + 1 < queue.count {
            startPlayback(of: queue[i + 1])
        } else if repeatMode == .all, let first = queue.first {
            startPlayback(of: first)
        } else {
            stopPlayback()
        }
    }

    // MARK: - Égaliseur

    private func applyEQ() {
        AudioEngineHost.shared.applyEQ(enabled: eqEnabled, gains: eqGains)
    }

    func setEQGain(_ index: Int, _ value: Float) {
        guard eqGains.indices.contains(index) else { return }
        eqGains[index] = value
    }

    func applyEQPreset(_ preset: EQPreset) {
        eqGains = preset.gains
        if !eqEnabled { eqEnabled = true }
    }

    func resetEQ() {
        eqGains = Array(repeating: 0, count: 10)
    }

    var eqPresetName: String {
        EQPreset.all.first { $0.gains == eqGains }?.name ?? "Personnalisé"
    }

    // MARK: - Interruptions et changements de sortie audio

    private func observeAudioEvents() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.handleInterruption(rawType: rawType, rawOptions: rawOptions) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in self?.handleRouteChange(rawReason: rawReason) }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleEngineConfigurationChange() }
        }
    }

    private func handleInterruption(rawType: UInt?, rawOptions: UInt?) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = isPlaying
            if isPlaying { pause() }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions ?? 0)
            if resumeAfterInterruption && options.contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                resume()
            }
            resumeAfterInterruption = false
        @unknown default:
            break
        }
    }

    private func handleRouteChange(rawReason: UInt?) {
        guard let rawReason, let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        // Casque débranché : on met en pause
        if reason == .oldDeviceUnavailable && isPlaying {
            pause()
        }
    }

    private func handleEngineConfigurationChange() {
        guard let p = player else { return }
        cancelOutgoing()
        p.restart(at: progress, play: isPlaying)
    }

    // MARK: - Fondu enchaîné

    /// Lance le fondu quand il reste moins de `crossfadeSeconds` secondes au morceau en cours.
    private func checkCrossfade(_ p: EnginePlayer) {
        let fade = Double(crossfadeSeconds)
        guard fade > 0, isPlaying, outgoingPlayer == nil, repeatMode != .one,
              let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else { return }

        let remaining = p.duration - p.currentTime
        guard p.duration > fade * 2, remaining <= fade + 0.1, remaining > 0.3 else { return }

        let target: Track?
        if i + 1 < queue.count {
            target = queue[i + 1]
        } else if repeatMode == .all {
            target = queue.first
        } else {
            target = nil
        }
        guard let nextTrack = target, nextTrack.id != cur.id else { return }

        startPlayback(of: nextTrack, crossfade: max(remaining, 0.5))
    }

    private func cancelOutgoing() {
        outgoingPlayer?.stop()
        outgoingPlayer = nil
    }

    private func scheduleOutgoingStop(after delay: Double) {
        guard let old = outgoingPlayer else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if let self, self.outgoingPlayer === old {
                old.stop()
                self.outgoingPlayer = nil
            }
        }
    }

    private func stopPlayback() {
        player?.currentTime = 0
        isPlaying = false
        progress = 0
        timer?.invalidate()
        updateNowPlaying()
        saveState()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        if let p = player {
            progress = p.currentTime
            if isPlaying, let cur = current {
                if let last = lastTickPosition {
                    let delta = p.currentTime - last
                    if delta > 0 && delta < 5 {
                        stats.addListening(for: cur, seconds: delta)
                        playedSeconds += delta
                        // Une lecture compte après 30 s d'écoute (ou la moitié d'un morceau court)
                        if !playCounted && playedSeconds >= min(30, p.duration / 2) {
                            playCounted = true
                            stats.addPlay(for: cur)
                        }
                    }
                }
                lastTickPosition = p.currentTime
            }
        }
        if let p = player { checkCrossfade(p) }
        tickCount += 1
        if tickCount % 20 == 0 { saveState() }   // toutes les 10 secondes
    }

    // MARK: - Aléatoire, répétition, file d'attente

    func toggleShuffle() {
        isShuffled.toggle()
        guard let cur = current else { return }
        if isShuffled {
            queue = [cur] + originalQueue.filter { $0.id != cur.id }.shuffled()
        } else {
            queue = originalQueue
        }
        refreshUpNext()
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        saveState()
    }

    /// Joue directement un morceau de la file d'attente.
    func jump(to track: Track) {
        startPlayback(of: track)
    }

    func playNext(_ track: Track) {
        guard let cur = current else {
            play(track)
            return
        }
        if track.id == cur.id { return }
        removeFromQueues(track.id)
        Self.insert(track, after: cur.id, in: &queue)
        Self.insert(track, after: cur.id, in: &originalQueue)
        refreshUpNext()
    }

    func addToQueue(_ track: Track) {
        guard let cur = current else {
            play(track)
            return
        }
        if track.id == cur.id { return }
        removeFromQueues(track.id)
        queue.append(track)
        originalQueue.append(track)
        refreshUpNext()
    }

    func removeUpNext(at offsets: IndexSet) {
        let ids = offsets.map { upNext[$0].id }
        for id in ids { removeFromQueues(id) }
        refreshUpNext()
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else { return }
        var upcoming = Array(queue[(i + 1)...])
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...i]) + upcoming
        if !isShuffled { originalQueue = queue }
        refreshUpNext()
    }

    private func removeFromQueues(_ id: String) {
        queue.removeAll { $0.id == id }
        originalQueue.removeAll { $0.id == id }
    }

    private static func insert(_ track: Track, after id: String, in list: inout [Track]) {
        if let i = list.firstIndex(where: { $0.id == id }) {
            list.insert(track, at: i + 1)
        } else {
            list.append(track)
        }
    }

    private func refreshUpNext() {
        guard let cur = current,
              let i = queue.firstIndex(where: { $0.id == cur.id }) else {
            upNext = []
            return
        }
        upNext = Array(queue[(i + 1)...])
        saveState()
    }

    // MARK: - Écoutés récemment

    var recentTracks: [Track] {
        recentIDs.compactMap { id in tracks.first { $0.id == id } }
    }

    private func markRecent(_ track: Track) {
        recentIDs.removeAll { $0 == track.id }
        recentIDs.insert(track.id, at: 0)
        if recentIDs.count > 30 {
            recentIDs.removeLast(recentIDs.count - 30)
        }
        UserDefaults.standard.set(recentIDs, forKey: Self.recentKey)
    }

    // MARK: - Reprise de la lecture

    func saveState() {
        stats.save()
        guard let cur = current else { return }
        let state = PlaybackState(
            currentID: cur.id,
            position: player?.currentTime ?? progress,
            queueIDs: queue.map { $0.id },
            originalQueueIDs: originalQueue.map { $0.id },
            isShuffled: isShuffled,
            repeatMode: repeatMode
        )
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    /// Recharge le dernier morceau (en pause) à la position où on l'avait laissé.
    func restoreState() {
        guard current == nil,
              let data = UserDefaults.standard.data(forKey: Self.stateKey),
              let state = try? JSONDecoder().decode(PlaybackState.self, from: data),
              let track = tracks.first(where: { $0.id == state.currentID }) else { return }

        let byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        queue = state.queueIDs.compactMap { byID[$0] }
        originalQueue = state.originalQueueIDs.compactMap { byID[$0] }
        if !queue.contains(where: { $0.id == track.id }) { queue = [track] }
        if originalQueue.isEmpty { originalQueue = queue }
        isShuffled = state.isShuffled
        repeatMode = state.repeatMode

        do {
            let restored = try EnginePlayer(url: track.url)
            restored.onFinished = { [weak self, weak restored] in
                guard let self, let finished = restored, self.player === finished else { return }
                self.trackDidFinish()
            }
            restored.currentTime = min(state.position, max(restored.duration - 1, 0))
            player = restored
            current = track
            duration = restored.duration
            progress = restored.currentTime
            isPlaying = false
            updateNowPlaying()
            refreshUpNext()
        } catch {
            print("Reprise impossible : \(error)")
        }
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
