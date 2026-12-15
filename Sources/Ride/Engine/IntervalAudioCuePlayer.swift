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
    private let sampleRate: Int = 22_050
    private lazy var countdownData: Data = Self.synthesizeWAV(
        notes: [(frequency: 660.0, duration: 0.085, amplitude: 0.22)],
        sampleRate: sampleRate
    )
    private lazy var finalTickData: Data = Self.synthesizeWAV(
        notes: [(frequency: 784.0, duration: 0.095, amplitude: 0.24)],
        sampleRate: sampleRate
    )
    private lazy var harderChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 587.33, duration: 0.09, amplitude: 0.24),
            (frequency: 880.00, duration: 0.16, amplitude: 0.26)
        ],
        sampleRate: sampleRate
    )
    private lazy var easierChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 659.25, duration: 0.09, amplitude: 0.22),
            (frequency: 523.25, duration: 0.16, amplitude: 0.22)
        ],
        sampleRate: sampleRate
    )
    private lazy var finishChimeData: Data = Self.synthesizeWAV(
        notes: [
            (frequency: 523.25, duration: 0.10, amplitude: 0.24),
            (frequency: 659.25, duration: 0.10, amplitude: 0.25),
            (frequency: 783.99, duration: 0.22, amplitude: 0.26)
        ],
        sampleRate: sampleRate
    )

    /// Retain currently playing `NSSound` instances until finished so ARC does not clip playback.
    private var activeSounds: [NSSound] = []

    public init() {}

    public func play(_ cue: IntervalAudioCue) {
        // Keep automated test runs silent unless a test explicitly supplies a custom cue handler.
        guard !Self.isRunningUnderXCTest else { return }
        let data = wavData(for: cue)
        guard let sound = NSSound(data: data) else { return }
        activeSounds.removeAll { !$0.isPlaying }
        activeSounds.append(sound)
        sound.play()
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
