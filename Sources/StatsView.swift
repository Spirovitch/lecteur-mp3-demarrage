import SwiftUI
import Charts

struct StatsView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var stats: StatsStore
    let onOpenPlayer: () -> Void

    @State private var source: StatsSource = .phone
    @State private var period: StatsPeriod = .week
    @State private var selectedYear = Calendar.current.component(.year, from: Date())
    @State private var showResetConfirmation = false

    var body: some View {
        NavigationStack {
            content
                .appBackground()
                .navigationTitle("Statistiques")
                .confirmationDialog(
                    "Effacer toutes les statistiques ?",
                    isPresented: $showResetConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Effacer", role: .destructive) { stats.reset() }
                    Button("Annuler", role: .cancel) { }
                }
                .onAppear {
                    stats.save()
                    Task { await stats.syncNow() }
                }
                .miniPlayerInset(model: model, onOpen: onOpenPlayer)
        }
    }

    private var content: some View {
        let summary = stats.summary(for: period, year: selectedYear, source: source)
        let points = period == .year
            ? stats.monthlyPoints(year: selectedYear, source: source)
            : stats.dailyPoints(for: period, source: source)
        let years = stats.availableYears(source: source)
        let isEmpty = summary.totalSeconds < 1 && summary.totalPlays == 0
        let pcMissing = source == .pc && stats.pcStats == nil

        return List {
            Section {
                Picker("Source", selection: $source) {
                    ForEach(StatsSource.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)

            Section {
                Picker("Période", selection: $period) {
                    ForEach(StatsPeriod.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)

            if period == .year {
                Section {
                    Picker("Année", selection: $selectedYear) {
                        ForEach(years, id: \.self) { year in
                            Text(String(year)).tag(year)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }

            if pcMissing {
                Section {
                    ContentUnavailableView(
                        "Statistiques du PC non reçues",
                        systemImage: "desktopcomputer",
                        description: Text("Choisis le même dossier Google Drive que sur ton PC dans Réglages (roue dentée de l'accueil), puis ouvre l'app sur le PC.")
                    )
                }
            } else if isEmpty {
                Section {
                    ContentUnavailableView(
                        "Pas encore de statistiques",
                        systemImage: "chart.bar",
                        description: Text("Écoute de la musique : ton temps d'écoute apparaîtra ici.")
                    )
                }
            } else {
                Section {
                    overview(summary)
                }

                if period != .all {
                    Section(period == .year ? "Minutes par mois" : "Minutes par jour") {
                        Chart(points) { point in
                            BarMark(
                                x: .value("Date", point.date, unit: period == .year ? .month : .day),
                                y: .value("Minutes", point.seconds / 60)
                            )
                            .foregroundStyle(Color.green)
                        }
                        .frame(height: 160)
                        .padding(.vertical, 8)
                    }
                }

                if period == .year {
                    Section("Toutes les années") {
                        ForEach(stats.yearTotals(source: source)) { total in
                            Button {
                                selectedYear = total.year
                            } label: {
                                HStack {
                                    Text(String(total.year))
                                        .bold()
                                    if total.year == selectedYear {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.green)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(formatDuration(total.seconds))
                                            .font(.subheadline)
                                            .bold()
                                        Text(playsText(total.plays))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                topSection("Titres les plus écoutés", entries: summary.tracks, artwork: trackArtwork)
                topSection("Artistes les plus écoutés", entries: summary.artists, artwork: artistArtwork, circular: true)
                topSection("Albums les plus écoutés", entries: summary.albums, artwork: albumArtwork)
            }

            if source == .phone {
                Section {
                    Button(role: .destructive) {
                        showResetConfirmation = true
                    } label: {
                        Text("Réinitialiser les statistiques du téléphone")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// Nombre de mois écoulés dans l'année choisie (12 pour une année terminée).
    private var monthsElapsed: Int {
        let now = Date()
        let currentYear = Calendar.current.component(.year, from: now)
        return selectedYear == currentYear ? Calendar.current.component(.month, from: now) : 12
    }

    private func overview(_ summary: StatsSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Temps d'écoute")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(formatDuration(summary.totalSeconds))
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(Color.green)
            HStack(spacing: 16) {
                Label(playsText(summary.totalPlays), systemImage: "play.fill")
                Label(trackCountText(summary.distinctTracks), systemImage: "music.note")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if period == .year {
                Text("Moyenne : \(formatDuration(summary.totalSeconds / Double(max(monthsElapsed, 1)))) par mois")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if period != .all {
                let days = period == .week ? 7.0 : 30.0
                Text("Moyenne : \(formatDuration(summary.totalSeconds / days)) par jour")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func topSection(
        _ title: String,
        entries: [StatEntry],
        artwork: @escaping (String) -> Data?,
        circular: Bool = false
    ) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(Array(entries.prefix(10).enumerated()), id: \.element.id) { index, entry in
                    StatRow(rank: index + 1, entry: entry, artworkData: artwork(entry.id), circular: circular)
                }
            }
        }
    }

    private func trackArtwork(_ id: String) -> Data? {
        model.tracks.first {
            $0.id == id || StatsData.key(artist: $0.artist, title: $0.title) == id
        }?.artworkData
    }

    private func artistArtwork(_ name: String) -> Data? {
        let wanted = StatsData.normalize(name)
        return model.tracks.first {
            $0.artworkData != nil && StatsData.normalize($0.artist) == wanted
        }?.artworkData
    }

    private func albumArtwork(_ title: String) -> Data? {
        let wanted = StatsData.normalize(title)
        return model.tracks.first {
            $0.artworkData != nil && StatsData.normalize($0.album) == wanted
        }?.artworkData
    }
}

struct StatRow: View {
    let rank: Int
    let entry: StatEntry
    let artworkData: Data?
    var circular = false

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.headline)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            cover
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .lineLimit(1)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(formatDuration(entry.seconds))
                    .font(.subheadline)
                    .bold()
                Text(playsText(entry.plays))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var cover: some View {
        if circular {
            CoverView(data: artworkData)
                .frame(width: 44, height: 44)
                .clipShape(Circle())
        } else {
            CoverView(data: artworkData)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return "\(hours) h \(String(format: "%02d", minutes)) min"
    }
    if minutes > 0 {
        return "\(minutes) min \(String(format: "%02d", secs)) s"
    }
    return "\(secs) s"
}

func playsText(_ count: Int) -> String {
    count > 1 ? "\(count) lectures" : "\(count) lecture"
}
