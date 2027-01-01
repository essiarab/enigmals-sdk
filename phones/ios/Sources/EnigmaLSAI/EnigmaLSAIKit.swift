import Foundation
import EnigmaLSCore

/// What the app gives the AI kit (on-device-ai.md 10.2): its tenant (the stores' names), the models'
/// address from its own configuration (the EnigmaLS bucket's name: the owner's answer 5; never written
/// in the kit), what it turns off, and the person's language.
public struct AIConfiguration {
    public var tenant: String
    /// The models' address (https, no query); nil: nothing can be downloaded, only what is here runs.
    public var models: URL?
    public var policy: AIPolicy
    /// The language the person reads in (a base code): summaries' and translations' target.
    public var language: () -> String
    /// The disappearing-message time of the conversation a call belongs to (ms), or nil: none. A kept
    /// transcript of that call ends no later than its start plus that time (the owner's answer 8).
    public var disappearing: (_ callId: String) -> Double?
    /// The kit's version, for the speed test's kept results.
    public var kitVersion: String
    /// A person's name as the app knows them, for a transcript kept on another device (its lines name
    /// people by their ids), or nil.
    public var personName: (_ id: String) -> String?

    public init(tenant: String, models: URL?, policy: AIPolicy = AIPolicy(), kitVersion: String, language: @escaping () -> String,
                disappearing: @escaping (_ callId: String) -> Double? = { _ in nil },
                personName: @escaping (_ id: String) -> String? = { _ in nil }) {
        self.tenant = tenant
        self.models = models
        self.policy = policy
        self.kitVersion = kitVersion
        self.language = language
        self.disappearing = disappearing
        self.personName = personName
    }
}

/// The device's AI (on-device-ai.md 10.2, the owner's answers of 13 December 2026): only open models
/// the kit ships, downloaded from the configured address and checked part by part; a capability runs
/// only where a model passed the bar for the language and the device passed the speed test, and is
/// `off` with its reason everywhere else, never sent anywhere. The app's own calls use it as the
/// engine's `CallAI`; the page in the app's web view through `EnigmaLSAiPlugin`.
///
/// Called on the main queue; the models run on their own queues.
public final class EnigmaLSAIKit {
    public let configuration: AIConfiguration
    public let manifest: ModelManifest
    public let store: ModelStore
    public let transcripts: TranscriptStore
    /// The person's vault for the transcripts (on-device-ai.md 22.3): none until the app sets one
    /// (EnigmaLSAIVault's, once the person is signed in); the one before stops.
    public var vault: AIVaultSync {
        didSet {
            if oldValue !== vault { oldValue.stop() }
            vault.onChanged = { [weak self] in self?.onTranscriptsChanged?() }
        }
    }
    private let speechRuntime: SpeechRuntime?
    private let textRuntime: TextRuntime?
    private let facts: DeviceFacts
    private let checks: AIChecksStore
    private let now: () -> Double
    private let main: (@escaping () -> Void) -> Void
    private let sealer: AISealer

    private let speechQueue = DispatchQueue(label: "enigmals.ai.speech", qos: .userInitiated)
    private let textQueue = DispatchQueue(label: "enigmals.ai.text", qos: .userInitiated)
    /// Loaded models, touched only on their queue
    private var speechModels: [String: SpeechModel] = [:]
    private var textModel: (id: String, model: TextModel)?
    /// Downloads running now: the model's id and its progress
    private var downloading: [String: Double] = [:]
    /// Changes of a capability's state (a download's progress, a test's result)
    public var onChange: (() -> Void)?
    /// The transcripts changed by the person's vault (taken from another device, removed there), on the main queue.
    public var onTranscriptsChanged: (() -> Void)?

    /// The two sources' audio of the app's own calls, for its media taps (`WebRTCMedia`, through
    /// `CallAI.audio(for:)`): recognised only while the call engine's session runs. Never the page's.
    let ownAudio = RecognitionAudio()
    let heardAudio = RecognitionAudio()
    /// The page's own pair (EnigmaLSAiPlugin), fed only by what the page sends (`pageAudio`), never by
    /// the call's taps, with sessions of its own: the page can neither hear nor stop a call of the app
    /// (the review's I-1).
    let pageOwnAudio = RecognitionAudio()
    let pageHeardAudio = RecognitionAudio()
    private var sessions: [SessionKey: Session] = [:]
    private var generation = 0
    /// A call of the app is live: the page may not recognise meanwhile
    public private(set) var callIsLive = false
    /// Files hashed whole again since launch (on their first load: web 23.5's 17)
    private var verified: Set<String> = []

    /// Whose session: the app's call engine's, or the page's.
    struct SessionKey: Hashable {
        let source: CaptionSource
        let page: Bool
    }

    public init(configuration: AIConfiguration, speech: SpeechRuntime?, text: TextRuntime?, manifest: ModelManifest,
                fetcher: ModelFetcher, facts: DeviceFacts, checks: AIChecksStore, sealer: AISealer,
                vault: AIVaultSync = NoVaultSync(), folders: (models: URL, notes: URL),
                now: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 },
                main: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.configuration = configuration
        self.manifest = manifest
        speechRuntime = speech
        textRuntime = text
        self.facts = facts
        self.checks = checks
        self.vault = vault
        self.now = now
        self.main = main
        let base = configuration.models.flatMap(ModelAddress.base)
        self.sealer = sealer
        store = ModelStore(folder: folders.models, manifest: manifest, base: base, fetcher: fetcher,
                           freeBytes: { [facts] in facts.freeBytes(at: folders.models) })
        transcripts = TranscriptStore(folder: folders.notes, sealer: sealer, now: now)
        vault.onChanged = { [weak self] in self?.onTranscriptsChanged?() }
    }

    // MARK: - Capabilities (4)

    /// The models of a purpose this device may run: within its memory and system, not failed here.
    private func candidates(_ purpose: ModelManifest.Model.Purpose, runtime: String?) -> [ModelManifest.Model] {
        guard let runtime else { return [] }
        return manifest.models(for: purpose).filter { model in
            model.runtime == runtime && model.needs.memoryBytes <= facts.memory && (model.needs.ios.map(facts.systemAtLeast) ?? true)
                && checks.result(checkKey(model)) != 0
        }
    }

    /// The model for a use: one that is here and passed first, else the smallest to download.
    private func pick(_ models: [ModelManifest.Model]) -> ModelManifest.Model? {
        models.sorted { a, b in
            let readyA = isReady(a), readyB = isReady(b)
            if readyA != readyB { return readyA }
            return a.bytes < b.bytes
        }.first
    }

    /// A speed test's result is the file's: the summaries' and the translation's entries share one.
    private func checkKey(_ model: ModelManifest.Model) -> String {
        DeviceCheck.key(model: model.files.first?.sha256 ?? model.id, kit: configuration.kitVersion)
    }

    /// Here and passed the speed test.
    private func isReady(_ model: ModelManifest.Model) -> Bool {
        store.isReady(model) && checks.result(checkKey(model)) == 1
    }

    /// A capability's state for a language (or a pair: `language` to `to`), without downloading.
    public func capability(_ capability: AICapability, language: String? = nil, to: String? = nil) -> AICapabilityState {
        guard configuration.policy.allows(capability) else { return .off(.policy) }
        let lang = AILanguage.base(language)
        let models: [ModelManifest.Model]
        let all: [ModelManifest.Model]
        switch capability {
        case .search:
            // The index is the page's (the encryption engine's), with no model (8)
            return .off(.noRunner)
        case .captions:
            all = candidates(.captions, runtime: speechRuntime?.name)
            models = lang.map { lang in all.filter { $0.passes(lang) } } ?? all
        case .summary, .assist:
            all = candidates(.summary, runtime: textRuntime?.name)
            models = lang.map { lang in all.filter { $0.passes(lang) } } ?? all
        case .translate:
            all = candidates(.translate, runtime: textRuntime?.name)
            let target = AILanguage.base(to) ?? AILanguage.base(configuration.language())
            if let lang, let target { models = all.filter { $0.translates(from: lang, to: target) } } else { models = all }
        }
        let runtimePresent = capability == .captions ? speechRuntime != nil : textRuntime != nil
        guard runtimePresent else { return .off(.noRunner) }
        guard !all.isEmpty else { return .off(manifestHas(capability) ? .device : .noRunner) }
        guard let model = pick(models) else { return .off(.language) }
        let languages = capability == .translate ? [] : Set(all.flatMap(\.languages)).sorted()
        if isReady(model) { return AICapabilityState(state: .ready, runner: model.id, languages: languages) }
        if let progress = downloading[model.id] {
            return AICapabilityState(state: .downloading, runner: model.id, languages: languages, progress: progress)
        }
        let missing = store.missingBytes(model)
        if missing > 0, let free = facts.freeBytes(at: store.folder), free < missing + ModelStore.margin { return .off(.storage) }
        return AICapabilityState(state: .downloadable, runner: model.id, languages: languages, downloadBytes: missing)
    }

    private func manifestHas(_ capability: AICapability) -> Bool {
        !manifest.models(for: EnigmaLSAIKit.purpose(capability)).isEmpty
    }

    /// The manifest's purpose a capability runs on ("Ask" and "Draft" on the summaries' model).
    static func purpose(_ capability: AICapability) -> ModelManifest.Model.Purpose {
        switch capability {
        case .captions: return .captions
        case .translate: return .translate
        case .summary, .assist, .search: return .summary
        }
    }

    public enum PrepareError: Error, Equatable {
        case off(AIOffReason)
    }

    /// Downloads and tests the model for a capability and language, from a tap (4.3). A model that fails
    /// the speed test here is not offered again on this device; the next one is tried.
    public func prepare(_ capability: AICapability, language: String? = nil, to: String? = nil,
                        progress: @escaping (Double) -> Void = { _ in }) async throws {
        while true {
            let state = await onMain { self.capability(capability, language: language, to: to) }
            switch state.state {
            case .ready: return
            case .off: throw PrepareError.off(state.reason ?? .noRunner)
            case .downloading: throw PrepareError.off(.failed)
            case .downloadable: break
            }
            guard let id = state.runner, let model = manifest.model(id) else { throw PrepareError.off(.noRunner) }
            await onMain { self.downloading[id] = 0; self.onChange?() }
            do {
                try await store.prepare(model) { value in
                    self.main {
                        self.downloading[id] = value
                        self.onChange?()
                    }
                    progress(value * 0.95)
                }
            } catch {
                await onMain { self.downloading[id] = nil; self.onChange?() }
                if case ModelStoreError.storage = error { throw PrepareError.off(.storage) }
                throw error
            }
            let passed = await speedTest(model)
            await onMain {
                self.downloading[id] = nil
                self.checks.setResult(self.checkKey(model), passed ? 1 : 0)
                self.onChange?()
            }
            progress(1)
            if passed { return }
            // Failed here: its files go, and the next model is tried
            store.remove(model)
        }
    }

    /// Deletes the kit's models of a capability, or all of them (`nil`); what was tested is forgotten.
    public func remove(_ capability: AICapability?) {
        let purposes: [ModelManifest.Model.Purpose] = capability.map { [EnigmaLSAIKit.purpose($0)] } ?? [.captions, .summary, .translate]
        for model in manifest.models where purposes.contains(model.purpose) {
            store.remove(model)
            checks.setResult(checkKey(model), nil)
        }
        speechQueue.async { self.speechModels = [:] }
        textQueue.async { self.textModel = nil }
        onChange?()
    }

    /// The 5 s sample in under 2.5 s; 8 tokens a second (4.3).
    private func speedTest(_ model: ModelManifest.Model) async -> Bool {
        switch model.purpose {
        case .vad, .embed:
            return false
        case .captions:
            return await withCheckedContinuation { continuation in
                speechQueue.async {
                    guard let loaded = self.loadSpeech(model) else { return continuation.resume(returning: false) }
                    let start = Date()
                    _ = try? loaded.transcribe(DeviceCheck.speechSample(), language: model.languages.first ?? "en", abort: { false })
                    continuation.resume(returning: DeviceCheck.speechPasses(seconds: Date().timeIntervalSince(start)))
                }
            }
        case .summary, .translate:
            return await withCheckedContinuation { continuation in
                textQueue.async {
                    guard let loaded = self.loadText(model) else { return continuation.resume(returning: false) }
                    var tokens = 0
                    let start = Date()
                    _ = try? loaded.generate(system: "Count from one to forty in words.", user: "Go.", maxTokens: 48, abort: { false }) { _ in tokens += 1 }
                    continuation.resume(returning: DeviceCheck.textPasses(tokens: tokens, seconds: Date().timeIntervalSince(start)))
                }
            }
        }
    }

    private func loadSpeech(_ model: ModelManifest.Model) -> SpeechModel? {
        if let loaded = speechModels[model.id] { return loaded }
        guard let runtime = speechRuntime, let file = model.files.first, store.isReady(model), verifiedOnce(file),
              let loaded = try? runtime.load(store.path(file)) else { return nil }
        speechModels = [model.id: loaded]
        return loaded
    }

    /// The text model, kept by its file's hash: the summaries' and the translation's entries share one file.
    private func loadText(_ model: ModelManifest.Model) -> TextModel? {
        guard let file = model.files.first else { return nil }
        if let textModel, textModel.id == file.sha256 { return textModel.model }
        textModel = nil
        guard let runtime = textRuntime, store.isReady(model), verifiedOnce(file),
              let loaded = try? runtime.load(store.path(file), contextSize: EnigmaLSAIKit.textContext) else { return nil }
        textModel = (file.sha256, loaded)
        return loaded
    }

    /// A file is hashed again at its first load since the app started (on the model's own queue).
    private func verifiedOnce(_ file: ModelManifest.File) -> Bool {
        verifiedLock.lock()
        let done = verified.contains(file.sha256)
        verifiedLock.unlock()
        if done { return true }
        guard store.verify(file) else { return false }
        verifiedLock.lock()
        verified.insert(file.sha256)
        verifiedLock.unlock()
        return true
    }
    private let verifiedLock = NSLock()

    private func onMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in main { continuation.resume(returning: work()) } }
    }

    // MARK: - Text: summaries, questions, drafts, translation (5.5, 7; the owner's answer 15)

    public enum TextError: Error, Equatable {
        case off(AIOffReason)
        /// Low Power Mode: a summary waits for a second tap (`force`).
        case lowPower
    }

    private func textTasks(for capability: AICapability, language: String?, to: String? = nil) async throws -> (TextTasks, ModelManifest.Model) {
        let state = await onMain { self.capability(capability, language: language, to: to) }
        guard state.state == .ready, let id = state.runner, let model = manifest.model(id) else {
            throw TextError.off(state.state == .ready ? .noRunner : (state.reason ?? .noRunner))
        }
        return try await withCheckedThrowingContinuation { continuation in
            textQueue.async {
                guard let loaded = self.loadText(model) else { return continuation.resume(throwing: TextError.off(.failed)) }
                continuation.resume(returning: (TextTasks(model: loaded, runner: "llama.cpp", modelId: model.id, userSuffix: model.userSuffix,
                                                          now: self.now), model))
            }
        }
    }

    private func onText<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            textQueue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// A summary of lines the page opened or a kept transcript's (7.1), in the reader's language.
    public func summarize(_ lines: [NumberedLine], of: (kind: Summary.Kind, id: String), purpose: Summary.Purpose,
                          language: String? = nil, force: Bool = false, progress: @escaping (Double) -> Void = { _ in }) async throws -> Summary {
        guard force || !facts.lowPower else { throw TextError.lowPower }
        let lang = AILanguage.base(language) ?? AILanguage.base(configuration.language()) ?? "en"
        let (tasks, _) = try await textTasks(for: .summary, language: lang)
        return try await onText { try tasks.summarize(lines, of: of, purpose: purpose, language: lang, abort: { Task.isCancelled }, progress: progress) }
    }

    /// A kept transcript's summary, kept beside it (9.2).
    public func summarizeTranscript(_ id: String, purpose: Summary.Purpose, force: Bool = false,
                                    progress: @escaping (Double) -> Void = { _ in }) async throws -> Summary? {
        guard let transcript = transcripts.read(id) else { return nil }
        let lines = transcript.lines.enumerated().map { index, line in
            NumberedLine(number: index + 1, speaker: line.person == nil ? "Me" : line.name, text: line.text)
        }
        let summary = try await summarize(lines, of: (.call, transcript.call.callId), purpose: purpose, force: force, progress: progress)
        let failure: Error? = await onMain {
            do {
                try self.transcripts.setSummary(id, summary)
                return nil
            } catch {
                return error
            }
        }
        if let failure { throw failure }
        vault.changed()
        return summary
    }

    /// "Ask this conversation": the answer and the lines it rests on, or nil: not in the conversation.
    public func ask(_ question: String, over lines: [NumberedLine], language: String? = nil) async throws -> Summary.Point? {
        let lang = AILanguage.base(language) ?? AILanguage.base(configuration.language()) ?? "en"
        let (tasks, _) = try await textTasks(for: .assist, language: lang)
        return try await onText { try tasks.ask(question, over: lines, language: lang, abort: { Task.isCancelled }) }
    }

    /// "Draft a reply": a message for `me` to change and send, or nil.
    public func draftReply(over lines: [NumberedLine], me: String, wish: String? = nil, language: String? = nil) async throws -> String? {
        let lang = AILanguage.base(language) ?? AILanguage.base(configuration.language()) ?? "en"
        let (tasks, _) = try await textTasks(for: .assist, language: lang)
        return try await onText { try tasks.draftReply(over: lines, me: me, wish: wish, language: lang, abort: { Task.isCancelled }) }
    }

    /// A text from one language into another (the reader's when `to` is nil), or nil.
    public func translate(_ text: String, from: String, to: String? = nil) async throws -> String? {
        let target = AILanguage.base(to) ?? AILanguage.base(configuration.language()) ?? "en"
        guard let source = AILanguage.base(from) else { return nil }
        guard source != target else { return text }
        let (tasks, _) = try await textTasks(for: .translate, language: source, to: target)
        return try await onText { try tasks.translate(text, from: source, to: target, abort: { Task.isCancelled }) }
    }

    // MARK: - Transcripts (6, 9)

    /// Sign-out, "remove this device": every model, transcript and summary goes, and the key with them;
    /// the vault's sync stops (the person's vault keeps what it holds for their other devices).
    public func removeEverything() {
        vault.stop()
        remove(nil)
        transcripts.removeAll()
    }

    /// The transcripts this device keeps, newest first, for the phone's own screen: the first listing
    /// of a launch also takes what the person's vault holds from their other devices (in the background;
    /// `onTranscriptsChanged` then).
    public func listTranscripts() -> [StoredTranscript] {
        vault.listed()
        return transcripts.list()
    }

    /// Kept by the person (no 30-day end), or not; the later keep wins on every device. Its summary stays
    /// as long as it.
    public func pinTranscript(_ id: String, _ on: Bool) throws {
        try transcripts.pin(id, on)
        vault.changed()
    }

    /// Removed here, and from the person's vault and their other devices.
    public func removeTranscript(_ id: String) {
        transcripts.remove(id, vaultOn: vault.isOn)
        vault.removed()
    }

    /// The person asked: the vault's notes now, and this device's into it; nil, or the error's code.
    public func syncTranscripts(_ done: @escaping (String?) -> Void) {
        vault.sync(done)
    }

    // MARK: - Recognition sessions (5.1, 5.2, 4.4)

    /// A source's recognition during a call: its pieces go to the speech model one at a time; lines come
    /// back on the main queue. Stops by itself when the phone is too warm, when it falls behind, or when
    /// the model fails.
    final class Session {
        let language: String
        let model: ModelManifest.Model
        let generation: Int
        let line: (String, String, Bool, Double?) -> Void
        let stopped: (String) -> Void
        var count = 0
        /// Seconds of audio waiting for the model, and since when it has been more than `behindS`
        var waiting = 0.0
        var behindSince: Double?

        init(language: String, model: ModelManifest.Model, generation: Int, line: @escaping (String, String, Bool, Double?) -> Void,
             stopped: @escaping (String) -> Void) {
            self.language = language
            self.model = model
            self.generation = generation
            self.line = line
            self.stopped = stopped
        }
    }

    /// The text model's context, prompt and answer together (7.2: about 4,000 tokens on many phones;
    /// a 1.7B model's cache at 8,192 would take about 1 GB).
    public static let textContext = 4_096

    /// Captions more than this far behind, for this long, stop with `slow` (4.4).
    static let behindS = 6.0
    static let behindForMs = 20_000.0

    private func audio(_ key: SessionKey) -> RecognitionAudio {
        switch (key.source, key.page) {
        case (.own, false): return ownAudio
        case (.heard, false): return heardAudio
        case (.own, true): return pageOwnAudio
        case (.heard, true): return pageHeardAudio
        }
    }

    private func pieceArrived(_ samples: [Float], spokenAt: Double, key: SessionKey, generation: Int) {
        guard let session = sessions[key], session.generation == generation else { return }
        let seconds = Double(samples.count) / SpeechCutter.sampleRate
        session.waiting += seconds
        let time = now()
        if session.waiting > EnigmaLSAIKit.behindS {
            if let since = session.behindSince, time - since >= EnigmaLSAIKit.behindForMs { return stop(key, reason: "slow") }
            if session.behindSince == nil { session.behindSince = time }
        } else {
            session.behindSince = nil
        }
        if facts.tooWarm { return stop(key, reason: "thermal") }
        let model = session.model
        let language = session.language
        speechQueue.async {
            let current = { [weak self] in self?.currentGeneration(key) == generation }
            guard current(), let loaded = self.loadSpeech(model) else {
                return self.main { if self.sessions[key]?.generation == generation { self.stop(key, reason: "failed") } }
            }
            let text = (try? loaded.transcribe(samples, language: language, abort: { !current() })) ?? ""
            self.main {
                guard let session = self.sessions[key], session.generation == generation else { return }
                session.waiting = max(0, session.waiting - seconds)
                let cleaned = Self.clean(text)
                guard !cleaned.isEmpty else { return }
                session.count += 1
                session.line(String(session.count), cleaned, true, spokenAt)
            }
        }
    }

    private let generationLock = NSLock()
    private var generations: [SessionKey: Int] = [:]
    private func currentGeneration(_ key: SessionKey) -> Int? {
        generationLock.lock(); defer { generationLock.unlock() }
        return generations[key]
    }

    private func setGeneration(_ key: SessionKey, _ value: Int?) {
        generationLock.lock()
        generations[key] = value
        generationLock.unlock()
    }

    private func stop(_ key: SessionKey, reason: String) {
        guard let session = sessions.removeValue(forKey: key) else { return }
        end(key)
        session.stopped(reason)
    }

    private func end(_ key: SessionKey) {
        setGeneration(key, nil)
        audio(key).stop()
    }

    /// A session of one owner: its model, its audio started; nil when the language has no ready model.
    private func start(_ key: SessionKey, language: String, line: @escaping (String, String, Bool, Double?) -> Void,
                       stopped: @escaping (String) -> Void) {
        let state = capability(.captions, language: language)
        guard state.state == .ready, let id = state.runner, let model = manifest.model(id) else {
            let reason = state.reason?.rawValue ?? AIOffReason.language.rawValue
            return main { stopped(reason) }
        }
        generation += 1
        let made = generation
        sessions[key] = Session(language: language, model: model, generation: made, line: line, stopped: stopped)
        setGeneration(key, made)
        audio(key).start(now: now) { [weak self] samples, spokenAt in
            self?.main { self?.pieceArrived(samples, spokenAt: spokenAt, key: key, generation: made) }
        }
    }

    // MARK: - The page's captions (EnigmaLSAiPlugin): its own sessions, fed only by what it sends

    public enum PageRefusal: String, Error { case callLive = "call-live" }

    /// The page's recognition of a source it sends itself (its web call's microphone or far end). Refused
    /// while a call of the app is live; never the app's call's audio, never its sessions.
    public func recogniseForPage(_ source: CaptionSource, language: String, line: @escaping (String, String, Bool, Double?) -> Void,
                                 stopped: @escaping (String) -> Void) throws {
        guard !callIsLive else { throw PageRefusal.callLive }
        stopForPage(source)
        start(SessionKey(source: source, page: true), language: language, line: line, stopped: stopped)
    }

    /// A piece of the page's audio (16 kHz mono from the page); dropped unless its page session runs.
    public func pageAudio(_ source: CaptionSource, samples: UnsafeBufferPointer<Float>, sampleRate: Double) {
        (source == .own ? pageOwnAudio : pageHeardAudio).push(samples, sampleRate: sampleRate)
    }

    public func stopForPage(_ source: CaptionSource) {
        let key = SessionKey(source: source, page: true)
        guard sessions.removeValue(forKey: key) != nil else { return }
        end(key)
    }

    /// What Whisper writes for sounds that are not words (`[BLANK_AUDIO]`, `(music)`) is no line.
    static func clean(_ text: String) -> String {
        var out = text
        for (open, close) in [("[", "]"), ("(", ")"), ("*", "*")] {
            while let start = out.range(of: open), let end = out.range(of: close, range: start.upperBound..<out.endIndex) {
                out.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A source's audio while it is recognised (the engine's `CaptionAudio`): cut into pieces of speech
/// on the audio thread, handed to the kit; dropped at once while not listening.
public final class RecognitionAudio: CaptionAudio {
    private let lock = NSLock()
    private var cutter: SpeechCutter?

    public var listening: Bool {
        lock.lock(); defer { lock.unlock() }
        return cutter != nil
    }

    func start(now: @escaping () -> Double, _ onPiece: @escaping (_ samples: [Float], _ spokenAt: Double) -> Void) {
        let made = SpeechCutter(now: now)
        made.onPiece = onPiece
        lock.lock()
        cutter = made
        lock.unlock()
    }

    func stop() {
        lock.lock()
        cutter = nil
        lock.unlock()
    }

    public func push(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) {
        lock.lock()
        let current = cutter
        lock.unlock()
        current?.push(samples, sampleRate: sampleRate)
    }
}

extension EnigmaLSAIKit: CallAI {
    public func captionAbility(_ language: String) -> AIAbility {
        capability(.captions, language: language).ability
    }

    public func recognise(_ source: CaptionSource, language: String, line: @escaping (String, String, Bool, Double?) -> Void,
                          stopped: @escaping (String) -> Void) {
        stopRecognising(source)
        start(SessionKey(source: source, page: false), language: language, line: line, stopped: stopped)
    }

    public func stopRecognising(_ source: CaptionSource) {
        let key = SessionKey(source: source, page: false)
        guard sessions.removeValue(forKey: key) != nil else { return }
        end(key)
    }

    /// A call of the app began or ended: while it is live, the page's sessions stop and none starts.
    public func callLive(_ live: Bool) {
        callIsLive = live
        guard live else { return }
        for source in [CaptionSource.own, .heard] where sessions[SessionKey(source: source, page: true)] != nil {
            stop(SessionKey(source: source, page: true), reason: PageRefusal.callLive.rawValue)
        }
    }

    public func translateAbility(from: String, to: String) -> AIAbility {
        capability(.translate, language: from, to: to).ability
    }

    public func translate(_ text: String, from: String, to: String, done: @escaping (String?) -> Void) {
        Task {
            let translated = try? await self.translate(text, from: from, to: to)
            self.main { done(translated ?? nil) }
        }
    }

    public func keepTranscript(_ call: TranscriptCall) -> CallTranscriptSink? {
        // The conversation's disappearing time caps it from the start (the owner's answer 8)
        let cap = configuration.disappearing(call.callId).map { call.startedAt + $0 }
        let recorder = TranscriptRecorder(id: UUID().uuidString.lowercased(), call: call, store: transcripts, now: now, disappearsAt: cap)
        return VaultedRecorder(recorder: recorder, vault: { [weak self] in self?.vault })
    }

    public func captionRunner(_ language: String) -> String? {
        capability(.captions, language: language).runner
    }

    public func audio(for source: CaptionSource) -> CaptionAudio { source == .own ? ownAudio : heardAudio }
}

/// A kept transcript told to the person's vault when it closes.
private final class VaultedRecorder: CallTranscriptSink {
    let recorder: TranscriptRecorder
    /// The kit's vault when the call ends (the app may set it during the call)
    let vault: () -> AIVaultSync?
    init(recorder: TranscriptRecorder, vault: @escaping () -> AIVaultSync?) {
        self.recorder = recorder
        self.vault = vault
    }
    func consent(_ entry: ConsentEntry) { recorder.consent(entry) }
    func line(_ line: TranscriptLine) { recorder.line(line) }
    func close() {
        recorder.close()
        vault()?.changed()
    }
}
