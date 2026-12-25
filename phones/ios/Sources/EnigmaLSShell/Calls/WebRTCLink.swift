import Foundation
import WebRTC
import EnigmaLSCore

/// The call's connection on WebRTC (EnigmaLSCore's `PeerLink`), as call-protocol.md section 5 asks:
/// an audio and a video section both ways (`sendrecv`, found by kind, never by place), no track on a
/// sender before the answer, the camera, the screen and mute as a change of the sender's track (never a
/// renegotiation), and the pointer's negotiated data channel (id 7, its label the tenant's: a browser's
/// side and the tenant's older apps carry the same, `TenantNames`) made before any offer or answer. WebRTC's callbacks come on its threads; everything goes on to the engine on the main queue.
///
/// libwebrtc does not reuse a transceiver made with `addTransceiver` for a remote offer's sections, so
/// the side that offers makes its two transceivers itself, and the side that answers takes the ones the
/// offer made and turns them `sendrecv`.
///
/// The senders as the call protocol's addendum of 2026-12-02 asks (SenderTuning): Opus with in-band
/// FEC and never DTX in both descriptions, the voice at a high priority and the picture at a low one,
/// the picture degrading balanced with no minimum bitrate and a maximum only as a cap (VideoCap).
final class WebRTCLink: NSObject, PeerLink {
    weak var delegate: PeerLinkDelegate?
    private let media: WebRTCMedia
    private let connection: RTCPeerConnection
    private let pointer: RTCDataChannel?
    /// The call's own data channel (id 8, `<tenant>-data`): the devices' AI hello and lines (on-device-ai.md 5.3)
    private let data: RTCDataChannel?
    /// The other device's budget on the data channel, counted on WebRTC's thread before the hop to
    /// the main queue: a flood is dropped where it arrives (the review of 13 December, on-device-ai.md 24.4)
    private let dataBudget = DataBudget()
    /// The other side's picture, when it changes (the call screen's remote view).
    var onRemoteVideo: ((RTCVideoTrack?) -> Void)?
    // The picture's cap follows both (VideoCap): the path through a relay, the other side's lower step
    private var relayed = false
    private var lowered = false
    /// The data channel's budget is counted here (`dataBudget`), not again by the core.
    var countsDataBudget: Bool { true }

    init?(media: WebRTCMedia, iceServers: [IceServer], relayOnly: Bool) {
        self.media = media
        let configuration = RTCConfiguration()
        configuration.iceServers = WebRTCLink.servers(iceServers)
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        configuration.rtcpMuxPolicy = .require
        // A new network is found during the call (Wi-Fi to mobile data), as the web's restarts expect
        configuration.continualGatheringPolicy = .gatherContinually
        configuration.iceTransportPolicy = relayOnly ? .relay : .all
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = media.factory.peerConnection(with: configuration, constraints: constraints, delegate: nil) else { return nil }
        self.connection = connection
        let channel = RTCDataChannelConfiguration()
        channel.isNegotiated = true
        channel.channelId = 7
        // The tenant's wire names (the pointer's label, the stream, the tracks: WebRTCMedia.names)
        pointer = connection.dataChannel(forLabel: media.names.pointer, configuration: channel)
        let dataChannel = RTCDataChannelConfiguration()
        dataChannel.isNegotiated = true
        dataChannel.channelId = 8
        data = connection.dataChannel(forLabel: media.names.data, configuration: dataChannel)
        super.init()
        connection.delegate = self
        pointer?.delegate = self
        data?.delegate = self
    }

    private func transceiver(_ kind: RTCRtpMediaType) -> RTCRtpTransceiver? {
        connection.transceivers.first { $0.mediaType == kind && !$0.isStopped }
    }

    var hasRemoteDescription: Bool { connection.remoteDescription != nil }
    var hasLocalOffer: Bool { connection.signalingState == .haveLocalOffer }

    // MARK: - Descriptions

    private static func rtc(_ description: SessionDescription) -> RTCSessionDescription {
        let type: RTCSdpType
        switch description.type {
        case .offer: type = .offer
        case .answer: type = .answer
        case .pranswer: type = .prAnswer
        case .rollback: type = .rollback
        }
        return RTCSessionDescription(type: type, sdp: description.sdp)
    }

    private static func wire(_ description: RTCSessionDescription) -> SessionDescription {
        let type: SessionDescription.Kind
        switch description.type {
        case .offer: type = .offer
        case .prAnswer: type = .pranswer
        case .rollback: type = .rollback
        default: type = .answer
        }
        return SessionDescription(type: type, sdp: description.sdp)
    }

    func setRemote(_ description: SessionDescription, done: @escaping (Error?) -> Void) {
        // An older page asks for DTX: taken out, this side never sends it
        let tuned = SessionDescription(type: description.type, sdp: SenderTuning.remote(description.sdp))
        connection.setRemoteDescription(WebRTCLink.rtc(tuned)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if error == nil {
                    if description.type == .offer {
                        // The offer's own transceivers send too (the camera and the microphone go on later)
                        for one in self.connection.transceivers where !one.isStopped {
                            one.setDirection(.sendRecv, error: nil)
                        }
                    }
                    self.onRemoteVideo?(self.transceiver(.video)?.receiver.track as? RTCVideoTrack)
                    self.tuneSenders()
                }
                done(error)
            }
        }
    }

    func makeOffer(iceRestart: Bool, done: @escaping (Result<SessionDescription, Error>) -> Void) {
        if transceiver(.audio) == nil {
            let both = RTCRtpTransceiverInit()
            both.direction = .sendRecv
            both.streamIds = [media.names.streamId]
            _ = connection.addTransceiver(of: .audio, init: both)
            _ = connection.addTransceiver(of: .video, init: both)
            onRemoteVideo?(transceiver(.video)?.receiver.track as? RTCVideoTrack)
        }
        let mandatory = iceRestart ? [kRTCMediaConstraintsIceRestart: kRTCMediaConstraintsValueTrue] : nil
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        connection.offer(for: constraints) { [weak self] offer, error in
            self?.setLocal(offer, error, done)
        }
    }

    func makeAnswer(preferring use: String?, done: @escaping (Result<SessionDescription, Error>) -> Void) {
        // The call's codec first in the answer: what the caller sends (chat/codecChoice.js)
        if let use, let video = transceiver(.video) {
            let codecs = media.factory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
            let first = "video/\(use)".lowercased()
            video.codecPreferences = codecs.filter { $0.mimeType.lowercased() == first } + codecs.filter { $0.mimeType.lowercased() != first }
        }
        connection.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] answer, error in
            self?.setLocal(answer, error, done)
        }
    }

    private func setLocal(_ made: RTCSessionDescription?, _ error: Error?, _ done: @escaping (Result<SessionDescription, Error>) -> Void) {
        guard let made, error == nil else {
            return DispatchQueue.main.async { done(.failure(error ?? LinkError.failed("no description"))) }
        }
        let description = RTCSessionDescription(type: made.type, sdp: SenderTuning.local(made.sdp))
        connection.setLocalDescription(description) { [weak self] error in
            DispatchQueue.main.async {
                if let error { return done(.failure(error)) }
                self?.tuneSenders()
                done(.success(WebRTCLink.wire(description)))
            }
        }
    }

    func addCandidate(_ candidate: IceCandidate) {
        let made = RTCIceCandidate(sdp: candidate.candidate, sdpMLineIndex: Int32(candidate.sdpMLineIndex ?? 0), sdpMid: candidate.sdpMid)
        connection.add(made) { _ in }
    }

    // MARK: - Media on the senders

    func sendAudio(_ on: Bool) {
        guard let sender = transceiver(.audio)?.sender else { return }
        if on, sender.track == nil { sender.track = media.audioTrack }
        // Muted: the track stays on its sender and sends silence, so unmuting is instant
        media.audioTrack.isEnabled = on
    }

    func sendVideo(_ what: VideoSending) {
        guard let sender = transceiver(.video)?.sender else { return }
        switch what {
        case .camera:
            media.setCamera(true)
            sender.track = media.cameraTrack
        case .screen:
            sender.track = media.screenTrack
            media.setCamera(false)
        case .none:
            sender.track = nil
            media.setCamera(false)
        }
    }

    func setRelayOnly(_ relayOnly: Bool) {
        let configuration = connection.configuration
        configuration.iceTransportPolicy = relayOnly ? .relay : .all
        _ = connection.setConfiguration(configuration)
    }

    func setServers(_ servers: [IceServer]) {
        let configuration = connection.configuration
        configuration.iceServers = WebRTCLink.servers(servers)
        _ = connection.setConfiguration(configuration)
    }

    private static func servers(_ list: [IceServer]) -> [RTCIceServer] {
        list.map { RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential) }
    }

    func restartIce() {
        connection.restartIce()
    }

    func sendPointer(_ text: String) {
        guard let pointer, pointer.readyState == .open else { return }
        _ = pointer.sendData(RTCDataBuffer(data: Data(text.utf8), isBinary: false))
    }

    func sendData(_ text: String) {
        guard let data, data.readyState == .open, text.utf8.count <= AIChannelMessage.maxBytes else { return }
        _ = data.sendData(RTCDataBuffer(data: Data(text.utf8), isBinary: false))
    }

    /// The other side's video watchdog: a lower or a raised picture through the sender's encoding. A
    /// key frame cannot be asked of the encoder through the library's Objective-C interface: ignored.
    func videoRequest(_ step: String) {
        guard step == "lower" || step == "raise" else { return }
        lowered = step == "lower"
        tuneSenders()
    }

    func relayCap(_ relayed: Bool) {
        self.relayed = relayed
        tuneSenders()
    }

    /// The senders' parameters, after every description and every change of the cap: the voice's
    /// encoding at a high priority; the picture's at a low one, degrading balanced (libwebrtc's own
    /// default for a camera is to keep the frame rate), with no minimum bitrate and the cap from both
    /// (VideoCap): the path through a relay, the other side's lower step.
    private func tuneSenders() {
        if let audio = transceiver(.audio)?.sender {
            let parameters = audio.parameters
            for encoding in parameters.encodings {
                encoding.bitratePriority = SenderTuning.audioBitratePriority
                encoding.networkPriority = .high
            }
            audio.parameters = parameters
        }
        guard let video = transceiver(.video)?.sender else { return }
        let parameters = video.parameters
        parameters.degradationPreference = NSNumber(value: RTCDegradationPreference.balanced.rawValue)
        let cap = VideoCap.bps(relayed: relayed, lowered: lowered)
        for encoding in parameters.encodings {
            encoding.bitratePriority = SenderTuning.videoBitratePriority
            encoding.networkPriority = .low
            encoding.minBitrateBps = nil
            encoding.scaleResolutionDownBy = lowered ? NSNumber(value: 2) : nil
            encoding.maxBitrateBps = cap.map { NSNumber(value: $0) }
        }
        video.parameters = parameters
    }

    func readStats(_ done: @escaping (LinkStats) -> Void) {
        connection.statistics { report in
            let stats = report.statistics
            var out = LinkStats()
            for stat in stats.values {
                let kind = stat.values["candidateType"] as? String
                if stat.type == "local-candidate", let kind { out.localKinds.append(kind == "relay" ? "relay" : kind) }
                if stat.type == "remote-candidate", let kind { out.remoteKinds.append(kind) }
                if stat.type == "transport", let pairId = stat.values["selectedCandidatePairId"] as? String,
                   let pair = stats[pairId], let localId = pair.values["localCandidateId"] as? String,
                   let local = stats[localId] {
                    out.relayed = (local.values["candidateType"] as? String) == "relay"
                }
                if let voice = VoiceStat(id: stat.id, type: stat.type, values: stat.values) { out.voices.append(voice) }
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    func close() {
        pointer?.close()
        data?.close()
        connection.close()
    }
}

extension WebRTCLink: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let state: LinkState
        switch newState {
        case .new: state = .new
        case .checking: state = .checking
        case .connected: state = .connected
        case .completed: state = .completed
        case .disconnected: state = .disconnected
        case .failed: state = .failed
        default: state = .closed
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.link(self, changed: state)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let made = IceCandidate(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.link(self, generated: made)
        }
    }
}

extension WebRTCLink: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        guard dataChannel === data, dataChannel.readyState == .open else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.linkDataOpened(self)
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let onData = dataChannel === data
        // The call's data channel within the other device's budget before anything else, here on
        // WebRTC's thread: what is past it never reaches the main queue (the pointer's has its own rules)
        if onData, !dataBudget.take(now: Date().timeIntervalSince1970 * 1000) { return }
        guard !buffer.isBinary, buffer.data.count <= AIChannelMessage.maxBytes,
              let text = String(data: buffer.data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if onData {
                self.delegate?.link(self, data: text)
            } else {
                self.delegate?.link(self, pointer: text)
            }
        }
    }
}
