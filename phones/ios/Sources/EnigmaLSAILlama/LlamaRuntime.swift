import Foundation
import EnigmaLSAI
import llama

/// The text model on the phone (on-device-ai.md 3.4, 7): llama.cpp (MIT, Metal), loading a GGUF file
/// the kit downloaded and checked, with the model's own chat template. No network: llama.cpp is given
/// a path, never an address. Bound to llama.cpp's interface of the pinned release (Package.swift):
/// the batch API of `llama_batch_ext` and `llama_process`.
public struct LlamaRuntime: TextRuntime {
    public let name = "llama.cpp"

    public init() {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }

    public func load(_ file: URL, contextSize: Int) throws -> TextModel {
        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = -1
        guard let model = file.path.withCString({ llama_model_load_from_file($0, modelParams) }) else {
            throw RunnerError.load(file.lastPathComponent)
        }
        var params = llama_context_default_params()
        params.n_ctx = UInt32(contextSize)
        params.n_batch = 512
        params.n_ubatch = 512
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.n_threads = threads
        params.n_threads_batch = threads
        params.no_perf = true
        guard let context = llama_init_from_model(model, params) else {
            llama_model_free(model)
            throw RunnerError.load("context")
        }
        guard let vocab = llama_model_get_vocab(model) else {
            llama_free(context)
            llama_model_free(model)
            throw RunnerError.load("vocabulary")
        }
        return LlamaModel(model: model, context: context, vocab: vocab)
    }
}

final class LlamaModel: TextModel {
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    private let template: String?

    init(model: OpaquePointer, context: OpaquePointer, vocab: OpaquePointer) {
        self.model = model
        self.context = context
        self.vocab = vocab
        template = llama_model_chat_template(model, nil).map { String(cString: $0) }
    }

    deinit {
        llama_free(context)
        llama_model_free(model)
    }

    var contextSize: Int { Int(llama_n_ctx(context)) }

    func tokenCount(_ text: String) -> Int { tokens(text, special: false).count }

    /// The prompt is tokenized with its special tokens (the template's) and the model's own start; a
    /// count of plain text without them.

    private func tokens(_ text: String, special: Bool) -> [llama_token] {
        let utf8 = Array(text.utf8CString)
        let length = Int32(utf8.count - 1)
        var out = [llama_token](repeating: 0, count: Int(length) + 8)
        var count = llama_tokenize(vocab, utf8, length, &out, Int32(out.count), special, special)
        if count < 0, count != Int32.min {
            out = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocab, utf8, length, &out, Int32(out.count), special, special)
        }
        return Array(out.prefix(Int(max(0, count))))
    }

    /// The prompt in the model's chat template (llama.cpp's built-in ones), the assistant's turn opened.
    private func prompt(system: String, user: String) throws -> String {
        let roles = ["system", "user"]
        let contents = [system, user]
        var cStrings: [UnsafeMutablePointer<CChar>] = []
        defer { cStrings.forEach { free($0) } }
        var messages: [llama_chat_message] = []
        for (role, content) in zip(roles, contents) {
            guard let r = strdup(role), let c = strdup(content) else { throw RunnerError.run("memory") }
            cStrings += [r, c]
            messages.append(llama_chat_message(role: UnsafePointer(r), content: UnsafePointer(c)))
        }
        var size = Int32((system.utf8.count + user.utf8.count) * 2 + 256)
        for _ in 0..<2 {
            var buffer = [CChar](repeating: 0, count: Int(size))
            let written = LlamaModel.withOptionalCString(template) { tmpl in
                llama_chat_apply_template(tmpl, messages, messages.count, true, &buffer, size)
            }
            guard written >= 0 else { throw RunnerError.run("template") }
            if written <= size {
                return String(decoding: buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            size = written
        }
        throw RunnerError.run("template")
    }

    private static func withOptionalCString<R>(_ text: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        guard let text else { return body(nil) }
        return text.withCString { body($0) }
    }

    func generate(system: String, user: String, maxTokens: Int, abort: @escaping () -> Bool, token: (String) -> Void) throws -> String {
        let text = try prompt(system: system, user: user)
        let input = tokens(text, special: true)
        let limit = contextSize
        guard !input.isEmpty, input.count + maxTokens <= limit else { throw RunnerError.run("context") }
        llama_memory_clear(llama_get_memory(context), true)

        guard let batch = llama_batch_ext_init(context) else { throw RunnerError.run("batch") }
        defer { llama_batch_ext_free(batch) }
        var position: llama_pos = 0
        // The prompt in batches of at most 512, the last token's logits asked
        var index = 0
        while index < input.count {
            llama_batch_ext_clear(batch)
            let end = min(input.count, index + 512)
            for at in index..<end {
                let slot = llama_batch_ext_add_token(batch, 0, input[at])
                guard slot >= 0 else { throw RunnerError.run("batch \(slot)") }
                var pos = position
                _ = llama_batch_ext_set_pos(batch, slot, &pos)
                position += 1
                if at == input.count - 1 { _ = llama_batch_ext_set_output_logits(batch, slot, true) }
            }
            let status = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard status == 0 else { throw RunnerError.run("process \(status)") }
            index = end
            if abort() { throw RunnerError.aborted }
        }

        // Greedy with a light repetition penalty: a record of what was said, not a story
        guard let chain = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw RunnerError.run("sampler") }
        defer { llama_sampler_free(chain) }
        // The 40 likeliest first: the penalty over the whole vocabulary would be slow (llama.h's note)
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.1, 0, 0))
        llama_sampler_chain_add(chain, llama_sampler_init_greedy())

        var answer = [UInt8]()
        var piece = [CChar](repeating: 0, count: 256)
        for _ in 0..<maxTokens {
            if abort() { throw RunnerError.aborted }
            let next = llama_sampler_sample(chain, context, -1)
            if llama_vocab_is_eog(vocab, next) { break }
            let length = llama_token_to_piece(vocab, next, &piece, Int32(piece.count), 0, false)
            if length > 0 {
                let bytes = piece.prefix(Int(length)).map { UInt8(bitPattern: $0) }
                answer += bytes
                token(String(decoding: bytes, as: UTF8.self))
            }
            llama_batch_ext_clear(batch)
            let slot = llama_batch_ext_add_token(batch, 0, next)
            guard slot >= 0 else { throw RunnerError.run("batch \(slot)") }
            var pos = position
            _ = llama_batch_ext_set_pos(batch, slot, &pos)
            _ = llama_batch_ext_set_output_logits(batch, slot, true)
            position += 1
            guard Int(position) < limit else { break }
            let status = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard status == 0 else { throw RunnerError.run("process \(status)") }
        }
        return String(decoding: answer, as: UTF8.self)
    }
}
