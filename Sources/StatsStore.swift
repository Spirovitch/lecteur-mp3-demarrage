import Foundation

// MARK: - Données enregistrées

struct TrackInfo: Codable {
    var title: String
    var artist: String
    var album: String
}

/// Écoute d'une journée : secondes écoutées et nombre de lectures, par morceau.
struct DayStats: Codable {
    var seconds: [String: Double] = [:]
    var plays: [String: Int] = [:]
}

struct StatsData: Codable {
    var days: [String: DayStats] = [:]       // clé : "2026-12-12"
    var info: [String: TrackInfo] = [:]      // titre, artiste, album de chaque morceau
}

// MARK: - Résultats calculés

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week = "7 jours"
    case month = "30 jours"
    case all = "Tout"

    var id: String { rawValue }
}

struct StatEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let seconds: Double
    let plays: Int
}

struct StatsSummary {
    var totalSeconds: Double = 0
    var totalPlays: Int = 0
    var distinctTracks: Int = 0
    var tracks: [StatEntry] = []
    var artists: [StatEntry] = []
    var albums: [StatEntry] = []
}

struct DayPoint: Identifiable {
    let date: Date
    let seconds: Double
    var id: Date { date }
}

private struct DayKey {
    let date: Date
    let key: String
}

// MARK: - Stockage

@MainActor
final class StatsStore: ObservableObject {
    @Published private(set) var version = 0

    private var data = StatsData()
    private var dirty = false

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("stats.json")
    }

    init() {
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(StatsData.self, from: raw) {
            data = decoded
        }
    }

    // MARK: Enregistrement

    func addListening(for track: Track, seconds: Double) {
        let key = Self.dayFormatter.string(from: Date())
        data.days[key, default: DayStats()].seconds[track.id, default: 0] += seconds
        data.info[track.id] = TrackInfo(title: track.title, artist: track.artist, album: track.album)
        dirty = true
    }

    func addPlay(for track: Track) {
        let key = Self.dayFormatter.string(from: Date())
        data.days[key, default: DayStats()].plays[track.id, default: 0] += 1
        data.info[track.id] = TrackInfo(title: track.title, artist: track.artist, album: track.album)
        dirty = true
    }

    func save() {
        guard dirty else { return }
        dirty = false
        if let raw = try? JSONEncoder().encode(data) {
            try? raw.write(to: fileURL, options: .atomic)
        }
        version += 1
    }

    func reset() {
        data = StatsData()
        dirty = false
        try? FileManager.default.removeItem(at: fileURL)
        version += 1
    }

    // MARK: Calculs

    private func recentKeys(_ count: Int) -> [DayKey] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var result: [DayKey] = []
        for offset in stride(from: count - 1, through: 0, by: -1) {
            if let day = calendar.date(byAdding: .day, value: -offset, to: today) {
                result.append(DayKey(date: day, key: Self.dayFormatter.string(from: day)))
            }
        }
        return result
    }

    func summary(for period: StatsPeriod) -> StatsSummary {
        let relevant: [DayStats]
        switch period {
        case .week:
            relevant = recentKeys(7).compactMap { data.days[$0.key] }
        case .month:
            relevant = recentKeys(30).compactMap { data.days[$0.key] }
        case .all:
            relevant = Array(data.days.values)
        }

        var secondsByTrack: [String: Double] = [:]
        var playsByTrack: [String: Int] = [:]
        for day in relevant {
            for (id, value) in day.seconds { secondsByTrack[id, default: 0] += value }
            for (id, value) in day.plays { playsByTrack[id, default: 0] += value }
        }
        let ids = Set(secondsByTrack.keys).union(playsByTrack.keys)

        var secondsByArtist: [String: Double] = [:]
        var playsByArtist: [String: Int] = [:]
        var secondsByAlbum: [String: Double] = [:]
        var playsByAlbum: [String: Int] = [:]
        var trackEntries: [StatEntry] = []

        for id in ids {
            let info = data.info[id]
            let artist = info?.artist ?? "Artiste inconnu"
            let album = info?.album ?? "Album inconnu"
            let seconds = secondsByTrack[id] ?? 0
            let plays = playsByTrack[id] ?? 0

            trackEntries.append(StatEntry(id: id, title: info?.title ?? id, subtitle: artist, seconds: seconds, plays: plays))
            secondsByArtist[artist, default: 0] += seconds
            playsByArtist[artist, default: 0] += plays
            secondsByAlbum[album, default: 0] += seconds
            playsByAlbum[album, default: 0] += plays
        }

        let artistEntries = secondsByArtist.map { entry in
            StatEntry(id: entry.key, title: entry.key, subtitle: "", seconds: entry.value, plays: playsByArtist[entry.key] ?? 0)
        }
        let albumEntries = secondsByAlbum.map { entry in
            StatEntry(id: entry.key, title: entry.key, subtitle: "", seconds: entry.value, plays: playsByAlbum[entry.key] ?? 0)
        }

        func ranked(_ list: [StatEntry]) -> [StatEntry] {
            list.sorted { $0.seconds > $1.seconds }
        }

        return StatsSummary(
            totalSeconds: secondsByTrack.values.reduce(0, +),
            totalPlays: playsByTrack.values.reduce(0, +),
            distinctTracks: ids.count,
            tracks: ranked(trackEntries),
            artists: ranked(artistEntries),
            albums: ranked(albumEntries)
        )
    }

    /// Temps d'écoute par jour, pour le graphique (7 ou 30 derniers jours).
    func dailyPoints(for period: StatsPeriod) -> [DayPoint] {
        let count = period == .week ? 7 : 30
        return recentKeys(count).map { dayKey in
            let total = data.days[dayKey.key]?.seconds.values.reduce(0, +) ?? 0
            return DayPoint(date: dayKey.date, seconds: total)
        }
    }
}
