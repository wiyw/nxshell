import AVFoundation
import Foundation
import NXShellCore

enum SoundCue: Hashable {
    case move
    case confirm
    case back
    case open
    case error
    case launch
    case capture
}

@MainActor
final class SoundFX {
    var enabled = true

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [SoundCue: AVAudioPCMBuffer] = [:]
    private var started = false

    init() {
        engine.attach(player)
        if let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) {
            engine.connect(player, to: engine.mainMixerNode, format: format)
            buffers = Self.makeBuffers(format: format)
        }
        engine.mainMixerNode.outputVolume = 0.28
    }

    func start() {
        guard !started else { return }
        do {
            try engine.start()
            player.play()
            started = true
        } catch {
            started = false
        }
    }

    func play(_ cue: SoundCue) {
        guard enabled, started, let buffer = buffers[cue] else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying {
            player.play()
        }
    }

    static func cue(for input: ConsoleInput) -> SoundCue? {
        switch input {
        case .up, .down, .left, .right: .move
        case .confirm: .confirm
        case .back: .back
        case .secondary, .tertiary, .menu, .options, .pageUp, .pageDown: .open
        case .captureScreenshot, .captureClip: .capture
        case .exitChord, .homeHeld: .back
        }
    }

    private static func makeBuffers(format: AVAudioFormat) -> [SoundCue: AVAudioPCMBuffer] {
        var result: [SoundCue: AVAudioPCMBuffer] = [:]
        result[.move] = tone(format: format, frequencies: [520], duration: 0.045, volume: 0.18)
        result[.confirm] = tone(format: format, frequencies: [660, 880], duration: 0.09, volume: 0.26)
        result[.back] = tone(format: format, frequencies: [340, 250], duration: 0.08, volume: 0.20)
        result[.open] = tone(format: format, frequencies: [440, 620], duration: 0.075, volume: 0.20)
        result[.error] = tone(format: format, frequencies: [220, 170], duration: 0.16, volume: 0.30)
        result[.launch] = tone(format: format, frequencies: [392, 523, 659, 784], duration: 0.26, volume: 0.28)
        result[.capture] = tone(format: format, frequencies: [980, 1320], duration: 0.10, volume: 0.22)
        return result.compactMapValues { $0 }
    }

    private static func tone(format: AVAudioFormat, frequencies: [Double], duration: Double, volume: Float) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(max(1, rate * duration))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = frames
        let perTone = duration / Double(max(frequencies.count, 1))
        for frame in 0..<Int(frames) {
            let time = Double(frame) / rate
            let index = min(frequencies.count - 1, Int(time / perTone))
            let local = time - Double(index) * perTone
            let envelope = exp(-local * 16) * min(1, local * 180)
            let wave = sin(2 * .pi * frequencies[index] * time)
            channel[frame] = Float(wave * envelope) * volume
        }
        return buffer
    }
}
