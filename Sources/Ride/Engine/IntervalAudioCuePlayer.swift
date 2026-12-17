import AppKit
import Foundation

/// Discrete workout audio cues fired during active structured riding.
public enum IntervalAudioCue: Equatable, Sendable {
    /// Short tick fired at 3, 2, and 1 seconds remaining in the current interval.
    case countdown(secondsRemaining: Int)
    /// Chime fired when entering a new interval (`isHarder` distinguishes rising vs recovery effort).
    case intervalStart(isHarder: Bool)
    /// Triad chime fired when crossing the workout finish line.
    case workoutComplete
}

/// Synthesizes and plays crisp, subtle interval countdown ticks and transition chimes in memory
/// using standard PCM WAV buffers via `NSSound` (no external audio assets required).
@MainActor
public final class IntervalAudioCuePlayer {
    public nonisolated static let minVolume: Double = 0.0
    public nonisolated static let maxVolume: Double = 1.0
    public nonisolated static let defaultVolume: Double = 0.50

    /// Clamps and quantizes a normalized interval audio volume to whole 1% increments in `0.0...1.0`.
    public nonisolated static func clampedVolume(_ value: Double) -> Double {
        guard value.isFinite else { return defaultVolume }
        let quantized = (value * 100.0).rounded() / 100.0
        return max(minVolume, min(maxVolume, quantized))
    }

    /// Maps a UI volume (`0.0...1.0`) to a perceptually smooth linear `NSSound.volume` gain (`0.0...1.0`).
    /// At `defaultVolume` (`0.50`), gain is `~0.354`, matching the baseline subtle cue level while
    /// leaving ~+9.5 dB of clean headroom at `1.00` to cut through fans and music.
    public nonisolated static func playbackGain(for volume: Double) -> Float {
        let clamped = clampedVolume(volume)
        guard clamped > 0.0 else { return 0.0 }
        return Float(pow(clamped, 1.5))
    }

    private let sampleRate: Int = 22_050
    private lazy var countdownData: Data = Self.synthesizeWAV(
        notes: [(frequency: 660.0, duration: 0.085, amplitude: 0.66)],
        sampleRate: sampleRate
    )
    private lazy var finalTickData: Data = Self.synthesizeWAV(
        notes: [(frequency: 784.0, duration: 0.095, amplitude: 0.72)],
        sampleRate: sampleRate
    )
    private lazy var harderChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 587.33, duration: 0.09, amplitude: 0.72),
            (frequency: 880.00, duration: 0.16, amplitude: 0.78)
        ],
        sampleRate: sampleRate
    )
    private lazy var easierChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 659.25, duration: 0.09, amplitude: 0.66),
            (frequency: 523.25, duration: 0.16, amplitude: 0.66)
        ],
        sampleRate: sampleRate
    )
    private lazy var finishChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 523.25, duration: 0.10, amplitude: 0.72),
            (frequency: 659.25, duration: 0.10, amplitude: 0.75),
            (frequency: 783.99, duration: 0.22, amplitude: 0.78)
        ],
        sampleRate: sampleRate
    )

    /// Retain currently playing `NSSound` instances until finished so ARC does not clip playback.
    private var activeSounds: [NSSound] = []
    internal var onPlayForTesting: ((IntervalAudioCue, Double, Float, Bool) -> Void)?

    public init() {}

    public func play(
        _ cue: IntervalAudioCue,
        volume: Double = IntervalAudioCuePlayer.defaultVolume,
        replaceActive: Bool = false
    ) {
        let clamped = Self.clampedVolume(volume)
        let gain = Self.playbackGain(for: clamped)
        guard gain > 0 else {
            if replaceActive { stopAll() }
            return
        }
        if let onPlayForTesting {
            onPlayForTesting(cue, clamped, gain, replaceActive)
            return
        }
        // Keep automated test runs silent unless a test explicitly supplies a custom cue handler.
        guard !Self.isRunningUnderXCTest else { return }
        if replaceActive {
            stopAll()
        }
        let data = wavData(for: cue)
        guard let sound = NSSound(data: data) else { return }
        sound.volume = gain
        activeSounds.removeAll { !$0.isPlaying }
        activeSounds.append(sound)
        sound.play()
    }

    public func updateActiveVolume(_ volume: Double) {
        let gain = Self.playbackGain(for: volume)
        activeSounds.removeAll { !$0.isPlaying }
        if gain <= 0 {
            stopAll()
        } else {
            for sound in activeSounds {
                sound.volume = gain
            }
        }
    }

    public func stopAll() {
        for sound in activeSounds {
            sound.stop()
        }
        activeSounds.removeAll()
    }

    public func wavData(for cue: IntervalAudioCue) -> Data {
        switch cue {
        case .countdown(let sec):
            return sec <= 1 ? finalTickData : countdownData
        case .intervalStart(let isHarder):
            return isHarder ? harderChimeData : easierChimeData
        case .workoutComplete:
            return finishChimeData
        }
    }

    private static var isRunningUnderXCTest: Bool {
        NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    }

    /// Generates a valid 16-bit mono PCM WAV buffer with smooth raised-cosine fade envelopes.
    public static func synthesizeWAV(
        notes: [(frequency: Double, duration: Double, amplitude: Double)],
        sampleRate: Int = 22_050
    ) -> Data {
        var pcmSamples: [Int16] = []
        let gapSamples = Int(Double(sampleRate) * 0.015)

        for (noteIndex, note) in notes.enumerated() {
            let count = max(1, Int(Double(sampleRate) * max(0.01, note.duration)))
            let attackSamples = max(1, min(count / 4, Int(Double(sampleRate) * 0.008)))
            let releaseSamples = max(1, min(count / 2, Int(Double(sampleRate) * 0.025)))
            let amp = max(0.0, min(0.9, note.amplitude))

            for i in 0..<count {
                let t = Double(i) / Double(sampleRate)
                var env = 1.0
                if i < attackSamples {
                    let u = Double(i) / Double(attackSamples)
                    env = 0.5 - 0.5 * cos(.pi * u)
                } else if i >= count - releaseSamples {
                    let u = Double(count - 1 - i) / Double(releaseSamples)
                    env = 0.5 - 0.5 * cos(.pi * u)
                }
                // Warm fundamental + tiny gentle 2nd harmonic so ticks sound musical instead of harsh beeps.
                let wave = sin(2.0 * .pi * note.frequency * t) * 0.88
                    + sin(4.0 * .pi * note.frequency * t) * 0.12
                let scaled = max(-1.0, min(1.0, wave * env * amp))
                pcmSamples.append(Int16((scaled * Double(Int16.max)).rounded()))
            }

            if noteIndex + 1 < notes.count {
                pcmSamples.append(contentsOf: repeatElement(Int16(0), count: gapSamples))
            }
        }

        let dataByteCount = UInt32(pcmSamples.count * MemoryLayout<Int16>.size)
        let riffChunkSize = UInt32(36) + dataByteCount
        var data = Data(capacity: Int(44 + dataByteCount))

        func appendASCII(_ s: String) {
            data.append(contentsOf: s.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(riffChunkSize)
        appendASCII("WAVE")

        appendASCII("fmt ")
        appendLE(UInt32(16))             // PCM fmt chunk size
        appendLE(UInt16(1))              // AudioFormat = 1 (PCM)
        appendLE(UInt16(1))              // NumChannels = 1 (Mono)
        appendLE(UInt32(sampleRate))     // SampleRate
        appendLE(UInt32(sampleRate * 2)) // ByteRate = SampleRate * 1 * 16/8
        appendLE(UInt16(2))              // BlockAlign = 1 * 16/8
        appendLE(UInt16(16))             // BitsPerSample = 16

        appendASCII("data")
        appendLE(dataByteCount)
        for sample in pcmSamples {
            appendLE(sample)
        }

        return data
    }
}
