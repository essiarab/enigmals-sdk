import Foundation
import Security
import CryptoKit
import EnigmaLSCore

/// The device key of this iPhone's calls (docs/design/app-shell-calls.md 3.2): a P-256 key pair
/// whose private half is made in the Secure Enclave and never leaves it ("after first unlock, this
/// device only"), under the configuration's keychain tag. Made once, at the first pairing that offers
/// calls; its public half goes to the host with the pairing (`callKey`), and every native session
/// request is signed with it.
struct DeviceKey {
    private let tag: Data

    init(tag: String) {
        self.tag = Data(tag.utf8)
    }

    /// The key, made if there is none yet. nil only where no key can be made at all.
    func current() -> SecKey? {
        if let existing = load() { return existing }
        return make()
    }

    private func load() -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private func make() -> SecKey? {
        // The Secure Enclave where there is one (every iPhone iOS 15 runs on); a simulator has none, and
        // gets a key of the keychain's with the same access, for development only
        let enclave = SecureEnclave.isAvailable
        var flags: SecAccessControlCreateFlags = []
        if enclave { flags.insert(.privateKeyUsage) }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, flags, nil) else { return nil }
        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrAccessControl as String: access
            ] as [String: Any]
        ]
        if enclave { attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave }
        return SecKeyCreateRandomKey(attributes as CFDictionary, nil)
    }

    /// The public half as X9.63 (0x04 ‖ x ‖ y, 65 bytes).
    func publicPoint() -> Data? {
        guard let key = current(), let publicKey = SecKeyCopyPublicKey(key) else { return nil }
        return SecKeyCopyExternalRepresentation(publicKey, nil) as Data?
    }

    /// An ECDSA P-256 SHA-256 signature of `message`, DER (X9.62).
    func sign(_ message: Data) -> Data? {
        guard let key = current() else { return nil }
        return SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) as Data?
    }
}

/// What the pairing left for the calls: the push token the host knows this iPhone by (the token the
/// pairing posted: the native session's `token`), kept in the keychain under the configuration's
/// account, this device only; and the device key.
struct CallPairing {
    private let account: String
    let deviceKey: DeviceKey

    init(ids: EnigmaLSConfiguration.StableIds) {
        account = ids.pairedTokenAccount
        deviceKey = DeviceKey(tag: ids.deviceKeyTag)
    }

    /// The pairing's extra fields (`callKey`, `calls: 2`), and the token remembered for the sessions.
    /// nil without a device key (then the pairing goes as before).
    func pairFields(token: String) -> [String: Any]? {
        guard let point = deviceKey.publicPoint(), let fields = NativeSession.pairFields(x963: point) else { return nil }
        store(token)
        var out: [String: Any] = [:]
        for (key, value) in fields {
            switch value {
            case .string(let text): out[key] = text
            case .number(let number): out[key] = Int(number)
            default: break
            }
        }
        return out
    }

    /// The device key's public half, SPKI in base64url.
    var publicKey: String? {
        deviceKey.publicPoint().map { NativeSession.base64url(Data(NativeSession.p256SpkiHeader) + $0) }
    }

    var token: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func store(_ token: String) {
        let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
        SecItemDelete(match as CFDictionary)
        var item = match
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    /// Whether this iPhone can ask for native sessions at all (paired for calls, its key there).
    var ready: Bool { token != nil && deviceKey.current() != nil }
}

/// The service's routes of the native calls, asked from here without cookies and following no
/// redirect: the session (`/api/calls/native/session`, signed behind the tenant's prefix), the ring's
/// state and Decline, and the speech route (`/api/calls/speech/:peerId`) with the session's
/// `native-call` token.
final class CallBackend {
    static let timeout: TimeInterval = 8
    let site: URL
    let tenant: String
    private let signingPrefix: String
    private let pairing: CallPairing
    private let session: URLSession

    init(service: EnigmaLSConfiguration.Service, pairing: CallPairing) {
        site = service.restBase
        tenant = service.tenant
        signingPrefix = service.signingPrefix
        self.pairing = pairing
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = CallBackend.timeout
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: OperationQueue.main)
    }

    /// One native session: for a ring (`ticket`), a call started on the page (`code`), a call-back
    /// from Recents (`handle`) or a renewal during the call (`callId`). The answer on the main queue.
    func nativeSession(_ kind: NativeSession.Kind, _ value: String, done: @escaping (Result<NativeSession.Grant, NativeSession.Failure>) -> Void) {
        var nonce = Data(count: 16)
        let random = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard random == errSecSuccess, let token = pairing.token,
              let body = NativeSession.body(prefix: signingPrefix, kind: kind, value: value, token: token,
                                            now: Date().timeIntervalSince1970 * 1000, nonce: nonce, sign: pairing.deviceKey.sign) else {
            return DispatchQueue.main.async { done(.failure(.refused(status: 0))) }
        }
        var request = URLRequest(url: site.appendingPathComponent(NativeSession.path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = Data(body.serialized().utf8)
        session.dataTask(with: request) { data, response, _ in
            done(NativeSession.read(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data))
        }.resume()
    }

    /// The call key's public half as the person's device list has it (SPKI, base64url), or nil: none.
    var callKey: String? { pairing.publicKey }

    /// The call key's signature, DER.
    func sign(_ message: Data) -> Data? { pairing.deviceKey.sign(message) }

    /// A person's entry of the key directory, with the session's `native-call` token; nil: not read. On the main queue.
    func keys(of user: String, signal: URL?, token: String, done: @escaping (JSON?) -> Void) {
        guard let url = CallKeys.directory(site: site, signal: signal, user: user) else { return done(nil) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        session.dataTask(with: request) { data, response, _ in
            done(CallKeys.entry(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data))
        }.resume()
    }

    /// One POST of a ticket (the Decline of a ring), as before.
    func post(_ path: String, ticket: String, done: @escaping (Int, Data?) -> Void) {
        var request = URLRequest(url: site.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["ticket": ticket])
        session.dataTask(with: request) { data, response, _ in
            done((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        }.resume()
    }

    /// A caption piece to the speech route.
    func speech(_ piece: Data, peerId: String, language: String?, token: String, done: @escaping (SpeechResult) -> Void) {
        guard var parts = URLComponents(url: site.appendingPathComponent("api/calls/speech/\(peerId)"), resolvingAgainstBaseURL: false) else {
            return done(.dropped)
        }
        if let language { parts.queryItems = [URLQueryItem(name: "lang", value: language)] }
        guard let url = parts.url else { return done(.dropped) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        request.httpBody = piece
        session.dataTask(with: request) { data, response, _ in
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                let text = data.flatMap(JSON.parse)?["text"]?.string ?? ""
                done(.text(text))
            case 503: done(.unavailable)
            default: done(.dropped)
            }
        }.resume()
    }
}

/// The service's requests follow no redirect: it answers them itself, or not at all.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The Socket.IO client's WebSocket: URLSession's, text frames, on the main queue. Public for the
/// app's other sockets on the kit's client (EnigmaLSAIVault's `DirectorySocket`).
public final class URLSessionTransport: NSObject, WebSocketTransport, URLSessionWebSocketDelegate {
    public weak var delegate: WebSocketTransportDelegate?
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    public override init() {
        super.init()
    }

    public func open(_ url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: OperationQueue.main)
        let task = session.webSocketTask(with: url)
        // The server's maxHttpBufferSize is 1 MB; an offer is at most 100,000 characters
        task.maximumMessageSize = 1 << 20
        self.session = session
        self.task = task
        task.resume()
        receive()
    }

    private func receive() {
        task?.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(.string(let text)):
                    self.delegate?.transport(received: text)
                    self.receive()
                case .success:
                    self.receive()
                case .failure:
                    self.finish()
                }
            }
        }
    }

    public func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            DispatchQueue.main.async { self?.finish() }
        }
    }

    public func close() {
        let task = self.task
        self.task = nil
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        session = nil
    }

    private func finish() {
        guard task != nil else { return }
        close()
        delegate?.transportClosed()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        delegate?.transportOpened()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        finish()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish()
    }

    // No redirect for the socket either
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
