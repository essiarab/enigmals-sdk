import Foundation

// The runtimes the kit's models run on, as ports (on-device-ai.md 2.3): the kit's logic never imports
// a runtime. EnigmaLSAIWhisper gives Whisper's (whisper.cpp, MIT); EnigmaLSAILlama the text model's
// (llama.cpp, MIT). An app takes the runner products it wants; without one, its capabilities are
// `off`, `no-runner`. A runner loads a file from the device and has no network: it is never given an
// address.

/// A loaded speech model: one piece of 16 kHz mono audio in, its text out. Called on the runner's own
/// queue, one piece at a time per source.
public protocol SpeechModel: AnyObject {
    /// The piece's text in `language` (a base code), never translated. `abort` is asked often; true
    /// stops the work (the text so far, or empty).
    func transcribe(_ samples: [Float], language: String, abort: @escaping () -> Bool) throws -> String
}

public protocol SpeechRuntime {
    /// `whisper.cpp`.
    var name: String { get }
    func load(_ file: URL) throws -> SpeechModel
}

/// A loaded text model with a chat template. Called on the runner's own queue, one request at a time.
public protocol TextModel: AnyObject {
    /// The context in tokens, prompt and answer together, as loaded (read at run time, never assumed: 7.2).
    var contextSize: Int { get }
    /// The tokens a text takes, by the model's own tokenizer.
    func tokenCount(_ text: String) -> Int
    /// The answer to a system and a user message, at most `maxTokens`, each piece handed to `token` as it
    /// is made. `abort` is asked between tokens.
    func generate(system: String, user: String, maxTokens: Int, abort: @escaping () -> Bool, token: (String) -> Void) throws -> String
}

public protocol TextRuntime {
    /// `llama.cpp`.
    var name: String { get }
    func load(_ file: URL, contextSize: Int) throws -> TextModel
}

public enum RunnerError: Error, Equatable {
    case load(String)
    case run(String)
    case aborted
}
