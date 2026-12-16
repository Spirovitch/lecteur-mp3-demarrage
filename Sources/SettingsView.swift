import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject private var stats: StatsStore
    @Environment(\.dismiss) private var dismiss
    @State private var showFolderPicker = false
    @State private var confirmStopSync = false

    init(model: PlayerModel) {
        self.model = model
        _stats = ObservedObject(wrappedValue: model.stats)
    }

    private var lastSyncText: String {
        guard let date = stats.lastSync else { return "Pas encore" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private var pcText: String {
        guard stats.pcStats != nil else { return "Pas encore reçues" }
        if let date = parseSyncDate(stats.pcUpdatedAt) {
            return date.formatted(date: .abbreviated, time: .shortened)
        }
        return "Reçues"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        EqualizerContent(model: model)
                            .appBackground()
                            .navigationTitle("Égaliseur")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        HStack {
                            Text("Égaliseur")
                            Spacer()
                            Text(model.eqEnabled ? model.eqPresetName : "Désactivé")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("Fondu enchaîné", selection: $model.crossfadeSeconds) {
                        Text("Désactivé").tag(0)
                        ForEach([2, 4, 6, 8, 10, 12], id: \.self) { seconds in
                            Text("\(seconds) secondes").tag(seconds)
                        }
                    }
                } header: {
                    Text("Lecture")
                } footer: {
                    Text("Le fondu enchaîné fait démarrer le morceau suivant en douceur pendant que le précédent s'éteint. Sans effet quand la répétition d'un seul morceau est activée, ni pour les morceaux très courts.")
                }

                Section {
                    LabeledContent("Dossier", value: stats.syncFolderName ?? "Aucun")
                    if stats.syncFolderName != nil {
                        LabeledContent("Dernière synchronisation", value: lastSyncText)
                        LabeledContent("Statistiques du PC", value: pcText)
                        if let error = stats.syncError {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    Button(stats.syncFolderName == nil ? "Choisir le dossier de synchronisation" : "Changer de dossier") {
                        showFolderPicker = true
                    }
                    if stats.syncFolderName != nil {
                        Button {
                            Task { await stats.syncNow() }
                        } label: {
                            HStack {
                                Text("Synchroniser maintenant")
                                if stats.isSyncing {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        Button("Arrêter la synchronisation", role: .destructive) {
                            confirmStopSync = true
                        }
                    }
                } header: {
                    Text("Synchronisation des statistiques")
                } footer: {
                    Text("Choisis un dossier de Google Drive (par exemple « Musique-sync »), le même que sur ton PC. L'app y écrit stats-iphone.json et lit stats-pc.json.")
                }
            }
            .appBackground()
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    stats.setSyncFolder(url)
                case .failure:
                    break
                }
            }
            .confirmationDialog("Arrêter la synchronisation ?", isPresented: $confirmStopSync, titleVisibility: .visible) {
                Button("Arrêter", role: .destructive) { stats.stopSync() }
                Button("Annuler", role: .cancel) { }
            } message: {
                Text("Les fichiers déjà présents dans Google Drive ne sont pas supprimés.")
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
