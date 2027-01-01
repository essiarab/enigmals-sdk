import Foundation

/// The shell's own credential for calls (docs/design/app-shell-calls.md 3.2; call protocol 2,
/// docs/design/call-protocol.md 1.1):
///
/// - The pairing with the host (the host's own route) adds `callKey`, the device key's public half as
///   an X.509 SubjectPublicKeyInfo in DER, standard base64, and `calls: 2`.
/// - `POST /api/calls/native/session` takes `{ token, v: 2, ts, nonce, <kind>: <value>, sig }`, one
///   kind of `ticket` (a ring), `code` (a call started on the page), `handle` (a call-back from
///   Recents) or `callId` (a renewal during the call); `sig` is the ECDSA P-256 SHA-256 signature, DER,
///   base64url without padding, of `<prefix>|<kind>|<value>|<token>|<ts>|<nonce>`, the prefix the
///   app's tenant at the call service signs with (its `CALLS_TENANT_<ID>_SIGNING_PREFIX`, the
///   kit's configuration: `service.signingPrefix`).
/// - The answer: `{ v: 2, token, expiresInS, iceServers, videoCodec, language, call: { callId, peerId,
///   name, media, context, path, handle, relayLimit, meeting?, peerReach? }, ring, signal?, user? }`. A 426
///   `APP_TOO_OLD` (this build is older than the service's minimum: the app is told an update is
///   needed), an answer that does not say `v: 2` (an older service, after a rollback) and a 409
///   `NATIVE_CALLS_OFF` send the shell to the host's web call.
public enum NativeSession {
    public static let protocolVersion = 2
    public static let path = "api/calls/native/session"

    public enum Kind: String, Sendable { case ticket, code, handle, callId }

    /// The fixed DER header of a P-256 public key's SubjectPublicKeyInfo (id-ecPublicKey, prime256v1,
    /// a BIT STRING of 66 bytes), before the 65-byte uncompressed point.
    public static let p256SpkiHeader: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a,
        0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
    ]

    /// The `callKey` of the pairing: the SPKI of a 65-byte X9.63 point (0x04 ‖ x ‖ y), standard base64.
    public static func callKey(x963 point: Data) -> String? {
        guard point.count == 65, point.first == 0x04 else { return nil }
        return (Data(p256SpkiHeader) + point).base64EncodedString()
    }

    /// The pairing's extra fields.
    public static func pairFields(x963 point: Data) -> [String: JSON]? {
        callKey(x963: point).map { ["callKey": .string($0), "calls": .number(Double(protocolVersion))] }
    }

    /// The text the device key signs, behind the tenant's prefix.
    public static func signedText(prefix: String, kind: Kind, value: String, token: String, ts: Int64, nonce: String) -> String {
        "\(prefix)|\(kind.rawValue)|\(value)|\(token)|\(ts)|\(nonce)"
    }

    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The request's body. `sign` signs the text with the device key (DER); nil when it cannot (the key
    /// gone: pair again), and then there is no body.
    public static func body(prefix: String, kind: Kind, value: String, token: String, now: Double, nonce: Data,
                            sign: (Data) -> Data?) -> JSON? {
        let ts = Int64(now.rounded())
        let nonceText = base64url(nonce)
        let text = signedText(prefix: prefix, kind: kind, value: value, token: token, ts: ts, nonce: nonceText)
        guard let signature = sign(Data(text.utf8)) else { return nil }
        return .object([
            "token": .string(token),
            "v": .number(Double(protocolVersion)),
            "ts": .number(Double(ts)),
            "nonce": .string(nonceText),
            kind.rawValue: .string(value),
            "sig": .string(base64url(signature))
        ])
    }

    public enum Failure: Error, Equatable {
        /// 426: this build is older than the service's minimum (`min`, the protocol it takes): the app
        /// is told an update is needed (`EnigmaLSHost.updateRequired`).
        case appTooOld(min: Int)
        /// A 2xx answer that does not say `v: 2`: an older service (after a rollback). The call goes to
        /// the host's web call; no update is asked.
        case olderService
        /// 409: the `nativeCalls` setting is off for this phone.
        case nativeCallsOff
        /// Any other answer, or none (0): the service could not be reached.
        case refused(status: Int)

        /// Whether the same request may be answered a moment later: nobody answered (0), a service that
        /// is starting or whose store is away (5xx), one asked too often (429), an answer cut off. A
        /// session refused for good (the call is over, the phone signed out) is not asked for again.
        public var passes: Bool {
            guard case .refused(let status) = self else { return false }
            return !(400..<500).contains(status) || status == 408 || status == 429
        }
    }

    /// The call the session names.
    public struct Call: Equatable, Sendable {
        public var callId: String?
        public var peerId: String
        public var name: String
        public var media: CallMedia
        /// The call's context as the host checked it (`HostContext`), or nil.
        public var context: JSON?
        /// The host's locator of the conversation (its `peerPath`), or nil: none given.
        public var path: String?
        /// The opaque Recents handle of this call's other person.
        public var handle: String?
        /// The call's relay limit, the host's numbers, or nil: none.
        public var relayLimit: RelayLimit?
        /// The session names a meeting (`peerId` is then empty, `callId` the meeting's).
        public var meeting: Bool
        /// A call this phone places: the class the other person told last (the reach sensor), if any.
        public var peerReach: ReachClass?
    }

    public struct Grant: Equatable, Sendable {
        public var token: String
        public var expiresInS: Double
        public var iceServers: [IceServer]
        public var videoCodec: String?
        public var language: String?
        public var call: Call
        /// The kept `incoming-call` of a ring.
        public var ring: JSON?
        /// Where the call's socket opens (`signal.url`: the call service's own host), or nil: the
        /// site's own `/socket.io/`.
        public var signal: URL?
        /// The person signed in on this phone (who signs its calls), or nil: a service from before that.
        public var user: String?
    }

    /// The answer read: a grant, or why not.
    public static func read(status: Int, body: Data?) -> Result<Grant, Failure> {
        let json = body.flatMap { JSON.parse($0) }
        switch status {
        case 426:
            let min = json?["min"]?.number.flatMap { $0 == $0.rounded() && $0 > 0 && $0 < 1000 ? Int($0) : nil }
            return .failure(.appTooOld(min: min ?? protocolVersion))
        case 409: return .failure(.nativeCallsOff)
        case 200, 201: break
        default: return .failure(.refused(status: status))
        }
        guard let json else { return .failure(.refused(status: status)) }
        guard json["v"]?.number == Double(protocolVersion) else { return .failure(.olderService) }
        let meeting = json["call"]?["meeting"]?.bool == true
        guard let token = json["token"]?.string, !token.isEmpty, let call = json["call"], let peerId = call["peerId"]?.string,
              !peerId.isEmpty || (meeting && call["callId"]?.string?.isEmpty == false) else {
            return .failure(.refused(status: status))
        }
        let grant = Grant(
            token: token,
            expiresInS: json["expiresInS"]?.number ?? 900,
            iceServers: IceServer.list(json["iceServers"]),
            videoCodec: json["videoCodec"]?.string,
            language: json["language"]?.string,
            call: Call(callId: call["callId"]?.string, peerId: peerId, name: call["name"]?.string ?? "",
                       media: CallMedia(wire: call["media"]?.string), context: HostContext.checked(call["context"]),
                       path: Locator.checked(call["path"]?.string), handle: call["handle"]?.string,
                       relayLimit: RelayLimit(json: call["relayLimit"]), meeting: meeting,
                       peerReach: ReachClass(wire: call["peerReach"])),
            ring: json["ring"] == .null ? nil : json["ring"],
            signal: signalURL(json["signal"]?["url"]?.string),
            user: json["user"]?.string.flatMap { $0.isEmpty ? nil : $0 })
        return .success(grant)
    }

    /// The session's socket address, when it is one: http(s) or ws(s), with a host. Anything else is
    /// left out, and the site's own socket is used, as before the field.
    static func signalURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["https", "http", "wss", "ws"].contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}
