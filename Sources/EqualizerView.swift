import SwiftUI
import MediaPlayer

// MARK: - Préréglages

struct EQPreset: Identifiable {
    let name: String
    let gains: [Float]      // 10 bandes : 32 Hz à 16 kHz, en dB
    var id: String { name }

    static let all: [EQPreset] = [
        EQPreset(name: "Plat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Basses renforcées", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        EQPreset(name: "Aigus renforcés", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        EQPreset(name: "Voix", gains: [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1]),
        EQPreset(name: "Rock", gains: [5, 4, 2, 0, -1, -1, 1, 3, 4, 5]),
        EQPreset(name: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        EQPreset(name: "Jazz", gains: [3, 2, 1, 2, -2, -2, 0, 1, 2, 3]),
        EQPreset(name: "Classique", gains: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        EQPreset(name: "Électro", gains: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        EQPreset(name: "Hip-hop", gains: [5, 4, 2, 3, -1, -1, 2, 0, 2, 3])
    ]
}

// MARK: - Contenu de l'égaliseur

struct EqualizerContent: View {
    @ObservedObject var model: PlayerModel

    private let labels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        VStack(spacing: 24) {
            Toggle("Égaliseur", isOn: $model.eqEnabled)
                .tint(.green)

            Menu {
                ForEach(EQPreset.all) { preset in
                    Button(preset.name) { model.applyEQPreset(preset) }
                }
            } label: {
                HStack {
                    Text("Préréglage : \(model.eqPresetName)")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                }
                .padding(12)
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<10, id: \.self) { index in
                    column(index)
                }
            }
            .opacity(model.eqEnabled ? 1 : 0.4)
            .disabled(!model.eqEnabled)

            Text("Hz")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button("Réinitialiser") { model.resetEQ() }
                .disabled(!model.eqEnabled)

            Spacer()
        }
        .padding()
    }

    private func column(_ index: Int) -> some View {
        VStack(spacing: 8) {
            Text(String(format: "%+.0f", model.eqGains[index]))
                .font(.system(size: 10))
                .monospacedDigit()
                .frame(height: 14)
            Slider(
                value: Binding(
                    get: { Double(model.eqGains[index]) },
                    set: { model.setEQGain(index, Float($0)) }
                ),
                in: -12...12,
                step: 1
            )
            .tint(.white)
            .frame(width: 160)
            .rotationEffect(.degrees(-90))
            .frame(width: 30, height: 160)
            Text(labels[index])
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Version affichée en fenêtre (depuis l'écran de lecture).
struct EqualizerView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EqualizerContent(model: model)
                .appBackground()
                .navigationTitle("Égaliseur")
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

// MARK: - Curseur de volume

/// Curseur du volume de l'iPhone (synchronisé avec les boutons physiques).
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
