import Foundation

/// Audio of one source cut into pieces of speech for Whisper (on-device-ai.md 3.2, "Streaming"):
/// resampled to 16 kHz mono, a piece ending at a pause of `pauseMs` or at `maxMs` at the latest; a
/// piece shorter than `minMs` of speech, or silent, is dropped (Whisper invents words in silence).
/// Nothing is kept beyond the piece being gathered, and nothing is written anywhere (9.3).
///
/// `push` runs on WebRTC's audio thread; a finished piece is handed to `onPiece` on that thread with
/// when its speech began (ms since 1970, stamped there as the audio arrives: never after a queue's hop,
/// so a yes that came later never counts for it).
public final class SpeechCutter {
    public static let sampleRate: Double = 16_000
    public static let frameMs: Double = 30
    public static let pauseMs: Double = 600
    public static let maxMs: Double = 12_000
    public static let minMs: Double = 500
    /// A frame's level (RMS, -1...1) from which it counts as speech.
    public static let speechRms: Float = 0.012

    public var onPiece: ((_ samples: [Float], _ spokenAt: Double) -> Void)?

    private let lock = NSLock()
    private let now: () -> Double
    /// When the piece's first speech frame began
    private var pieceStart: Double = 0
    private var frame: [Float] = []
    private var piece: [Float] = []
    private var speechFrames = 0
    private var quietFrames = 0
    // The resampler's state: the last input sample and where the next output falls after it
    private var last: Float = 0
    private var phase: Double = 1
    private var rate: Double = 0

    private static var frameSamples: Int { Int(sampleRate * frameMs / 1000) }
    private static var pauseFrames: Int { Int(pauseMs / frameMs) }
    private static var maxSamples: Int { Int(sampleRate * maxMs / 1000) }
    private static var minSpeechFrames: Int { Int(minMs / frameMs) }

    public init(now: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 }) {
        self.now = now
    }

    /// Drops what was gathered (the source stopped, or its rate changed).
    public func reset() {
        lock.lock()
        clear()
        lock.unlock()
    }

    private func clear() {
        frame.removeAll(keepingCapacity: true)
        piece.removeAll(keepingCapacity: true)
        speechFrames = 0
        quietFrames = 0
        last = 0
        phase = 1
    }

    /// One buffer of mono samples, `-1...1`, at `sampleRate` Hz.
    public func push(_ input: UnsafeBufferPointer<Float>, sampleRate inputRate: Double) {
        guard inputRate >= 8_000, !input.isEmpty else { return }
        var ready: [([Float], Double)] = []
        lock.lock()
        if inputRate != rate {
            rate = inputRate
            clear()
        }
        // Linear interpolation over [last] + input: index 0 is `last`, index k the input's k-1
        let step = inputRate / SpeechCutter.sampleRate
        let count = input.count
        var t = phase
        while Int(t) + 1 <= count {
            let index = Int(t)
            let fraction = Float(t - Double(index))
            let a = index == 0 ? last : input[index - 1]
            let b = input[index]
            frame.append(a + (b - a) * fraction)
            if frame.count == SpeechCutter.frameSamples, let done = takeFrame() { ready.append(done) }
            t += step
        }
        phase = t - Double(count)
        last = input[count - 1]
        lock.unlock()
        for (piece, start) in ready { onPiece?(piece, start) }
    }

    public func push(_ input: [Float], sampleRate inputRate: Double) {
        input.withUnsafeBufferPointer { push($0, sampleRate: inputRate) }
    }

    /// A 30 ms frame into the piece; the piece when it ended (called under the lock).
    private func takeFrame() -> ([Float], Double)? {
        var energy: Float = 0
        for sample in frame { energy += sample * sample }
        let speech = (energy / Float(frame.count)).squareRoot() >= SpeechCutter.speechRms
        defer { frame.removeAll(keepingCapacity: true) }
        if speech {
            // The piece's speech begins with this frame: stamped now, as it arrives
            if speechFrames == 0 { pieceStart = now() - SpeechCutter.frameMs }
            speechFrames += 1
            quietFrames = 0
        } else {
            quietFrames += 1
            // Quiet before any speech is not gathered: a piece starts with its speech
            if speechFrames == 0 {
                piece.removeAll(keepingCapacity: true)
                return nil
            }
        }
        piece.append(contentsOf: frame)
        let paused = quietFrames >= SpeechCutter.pauseFrames
        guard paused || piece.count >= SpeechCutter.maxSamples else { return nil }
        let enough = speechFrames >= SpeechCutter.minSpeechFrames
        let done = enough ? (piece, pieceStart) : nil
        piece.removeAll(keepingCapacity: true)
        speechFrames = 0
        quietFrames = 0
        return done
    }
}
