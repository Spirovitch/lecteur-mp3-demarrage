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

/// Contenu des fichiers échangés dans le dossier Google Drive (stats-iphone.json, stats-pc.json).
struct SyncFile: Codable {
    var app: String?
    var device: String?
    var updatedAt: String?
    var days: [String: DayStats]
    var info: [String: TrackInfo]
}

// MARK: - Sources et périodes

enum StatsSource: String, CaseIterable, Identifiable {
    case phone = "Téléphone"
    case pc = "PC"
    case total = "Total"

    var id: String { rawValue }
}

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week = "7 jours"
    case month = "30 jours"
    case year = "Par an"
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

struct YearTotal: Identifiable {
    let year: Int
    let seconds: Double
    let plays: Int
    var id: Int { year }
}

private struct DayKey {
    let date: Date
    let key: String
}

private enum StatsCalendar {
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func dayKey(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func recentKeys(_ count: Int) -> [DayKey] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var result: [DayKey] = []
        for offset in stride(from: count - 1, through: 0, by: -1) {
            if let day = calendar.date(byAdding: .day, value: -offset, to: today) {
                result.append(DayKey(date: day, key: dayKey(day)))
            }
        }
        return result
    }
}

/// Lit une date au format utilisé dans les fichiers de synchronisation (avec ou sans fractions de seconde).
func parseSyncDate(_ text: String?) -> Date? {
    guard let text else { return nil }
    if let date = ISO8601DateFormatter().date(from: text) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: text)
}

// MARK: - Calculs sur un jeu de données

extension StatsData {
    /// Texte comparable : sans accents, sans majuscules, espaces normalisés.
    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Clé commune à un même morceau sur plusieurs appareils (artiste + titre).
    static func key(artist: String, title: String) -> String {
        normalize(artist) + "|" + normalize(title)
    }

    /// Fusionne deux jeux de données : un même morceau (artiste + titre) est regroupé.
    func merged(with other: StatsData?) -> StatsData {
        var out = StatsData()
        let sources = [self] + (other.map { [$0] } ?? [])
        for source in sources {
            var keyOf: [String: String] = [:]
            for (id, meta) in source.info {
                let key = Self.key(artist: meta.artist, title: meta.title)
                keyOf[id] = key
                if out.info[key] == nil { out.info[key] = meta }
            }
            for (dayName, day) in source.days {
                var target = out.days[dayName] ?? DayStats()
                for (id, value) in day.seconds { target.seconds[keyOf[id] ?? id, default: 0] += value }
                for (id, value) in day.plays { target.plays[keyOf[id] ?? id, default: 0] += value }
                out.days[dayName] = target
            }
        }
        return out
    }

    func summary(for period: StatsPeriod, year: Int? = nil) -> StatsSummary {
        let relevant: [DayStats]
        switch period {
        case .week:
            relevant = StatsCalendar.recentKeys(7).compactMap { days[$0.key] }
        case .month:
            relevant = StatsCalendar.recentKeys(30).compactMap { days[$0.key] }
        case .year:
            let prefix = String(year ?? Calendar.current.component(.year, from: Date())) + "-"
            relevant = days.filter { $0.key.hasPrefix(prefix) }.map { $0.value }
        case .all:
            relevant = Array(days.values)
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
            let meta = info[id]
            let artist = meta?.artist ?? "Artiste inconnu"
            let album = meta?.album ?? "Album inconnu"
            let seconds = secondsByTrack[id] ?? 0
            let plays = playsByTrack[id] ?? 0

            trackEntries.append(StatEntry(id: id, title: meta?.title ?? id, subtitle: artist, seconds: seconds, plays: plays))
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

    func dailyPoints(count: Int) -> [DayPoint] {
        StatsCalendar.recentKeys(count).map { dayKey in
            let total = days[dayKey.key]?.seconds.values.reduce(0, +) ?? 0
            return DayPoint(date: dayKey.date, seconds: total)
        }
    }

    func monthlyPoints(year: Int) -> [DayPoint] {
        var seconds = [Double](repeating: 0, count: 12)
        let prefix = String(year) + "-"
        for (key, day) in days where key.hasPrefix(prefix) {
            if let month = Int(key.dropFirst(5).prefix(2)), (1...12).contains(month) {
                seconds[month - 1] += day.seconds.values.reduce(0, +)
            }
        }
        let calendar = Calendar.current
        return (1...12).compactMap { month in
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
            return DayPoint(date: date, seconds: seconds[month - 1])
        }
    }

    func yearTotals() -> [YearTotal] {
        var seconds: [Int: Double] = [:]
        var plays: [Int: Int] = [:]
        for (key, day) in days {
            guard let year = Int(key.prefix(4)) else { continue }
            seconds[year, default: 0] += day.seconds.values.reduce(0, +)
            plays[year, default: 0] += day.plays.values.reduce(0, +)
        }
        return seconds.keys.sorted(by: >).map { year in
            YearTotal(year: year, seconds: seconds[year] ?? 0, plays: plays[year] ?? 0)
        }
    }

    func availableYears() -> [Int] {
        var years = Set(yearTotals().map { $0.year })
        years.insert(Calendar.current.component(.year, from: Date()))
        return years.sorted(by: >)
    }
}

// MARK: - Échange de fichiers avec le dossier de synchronisation

struct SyncOutcome: Sendable {
    var wrote = false
    var pcData: Data?
    var folderName: String?
    var refreshedBookmark: Data?
    var error: String?
}

enum SyncIO {
    /// Écrit stats-iphone.json (si `payload` est fourni) et lit stats-pc.json dans le dossier mémorisé.
    static func run(bookmark: Data, payload: Data?) -> SyncOutcome {
        var outcome = SyncOutcome()
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            outcome.error = "Dossier de synchronisation introuvable : choisis-le à nouveau dans les Réglages."
            return outcome
        }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        outcome.folderName = folder.lastPathComponent
        if stale {
            outcome.refreshedBookmark = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }

        if let payload {
            do {
                try coordinatedWrite(payload, to: folder.appendingPathComponent("stats-iphone.json"))
                outcome.wrote = true
            } catch {
                outcome.error = "Écriture impossible dans le dossier : \(error.localizedDescription)"
            }
        }

        do {
            outcome.pcData = try coordinatedRead(folder.appendingPathComponent("stats-pc.json"))
        } catch {
            let code = (error as? CocoaError)?.code
            let missing = code == .fileReadNoSuchFile || code == .fileNoSuchFile
            if !missing && outcome.error == nil {
                outcome.error = "Lecture impossible : \(error.localizedDescription)"
            }
        }
        return outcome
    }

    private static func coordinatedRead(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadNoSuchFile))
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            do {
                try data.write(to: writeURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
    }
}

// MARK: - Stockage et synchronisation

@MainActor
final class StatsStore: ObservableObject {
    @Published private(set) var version = 0
    @Published private(set) var pcStats: StatsData?
    @Published private(set) var pcUpdatedAt: String?
    @Published private(set) var syncFolderName: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var syncError: String?
    @Published private(set) var isSyncing = false

    private var data = StatsData()
    private var dirty = false
    private var syncRevision = 0
    private var syncedRevision = -1
    private var lastSyncAttempt = Date.distantPast

    private static let bookmarkKey = "syncFolderBookmark"
    private static let folderNameKey = "syncFolderName"

    private var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var fileURL: URL { documents.appendingPathComponent("stats.json") }
    private var pcCacheURL: URL { documents.appendingPathComponent("stats-pc-cache.json") }

    init() {
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(StatsData.self, from: raw) {
            data = decoded
        }
        if let raw = try? Data(contentsOf: pcCacheURL),
           let decoded = try? JSONDecoder().decode(SyncFile.self, from: raw) {
            pcStats = StatsData(days: decoded.days, info: decoded.info)
            pcUpdatedAt = decoded.updatedAt
        }
        syncFolderName = UserDefaults.standard.string(forKey: Self.folderNameKey)
    }

    // MARK: Enregistrement

    func addListening(for track: Track, seconds: Double) {
        let key = StatsCalendar.dayKey(Date())
        data.days[key, default: DayStats()].seconds[track.id, default: 0] += seconds
        data.info[track.id] = TrackInfo(title: track.title, artist: track.artist, album: track.album)
        markChanged()
    }

    func addPlay(for track: Track) {
        let key = StatsCalendar.dayKey(Date())
        data.days[key, default: DayStats()].plays[track.id, default: 0] += 1
        data.info[track.id] = TrackInfo(title: track.title, artist: track.artist, album: track.album)
        markChanged()
    }

    private func markChanged() {
        dirty = true
        syncRevision += 1
    }

    func save() {
        if dirty {
            dirty = false
            if let raw = try? JSONEncoder().encode(data) {
                try? raw.write(to: fileURL, options: .atomic)
            }
            version += 1
        }
        maybeSync()
    }

    func reset() {
        data = StatsData()
        dirty = false
        try? FileManager.default.removeItem(at: fileURL)
        syncRevision += 1
        version += 1
        if hasSyncFolder {
            Task { await syncNow() }
        }
    }

    // MARK: Lecture des statistiques

    func dataset(for source: StatsSource) -> StatsData {
        switch source {
        case .phone: return data
        case .pc: return pcStats ?? StatsData()
        case .total: return data.merged(with: pcStats)
        }
    }

    func summary(for period: StatsPeriod, year: Int? = nil, source: StatsSource = .phone) -> StatsSummary {
        dataset(for: source).summary(for: period, year: year)
    }

    func dailyPoints(for period: StatsPeriod, source: StatsSource = .phone) -> [DayPoint] {
        dataset(for: source).dailyPoints(count: period == .week ? 7 : 30)
    }

    func monthlyPoints(year: Int, source: StatsSource = .phone) -> [DayPoint] {
        dataset(for: source).monthlyPoints(year: year)
    }

    func yearTotals(source: StatsSource = .phone) -> [YearTotal] {
        dataset(for: source).yearTotals()
    }

    func availableYears(source: StatsSource = .phone) -> [Int] {
        dataset(for: source).availableYears()
    }

    // MARK: Synchronisation

    var hasSyncFolder: Bool {
        UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil
    }

    /// Mémorise le dossier choisi (dans Google Drive, par exemple) et lance une première synchronisation.
    func setSyncFolder(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            UserDefaults.standard.set(url.lastPathComponent, forKey: Self.folderNameKey)
            syncFolderName = url.lastPathComponent
            syncedRevision = -1
            syncError = nil
            Task { await syncNow() }
        } catch {
            syncError = "Impossible de mémoriser ce dossier : \(error.localizedDescription)"
        }
    }

    func stopSync() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.folderNameKey)
        syncFolderName = nil
        lastSync = nil
        syncError = nil
        version += 1
    }

    private func maybeSync() {
        guard hasSyncFolder, !isSyncing, syncRevision != syncedRevision,
              Date().timeIntervalSince(lastSyncAttempt) > 60 else { return }
        Task { await syncNow() }
    }

    /// Contenu du fichier stats-iphone.json.
    private func makePayload() -> Data? {
        let file = SyncFile(
            app: "Musique",
            device: "iphone",
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            days: data.days,
            info: data.info
        )
        return try? JSONEncoder().encode(file)
    }

    func syncNow() async {
        guard !isSyncing, let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        isSyncing = true
        lastSyncAttempt = Date()
        let revision = syncRevision

        let payload: Data? = (revision != syncedRevision) ? makePayload() : nil

        let outcome = await Task.detached(priority: .utility) {
            SyncIO.run(bookmark: bookmark, payload: payload)
        }.value

        isSyncing = false
        if let fresh = outcome.refreshedBookmark {
            UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
        }
        if let name = outcome.folderName {
            syncFolderName = name
            UserDefaults.standard.set(name, forKey: Self.folderNameKey)
        }
        if outcome.wrote { syncedRevision = revision }
        if let raw = outcome.pcData,
           let decoded = try? JSONDecoder().decode(SyncFile.self, from: raw) {
            pcStats = StatsData(days: decoded.days, info: decoded.info)
            pcUpdatedAt = decoded.updatedAt
            try? raw.write(to: pcCacheURL, options: .atomic)
        }
        if outcome.error == nil { lastSync = Date() }
        syncError = outcome.error
        version += 1
    }
}
