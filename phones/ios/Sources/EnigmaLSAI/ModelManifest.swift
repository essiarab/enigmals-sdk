import Foundation
import EnigmaLSCore

/// The kit's list of models (docs/design/on-device-ai.md 3.6; Resources/models.json), in the shape of
/// contracts/fixtures/v2/ai/models-manifest.json, the web kit's: per model its id, purpose, tier,
/// runtime and task, its modules' types, its licence (SPDX), its source (repository and pinned
/// revision), the languages it passed the bar in (measured: the owner's answer 13; a paper's figure
/// never counts), what it needs, and its files with the SHA-256 of each part. A file's address is
/// `<models url>/<sha256>`. The phone's runtimes are `whisper.cpp` and `llama.cpp`; `pairs` (the
/// translation pairs that passed) and `userSuffix` are this kit's own fields, which the web leaves.
///
/// Only open models the kit ships (the owner's answer 3), under MIT, Apache-2.0, BSD, MPL-2.0 or
/// CC-BY-4.0 (answer 4): a manifest with one entry outside the rules is refused whole.
public struct ModelManifest: Equatable, Sendable {
    public static let allowedLicences: Set<String> = ["MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "MPL-2.0", "CC-BY-4.0"]
    public static let purposes: Set<String> = ["captions", "vad", "translate", "summary", "embed"]
    public static let runtimes: Set<String> = ["transformers", "whisper.cpp", "llama.cpp"]

    public var version: Int
    /// The size of a hashed part of a file.
    public var partBytes: Int
    public var models: [Model]

    public struct Model: Equatable, Sendable {
        public enum Purpose: String, Equatable, Sendable { case captions, vad, translate, summary, embed }
        public var id: String
        public var purpose: Purpose
        /// `small`, `turbo`, `base`...: the manifest lists larger tiers first.
        public var tier: String
        /// `whisper.cpp` or `llama.cpp` on the phone: which of the kit's runners loads it.
        public var runtime: String
        public var task: String
        public var dtype: [String: String]
        public var licence: String
        public var source: Source
        /// The languages it passed the bar in (base codes); off everywhere else.
        public var languages: [String]
        /// Translation pairs that passed (`en>fi`).
        public var pairs: [String]
        public var needs: Needs
        public var files: [File]
        /// Text the runner adds after the person's message (a model's own switch, `/no_think`).
        public var userSuffix: String?

        public func passes(_ language: String) -> Bool { languages.contains(language) }

        public func translates(from: String, to: String) -> Bool { pairs.contains("\(from)>\(to)") }

        public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    }

    public struct Source: Equatable, Sendable {
        public var repo: String
        public var revision: String
    }

    public struct File: Equatable, Sendable {
        /// The file as its source names it (the runner's own name for it).
        public var name: String
        public var bytes: Int64
        /// Its SHA-256: its name in the bucket and on the phone.
        public var sha256: String
        /// The SHA-256 of each `partBytes` part, the last one shorter.
        public var parts: [String]
    }

    public struct Needs: Equatable, Sendable {
        public var webgpu: Bool
        public var shaderF16: Bool
        /// The device's memory, at least.
        public var memoryBytes: Int64
        public var diskBytes: Int64
        /// The lowest iOS version the runner's library loads on (the phone's own field).
        public var ios: String?
    }

    public enum ManifestError: Error, Equatable {
        case notJSON
        case field(String)
        case licence(model: String, licence: String)
        case parts(model: String, file: String)
    }

    /// The manifest of a JSON text; refused whole for any entry outside the rules.
    public static func parse(_ data: Data) throws -> ModelManifest {
        guard let json = JSON.parse(data) else { throw ManifestError.notJSON }
        guard json["version"]?.number == 1 else { throw ManifestError.field("version") }
        guard let partBytes = json["partBytes"]?.number, partBytes >= 1, partBytes == partBytes.rounded() else { throw ManifestError.field("partBytes") }
        guard let list = json["models"]?.array else { throw ManifestError.field("models") }
        var models: [Model] = []
        var ids = Set<String>()
        for item in list {
            let model = try readModel(item, partBytes: Int64(partBytes))
            guard ids.insert(model.id).inserted else { throw ManifestError.field("\(model.id): twice") }
            models.append(model)
        }
        return ModelManifest(version: 1, partBytes: Int(partBytes), models: models)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func size(_ value: JSON?) -> Int64? {
        guard let number = value?.number, number >= 0, number == number.rounded(), number <= 9_007_199_254_740_991 else { return nil }
        return Int64(number)
    }

    private static func readModel(_ item: JSON, partBytes: Int64) throws -> Model {
        guard let id = item["id"]?.string, matches(id, #"^[a-z0-9][a-z0-9-]{0,39}$"#) else { throw ManifestError.field("id") }
        guard let purposeText = item["purpose"]?.string, let purpose = Model.Purpose(rawValue: purposeText) else { throw ManifestError.field("\(id): purpose") }
        guard let tier = item["tier"]?.string, !tier.isEmpty, let runtime = item["runtime"]?.string, runtimes.contains(runtime),
              let task = item["task"]?.string, !task.isEmpty else { throw ManifestError.field("\(id): tier, runtime or task") }
        guard let dtypeJSON = item["dtype"]?.object else { throw ManifestError.field("\(id): dtype") }
        var dtype: [String: String] = [:]
        for (key, value) in dtypeJSON {
            guard let text = value.string else { throw ManifestError.field("\(id): dtype") }
            dtype[key] = text
        }
        guard let licence = item["licence"]?.string else { throw ManifestError.field("\(id): licence") }
        guard allowedLicences.contains(licence) else { throw ManifestError.licence(model: id, licence: licence) }
        guard let repo = item["source"]?["repo"]?.string, !repo.isEmpty, let revision = item["source"]?["revision"]?.string,
              matches(revision, #"^[0-9a-f]{40}$"#) else { throw ManifestError.field("\(id): source") }
        guard let languages = item["languages"]?.array?.compactMap(\.string), languages.count == item["languages"]?.array?.count,
              languages.allSatisfy({ matches($0, #"^[a-z]{2,3}$"#) }) else { throw ManifestError.field("\(id): languages") }
        let pairs = item["pairs"]?.array?.compactMap(\.string) ?? []
        guard item["pairs"] == nil || pairs.count == item["pairs"]?.array?.count,
              pairs.allSatisfy({ matches($0, #"^[a-z]{2,3}>[a-z]{2,3}$"#) }) else { throw ManifestError.field("\(id): pairs") }
        guard let needs = item["needs"], let webgpu = needs["webgpu"]?.bool, let shaderF16 = needs["shaderF16"]?.bool,
              let memory = size(needs["memoryBytes"]), let disk = size(needs["diskBytes"]),
              needs["desktop"] == nil || needs["desktop"]?.bool != nil,
              needs["gpuBufferBytes"] == nil || size(needs["gpuBufferBytes"]) != nil else { throw ManifestError.field("\(id): needs") }
        try checkWebFields(item, id: id)
        guard let files = item["files"]?.array, !files.isEmpty else { throw ManifestError.field("\(id): files") }
        var read: [File] = []
        for file in files {
            guard let name = file["name"]?.string, matches(name, #"^(?!.*\.\.)[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$"#) else { throw ManifestError.field("\(id): a file name") }
            guard let bytes = size(file["bytes"]) else { throw ManifestError.field("\(name): its size") }
            guard let sha = file["sha256"]?.string, isHash(sha) else { throw ManifestError.field("\(name): its hash") }
            let parts = file["parts"]?.array?.compactMap(\.string) ?? []
            let expected = max(1, (bytes + partBytes - 1) / partBytes)
            guard Int64(parts.count) == expected, parts.allSatisfy(isHash) else { throw ManifestError.parts(model: id, file: name) }
            read.append(File(name: name, bytes: bytes, sha256: sha, parts: parts))
        }
        return Model(id: id, purpose: purpose, tier: tier, runtime: runtime, task: task, dtype: dtype, licence: licence,
                     source: Source(repo: repo, revision: revision), languages: languages, pairs: pairs,
                     needs: Needs(webgpu: webgpu, shaderF16: shaderF16, memoryBytes: memory, diskBytes: disk, ios: needs["ios"]?.string),
                     files: read, userSuffix: item["userSuffix"]?.string)
    }

    /// The web kit's own fields, which no runner of the phone reads, held to the contract's rules all
    /// the same: one list is right or refused whole on every platform (contracts/fixtures/v2/ai/models-manifest.json).
    private static func checkWebFields(_ item: JSON, id: String) throws {
        if let context = item["context"] {
            guard let tokens = size(context), tokens >= 512 else { throw ManifestError.field("\(id): context") }
        }
        // A translation model's first words: Opus-MT's target-language token (`>>ara<< `), nothing that could be text
        if let prefix = item["prefix"] {
            guard let text = prefix.string, matches(text, #"^>>[a-z]{2,3}(?:_[A-Za-z]{4})?<< $"#) else { throw ManifestError.field("\(id): prefix") }
        }
        if let upstream = item["upstream"] {
            guard let repo = upstream["repo"]?.string, !repo.isEmpty, let revision = upstream["revision"]?.string,
                  matches(revision, #"^[0-9a-f]{40}$"#) else { throw ManifestError.field("\(id): upstream") }
        }
        for (key, longest) in [("attribution", 500), ("changes", 300)] {
            if let notice = item[key] {
                guard let text = notice.string, isNotice(text, longest) else { throw ManifestError.field("\(id): \(key)") }
            }
        }
    }

    /// A licence notice: one line of 1 to `longest` characters, no control character.
    private static func isNotice(_ text: String, _ longest: Int) -> Bool {
        !text.isEmpty && text.utf16.count <= longest && !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    private static func isHash(_ text: String) -> Bool { matches(text, #"^[0-9a-f]{64}$"#) }

    /// The models of a purpose, as the manifest lists them (larger tiers first).
    public func models(for purpose: Model.Purpose) -> [Model] {
        models.filter { $0.purpose == purpose }
    }

    public func model(_ id: String) -> Model? { models.first { $0.id == id } }
}

/// The one address the AI code ever asks (2.3): the configured models' address and a file's SHA-256
/// (`<url>/<sha256>`, the web's), with nothing else: no query, no body, no path of its own.
public enum ModelAddress {
    /// A name of the phone's own folders (a hash, an id): lower-case letters, digits, dots, dashes, underscores.
    public static func validName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9][a-z0-9._-]{0,127}$"#, options: .regularExpression) != nil && !name.contains("..")
    }

    /// The models' address as the host's configuration gives it: https, a host, no query or fragment
    /// or credentials. nil otherwise.
    public static func base(_ url: URL) -> URL? {
        guard url.scheme == "https", let host = url.host, !host.isEmpty, url.query == nil, url.fragment == nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// A file's address, only for a file of the manifest.
    public static func url(base: URL, file: ModelManifest.File, manifest: ModelManifest) -> URL? {
        guard let base = ModelAddress.base(base), file.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              manifest.models.contains(where: { $0.files.contains(file) }) else { return nil }
        return base.appendingPathComponent(file.sha256)
    }
}
