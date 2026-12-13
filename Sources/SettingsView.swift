import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.dismiss) private var dismiss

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
            }
            .appBackground()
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
