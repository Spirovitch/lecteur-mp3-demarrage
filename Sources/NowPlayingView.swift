import SwiftUI
import UIKit

struct NowPlayingView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    @State private var tint: Color = Color(white: 0.15)
    @State private var isDragging = false
    @State private var dragValue: Double = 0
    @State private var showQueue = false
    @State private var showEqualizer = false

    var body: some View {
        if let track = model.current {
            content(for: track)
        }
    }

    private var displayedTime: Double {
        isDragging ? dragValue : model.progress
    }

    private func content(for track: Track) -> some View {
        ZStack {
            LinearGradient(colors: [tint, .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                // En-tête
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3)
                    }
                    Spacer()
                    Text("Lecture en cours")
                        .font(.subheadline)
                        .bold()
                    Spacer()
                    Color.clear.frame(width: 24, height: 24)
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)

                Spacer(minLength: 0)

                // Pochette
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { CoverView(data: track.artworkData) }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                    .padding(.horizontal, model.isPlaying ? 24 : 44)
                    .animation(.spring(duration: 0.4), value: model.isPlaying)

                Spacer(minLength: 0)

                // Titre et artiste
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.title2)
                        .bold()
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)

                // Progression
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { displayedTime },
                            set: { dragValue = $0 }
                        ),
                        in: 0...max(model.duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                dragValue = model.progress
                                isDragging = true
                            } else {
                                model.seek(to: dragValue)
                                isDragging = false
                            }
                        }
                    )
                    .tint(.white)

                    HStack {
                        Text(format(displayedTime))
                        Spacer()
                        Text("-" + format(model.duration - displayedTime))
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 24)

                // Commandes
                HStack(spacing: 28) {
                    Button { model.toggleShuffle() } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 22))
                            .foregroundStyle(model.isShuffled ? Color.green : Color.white.opacity(0.7))
                    }
                    Button { model.previous() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 30))
                    }
                    Button { model.togglePlayPause() } label: {
                        Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 72))
                    }
                    Button { model.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 30))
                    }
                    Button { model.cycleRepeatMode() } label: {
                        Image(systemName: model.repeatMode == .one ? "repeat.1" : "repeat")
                            .font(.system(size: 22))
                            .foregroundStyle(model.repeatMode == .off ? Color.white.opacity(0.7) : Color.green)
                    }
                }

                // Volume
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                    SystemVolumeSlider()
                        .frame(height: 30)
                    Image(systemName: "speaker.wave.3.fill")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 24)

                HStack(spacing: 40) {
                    Button { showEqualizer = true } label: {
                        Label("Égaliseur", systemImage: "slider.vertical.3")
                            .font(.subheadline)
                    }
                    Button { showQueue = true } label: {
                        Label("File d'attente", systemImage: "list.bullet")
                            .font(.subheadline)
                    }
                }
                .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
            .buttonStyle(.plain)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) {
            QueueView(model: model)
        }
        .sheet(isPresented: $showEqualizer) {
            EqualizerView(model: model)
        }
        .task(id: track.id) {
            tint = averageColor(from: track.artworkData) ?? Color(white: 0.15)
        }
    }

    private func format(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Calcule la couleur moyenne d'une pochette, légèrement assombrie pour le fond.
func averageColor(from data: Data?) -> Color? {
    guard let data, let image = UIImage(data: data), let cgImage = image.cgImage else { return nil }

    var pixel = [UInt8](repeating: 0, count: 4)
    let success = pixel.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return true
    }
    guard success else { return nil }

    let factor = 0.75 / 255.0
    return Color(
        red: Double(pixel[0]) * factor,
        green: Double(pixel[1]) * factor,
        blue: Double(pixel[2]) * factor
    )
}


// MARK: - File d'attente

struct QueueView: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = model.current {
                    Section("En cours") {
                        TrackRow(track: current, isCurrent: true)
                    }
                }
                Section("À suivre") {
                    if model.upNext.isEmpty {
                        Text("Rien à suivre")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.upNext) { track in
                        Button {
                            model.jump(to: track)
                        } label: {
                            TrackRow(track: track, isCurrent: false)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        model.removeUpNext(at: offsets)
                    }
                    .onMove { source, destination in
                        model.moveUpNext(from: source, to: destination)
                    }
                }
            }
            .listStyle(.plain)
            .appBackground()
            .navigationTitle("File d'attente")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
