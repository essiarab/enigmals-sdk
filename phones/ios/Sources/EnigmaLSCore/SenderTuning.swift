import Foundation

/// What the call's senders ask of the line (call-protocol.md, addendum "The voice's bitrate, and no
/// silence suppression"; the web's `chat/callTuning.js`): a call goes as low as a bad line needs, and
/// the voice survives first.
///
/// - Opus with in-band FEC (a lost packet rebuilt from the next) and no `maxaveragebitrate` floor.
/// - Never discontinuous transmission (`usedtx`): a voice activity detector can take soft speech for
///   silence and not send it (the owner, 2026-12-02: "Keep silence suppression off for now, it's too
///   risky"). A remote description that asks for it (an older page) has it taken out first.
/// - The picture degrades `balanced` (resolution and frame rate together), with no minimum bitrate;
///   a maximum only as a cap (`VideoCap`).
/// - The voice's encoding at a high priority, the picture's at a low one (the web's `priority` and
///   `networkPriority`: libwebrtc's bitrate priority is 4 for high and 1 for low).
public enum SenderTuning {
    public static let audioBitratePriority = 4.0
    public static let videoBitratePriority = 1.0

    /// This side's own description before it is set: Opus's `a=fmtp` with `useinbandfec=1` and no
    /// `usedtx`, every other parameter as it was.
    public static func local(_ sdp: String) -> String {
        tuneOpus(sdp) { params in
            params.removeAll { $0.key == "usedtx" || $0.key == "useinbandfec" }
            params.append((key: "useinbandfec", value: "1"))
        }
    }

    /// The other side's description before it is set: a `usedtx` it asks for is taken out.
    public static func remote(_ sdp: String) -> String {
        tuneOpus(sdp, addMissing: false) { params in params.removeAll { $0.key == "usedtx" } }
    }

    /// Changes the `a=fmtp` parameters of every Opus payload (one is added after its `a=rtpmap` when
    /// it has none and `addMissing`); a description without Opus is returned as it is.
    static func tuneOpus(_ sdp: String, addMissing: Bool = true,
                         _ change: (inout [(key: String, value: String?)]) -> Void) -> String {
        let newline = sdp.contains("\r\n") ? "\r\n" : "\n"
        var lines = sdp.components(separatedBy: newline)
        let opus = lines.compactMap { line -> String? in
            guard line.lowercased().hasPrefix("a=rtpmap:"), line.lowercased().contains(" opus/48000") else { return nil }
            return String(line.dropFirst(9).prefix { $0 != " " })
        }
        guard !opus.isEmpty else { return sdp }
        for payload in opus {
            let prefix = "a=fmtp:\(payload) "
            var params: [(key: String, value: String?)] = []
            let at = lines.firstIndex { $0.hasPrefix(prefix) }
            if let at {
                for part in lines[at].dropFirst(prefix.count).split(separator: ";") {
                    let pieces = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1).map(String.init)
                    guard let key = pieces.first, !key.isEmpty else { continue }
                    params.append((key: key, value: pieces.count > 1 ? pieces[1] : nil))
                }
            } else if !addMissing {
                continue
            }
            change(&params)
            guard !params.isEmpty else {
                if let at { lines.remove(at: at) }
                continue
            }
            let line = prefix + params.map { param in param.value.map { "\(param.key)=\($0)" } ?? param.key }.joined(separator: ";")
            if let at {
                lines[at] = line
            } else if let map = lines.firstIndex(where: { $0.lowercased().hasPrefix("a=rtpmap:\(payload) ") }) {
                lines.insert(line, at: map + 1)
            }
        }
        return lines.joined(separator: newline)
    }
}
