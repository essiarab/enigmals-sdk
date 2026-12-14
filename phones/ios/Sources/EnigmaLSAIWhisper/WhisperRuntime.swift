import Foundation
import EnigmaLSAI
import whisper

/// Whisper on the phone (on-device-ai.md 3.2): whisper.cpp (MIT, the ggml-org release's xcframework,
/// Metal), loading a model file the kit downloaded and checked. No network: whisper.cpp is given a
/// path, never an address. One context a model; each source transcribes on its own state.
public struct WhisperRuntime: SpeechRuntime {
    public let name = "whisper.cpp"

    public init() {
        // whisper.cpp's own log lines say nothing of the audio, but are not wanted in an app's log
        whisper_log_set({ _, _, _ in }, nil)
    }

    public func load(_ file: URL) throws -> SpeechModel {
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        guard let context = file.path.withCString({ whisper_init_from_file_with_params($0, params) }) else {
            throw RunnerError.load(file.lastPathComponent)
        }
        return WhisperModel(context: context)
    }
}

final class WhisperModel: SpeechModel {
    private let context: OpaquePointer
    private let lock = NSLock()
    /// A state per thread's use: transcriptions of the two sources never share one
    private var spare: [OpaquePointer] = []

    init(context: OpaquePointer) {
        self.context = context
    }

    deinit {
        for state in spare { whisper_free_state(state) }
        whisper_free(context)
    }

    private func takeState() throws -> OpaquePointer {
        lock.lock()
        defer { lock.unlock() }
        if let state = spare.popLast() { return state }
        guard let state = whisper_init_state(context) else { throw RunnerError.run("state") }
        return state
    }

    private func giveBack(_ state: OpaquePointer) {
        lock.lock()
        spare.append(state)
        lock.unlock()
    }

    func transcribe(_ samples: [Float], language: String, abort: @escaping () -> Bool) throws -> String {
        let state = try takeState()
        defer { giveBack(state) }
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.translate = false
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = false
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.detect_language = false
        let box = AbortBox(abort)
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }
        params.abort_callback = { data in
            guard let data else { return false }
            return Unmanaged<AbortBox>.fromOpaque(data).takeUnretainedValue().ask()
        }
        params.abort_callback_user_data = unmanaged.toOpaque()
        let result: Int32 = language.withCString { code in
            params.language = code
            return samples.withUnsafeBufferPointer { buffer in
                whisper_full_with_state(context, state, params, buffer.baseAddress, Int32(buffer.count))
            }
        }
        if abort() { return "" }
        guard result == 0 else { throw RunnerError.run("whisper_full \(result)") }
        var text = ""
        for index in 0..<whisper_full_n_segments_from_state(state) {
            if let segment = whisper_full_get_segment_text_from_state(state, index) { text += String(cString: segment) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The kit's abort question, reachable from whisper.cpp's C callback.
final class AbortBox {
    private let asked: () -> Bool
    init(_ asked: @escaping () -> Bool) { self.asked = asked }
    func ask() -> Bool { asked() }
}
