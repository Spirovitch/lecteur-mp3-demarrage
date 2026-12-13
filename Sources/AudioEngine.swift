import Foundation
import AVFoundation

enum EngineError: Error {
    case notRunning
}

/// Moteur audio partagé : chaque morceau passe par un mélangeur, puis par l'égaliseur, puis vers la sortie.
@MainActor
final class AudioEngineHost {
    static let shared = AudioEngineHost()

    static let bandFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    let engine = AVAudioEngine()
    private let mixer = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private var format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    private init() {
        let hardware = engine.mainMixerNode.outputFormat(forBus: 0)
        if hardware.sampleRate > 0 && hardware.channelCount > 0 {
            format = hardware
        }
        engine.attach(mixer)
        engine.attach(eq)
        engine.connect(mixer, to: eq, format: format)
        engine.connect(eq, to: engine.mainMixerNode, format: format)

        for (index, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = Self.bandFrequencies[index]
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        eq.bypass = true
    }

    func ensureRunning() {
        guard !engine.isRunning else { return }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            print("Moteur audio : \(error)")
        }
    }

    func attach(_ node: AVAudioPlayerNode, format sourceFormat: AVAudioFormat) {
        engine.attach(node)
        engine.connect(node, to: mixer, format: sourceFormat)
    }

    func detach(_ node: AVAudioPlayerNode) {
        node.stop()
        engine.disconnectNodeOutput(node)
        engine.detach(node)
    }

    func applyEQ(enabled: Bool, gains: [Float]) {
        for (index, band) in eq.bands.enumerated() where index < gains.count {
            band.gain = gains[index]
        }
        // On baisse le niveau global de la plus forte amplification, pour éviter la saturation.
        let maxBoost = max(gains.max() ?? 0, 0)
        eq.globalGain = enabled ? -maxBoost : 0
        eq.bypass = !enabled
    }
}

/// Lecteur d'un morceau, avec les mêmes fonctions qu'AVAudioPlayer, mais branché sur le moteur audio.
@MainActor
final class EnginePlayer {
    let duration: Double
    var onFinished: (@MainActor () -> Void)?
    private(set) var isPlaying = false

    private let file: AVAudioFile
    private let node = AVAudioPlayerNode()
    private let sampleRate: Double
    private var attached = false
    private var scheduled = false
    private var startFrame: AVAudioFramePosition = 0
    private var pausedTime: Double = 0
    private var generation = 0
    private var fadeTask: Task<Void, Never>?

    init(url: URL) throws {
        let audioFile = try AVAudioFile(forReading: url)
        file = audioFile
        sampleRate = audioFile.processingFormat.sampleRate
        duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
    }

    // MARK: Position et volume

    var currentTime: Double {
        get {
            guard isPlaying,
                  let nodeTime = node.lastRenderTime,
                  let playerTime = node.playerTime(forNodeTime: nodeTime) else { return pausedTime }
            let seconds = Double(startFrame + playerTime.sampleTime) / sampleRate
            return min(max(seconds, 0), duration)
        }
        set { seek(to: newValue) }
    }

    var volume: Float {
        get { node.volume }
        set {
            fadeTask?.cancel()
            node.volume = newValue
        }
    }

    func setVolume(_ target: Float, fadeDuration: Double) {
        fadeTask?.cancel()
        guard fadeDuration > 0.05 else {
            node.volume = target
            return
        }
        let start = node.volume
        let steps = max(Int(fadeDuration / 0.05), 1)
        fadeTask = Task { @MainActor [weak self] in
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self else { return }
                let ratio = Float(step) / Float(steps)
                self.node.volume = start + (target - start) * ratio
            }
        }
    }

    // MARK: Commandes

    /// Branche le lecteur sur le moteur audio et démarre le moteur si besoin.
    func prepareToPlay() throws {
        let host = AudioEngineHost.shared
        if !attached {
            host.attach(node, format: file.processingFormat)
            attached = true
        }
        host.ensureRunning()
        guard host.engine.isRunning else { throw EngineError.notRunning }
    }

    func play() {
        let host = AudioEngineHost.shared
        if !attached {
            host.attach(node, format: file.processingFormat)
            attached = true
        }
        host.ensureRunning()
        guard host.engine.isRunning else { return }

        if pausedTime >= duration - 0.05 { pausedTime = 0 }
        if !scheduled {
            schedule(from: AVAudioFramePosition(pausedTime * sampleRate))
        }
        guard scheduled else { return }
        node.play()
        isPlaying = true
    }

    func pause() {
        guard isPlaying else { return }
        pausedTime = currentTime
        node.pause()
        isPlaying = false
    }

    func stop() {
        generation += 1
        fadeTask?.cancel()
        node.stop()
        isPlaying = false
        scheduled = false
        pausedTime = 0
        if attached {
            AudioEngineHost.shared.detach(node)
            attached = false
        }
    }

    func seek(to time: Double) {
        let clamped = min(max(time, 0), max(duration - 0.05, 0))
        pausedTime = clamped
        guard scheduled else { return }
        let wasPlaying = isPlaying
        generation += 1
        node.stop()
        schedule(from: AVAudioFramePosition(clamped * sampleRate))
        if wasPlaying && scheduled { node.play() }
    }

    /// Relance la lecture à une position donnée (après un changement de sortie audio, par exemple).
    func restart(at position: Double, play shouldPlay: Bool) {
        generation += 1
        node.stop()
        if attached {
            AudioEngineHost.shared.detach(node)
            attached = false
        }
        scheduled = false
        isPlaying = false
        pausedTime = min(max(position, 0), max(duration - 0.05, 0))
        if shouldPlay { play() }
    }

    // MARK: Interne

    private func schedule(from frame: AVAudioFramePosition) {
        generation += 1
        let token = generation
        startFrame = frame
        scheduled = false
        let remaining = file.length - frame
        guard remaining > 0 else { return }
        scheduled = true
        node.scheduleSegment(
            file,
            startingFrame: frame,
            frameCount: AVAudioFrameCount(remaining),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, token == self.generation else { return }
                self.didFinish()
            }
        }
    }

    private func didFinish() {
        generation += 1
        isPlaying = false
        scheduled = false
        pausedTime = 0
        node.stop()
        onFinished?()
    }
}
