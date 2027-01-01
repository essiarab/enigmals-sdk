#if DEBUG
import UIKit
import CoreVideo
import ImageIO
import EnigmaLSCore
import EnigmaLSShell

/// The engine's interface with a script of state changes in place of a call (call-protocol.md 6: "a
/// fake engine for the screens"), so that the native call screen is built and looked at before the
/// iPhone engine lands. Debug builds only: launched with the configuration's `fakeCallArgument` (Xcode's scheme,
/// Arguments), the app plays an outgoing video call with Ana Fixture: ringing, answered, captions both
/// ways, the host's standing notices (the assistant's, and one in the host's words), her shared screen with the pointer allowed, the inactivity
/// prompt, and the end. Commands change the state as an engine would.
final class FakeCallEngine: CallScreenEngine {
    private(set) var state = CallState()
    var onChange: ((CallState) -> Void)?
    var onEvent: ((CallEvent) -> Void)?
    private(set) var remoteVideoSize: CGSize?
    private var timers: [Timer] = []
    private lazy var remote: UIView = FakeCallEngine.picture(UIColor(red: 0.18, green: 0.32, blue: 0.5, alpha: 1), "Ana")
    private lazy var local: UIView = FakeCallEngine.picture(UIColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1), "You")
    private(set) var framesSeen = 0

    /// The demo call, from the start.
    func playDemo() {
        start(peer: CallPeer(id: "emp_Ana-01", name: "Ana Fixture"), media: .video, context: nil)
    }

    func start(peer: CallPeer, media: CallMedia, context: JSON?) {
        timers.forEach { $0.invalidate() }
        timers = []
        remoteVideoSize = nil
        change { state in
            state = CallState()
            state.peer = peer
            state.media = media
            state.phase = .outgoingOpening
            state.camera = true
        }
        at(1) { $0.phase = .outgoingRinging }
        at(4) { state in
            state.phase = .inCall
            state.since = Date().timeIntervalSince1970 * 1000
            state.peerMedia.camera = true
        }
        at(7) { state in
            state.captions.shown = true
            state.notices.append(.captionsOn)
            state.captions.lines.append(CaptionLine(mine: false, from: peer.id, name: "Ana Fixture", text: "Hallo, können Sie mich hören?",
                                                    translation: "Hello, can you hear me?"))
        }
        at(9) { $0.captions.lines.append(CaptionLine(mine: true, name: "You", text: "Yes, very well, thank you.")) }
        at(11) { state in
            state.notices.append(.standing(from: peer.id, code: StandingNotices.assistant, text: nil))
            state.notices.append(.standing(from: peer.id, code: "supervisor", text: "A supervisor may listen to this call."))
        }
        at(14) { [weak self] state in
            state.peerMedia.screen = true
            self?.remoteVideoSize = CGSize(width: 1920, height: 1080)
        }
        for second in 0...10 {
            at(TimeInterval(20 + second)) { state in
                state.notices.removeAll { if case .inactivity = $0 { return true } else { return false } }
                state.notices.append(.inactivity(secondsLeft: 60 - second))
            }
        }
    }

    private func at(_ seconds: TimeInterval, _ apply: @escaping (inout CallState) -> Void) {
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.change(apply) }
        timers.append(timer)
    }

    private func change(_ apply: (inout CallState) -> Void) {
        apply(&state)
        onChange?(state)
    }

    private func end(_ reason: EndReason) {
        timers.forEach { $0.invalidate() }
        timers = []
        change { state in
            state.phase = .ended
            state.endReason = reason
        }
        onEvent?(.ended(reason))
    }

    func answer() { change { $0.phase = .connecting } }
    func decline() { end(.declined) }
    func hangUp() { end(.hangUp) }
    func setMic(_ on: Bool) { change { $0.mic = on } }
    // As the engine: the camera turned on in voice only brings the pictures back
    func setCamera(_ on: Bool) {
        change { state in
            state.camera = on
            if on {
                state.audioOnly = false
                state.audioOnlyAuto = false
            }
        }
    }
    func flipCamera() {}
    func setBlur(_ on: Bool) { change { $0.blur = on } }
    func startScreenShare() { change { $0.screen = true } }
    func stopScreenShare() { change { $0.screen = false } }
    func setCaptions(_ on: Bool) {
        change { state in
            state.captions.shown = on
            state.notices.removeAll { $0 == .captionsOn }
            if on || state.captions.othersShowing { state.notices.append(.captionsOn) }
        }
    }
    func setTranslation(_ on: Bool) { change { $0.captions.translation = on } }
    func setAudioOnly(_ on: Bool) {
        change { state in
            state.audioOnly = on
            state.audioOnlyAuto = false
        }
    }
    func keepCall() {
        timers.forEach { $0.invalidate() }
        timers = []
        change { state in state.notices.removeAll { if case .inactivity = $0 { return true } else { return false } } }
    }
    func askPointer() {
        change { $0.pointer.asked = true }
        at(2) { state in
            state.pointer.asked = false
            state.pointer.allowed = true
        }
    }
    func answerPointer(allow: Bool) {
        change { state in
            state.pointer.asked = false
            state.pointer.allowed = allow
        }
    }
    func point(x: Double, y: Double, tap: Bool) {}
    func setRoute(_ route: AudioRoute) {
        change { state in
            state.route = route
            state.earChosen = route == .earpiece
        }
    }
    func addSomeone() { end(.moved) }
    func open() { end(.moved) }

    func callBack(handle: String, media: CallMedia, done: @escaping (CallBackOutcome) -> Void) {
        done(.started)
        playDemo()
    }

    func screenFrame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestampNs: Int64) {
        framesSeen += 1
    }

    func videoView(_ slot: CallVideoSlot, fill: Bool) -> UIView? {
        slot == .remote ? remote : local
    }

    private static func picture(_ colour: UIColor, _ text: String) -> UIView {
        let view = UIView()
        view.backgroundColor = colour
        let label = UILabel()
        label.text = text
        label.textColor = UIColor(white: 1, alpha: 0.6)
        label.font = .systemFont(ofSize: 28, weight: .bold)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        return view
    }
}
#endif
