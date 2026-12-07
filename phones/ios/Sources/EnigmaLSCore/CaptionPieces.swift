import Foundation

/// The captions' audio of a shell (docs/design/app-shell-calls.md 9.1, call-protocol.md 3.5): the
/// call's own microphone audio, as WebRTC's capture delegate hands it over (float samples at the
/// call's rate), made 16 kHz mono and cut in pieces of `pieceMs` for `POST /api/calls/speech/:peerId`
/// as 16-bit little-endian PCM. Only while `listening` (the core says: captions on here or there,
/// microphone on, not held); a silent piece (`silenceRms`) and a piece past the route's pace
/// (`perMinute`) are dropped. Never a second capture, nothing written anywhere.
///
/// `push` runs on WebRTC's audio thread; the rest on the engine's. A lock keeps them apart, and a
/// piece is handed to `onPiece` on the thread that completed it (the glue moves it to the main queue).
public final class CaptionPieces {
    public static let sampleRate: Double = 16_000
    public static let pieceMs: Double = 6_000
    public static let perMinute = 14
    public static let silenceRms: Float = 0.01

    public var onPiece: ((Data) -> Void)?

    private let lock = NSLock()
    private let now: () -> Double
    private var on = false
    private var samples: [Float] = []
    private var sent: [Double] = []
    // The resampler's state: the last input sample and where the next output falls after it
    private var last: Float = 0
    private var phase: Double = 1
    private var rate: Double = 0

    private static var pieceSamples: Int { Int(sampleRate * pieceMs / 1000) }

    public init(now: @escaping () -> Double) {
        self.now = now
    }

    /// Whether the microphone's audio is gathered now; off drops what was gathered.
    public var listening: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set {
            lock.lock()
            on = newValue
            if !newValue { reset() }
            lock.unlock()
        }
    }

    private func reset() {
        samples.removeAll(keepingCapacity: true)
        last = 0
        phase = 1
    }

    /// One buffer of the microphone's audio, mono, `-1...1`, at `sampleRate` Hz.
    public func push(_ input: UnsafeBufferPointer<Float>, sampleRate inputRate: Double) {
        guard inputRate >= 8_000, !input.isEmpty else { return }
        lock.lock()
        guard on else { lock.unlock(); return }
        if inputRate != rate {
            rate = inputRate
            reset()
        }
        // Linear interpolation over [last] + input: index 0 is `last`, index k the input's k-1
        let step = inputRate / CaptionPieces.sampleRate
        let count = input.count
        var t = phase
        while Int(t) + 1 <= count {
            let index = Int(t)
            let fraction = Float(t - Double(index))
            let a = index == 0 ? last : input[index - 1]
            let b = input[index]
            samples.append(a + (b - a) * fraction)
            t += step
        }
        phase = t - Double(count)
        last = input[count - 1]
        var ready: Data?
        if samples.count >= CaptionPieces.pieceSamples {
            let piece = Array(samples.prefix(CaptionPieces.pieceSamples))
            samples.removeFirst(CaptionPieces.pieceSamples)
            ready = take(piece)
        }
        lock.unlock()
        if let ready { onPiece?(ready) }
    }

    public func push(_ input: [Float], sampleRate inputRate: Double) {
        input.withUnsafeBufferPointer { push($0, sampleRate: inputRate) }
    }

    /// The piece as PCM, or nil when silent or past the pace (called under the lock).
    private func take(_ piece: [Float]) -> Data? {
        var energy: Float = 0
        for sample in piece { energy += sample * sample }
        let rms = (energy / Float(piece.count)).squareRoot()
        guard rms >= CaptionPieces.silenceRms else { return nil }
        let at = now()
        sent.removeAll { at - $0 >= 60_000 }
        guard sent.count < CaptionPieces.perMinute else { return nil }
        sent.append(at)
        var data = Data(capacity: piece.count * 2)
        for sample in piece {
            let clipped = max(-1, min(1, sample))
            let value = Int16(clipped * Float(Int16.max))
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}
