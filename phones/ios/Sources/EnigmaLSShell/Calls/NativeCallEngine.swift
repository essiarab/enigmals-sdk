import Foundation
import UIKit
import CoreVideo
import ImageIO
import EnigmaLSCore

/// The engine the call screens hold for the app's life (`CallScreenEngine`, attached once by
/// CallCenter): the current native call's core behind one object, so that the screen observes every call
/// through the same `onChange`. Between calls it keeps the last call's state (its end). Mute and
/// hang-up go through CallKit, which owns the call: the system's screen and the app's agree.
final class NativeCallEngine: CallScreenEngine {
    var onChange: ((CallState) -> Void)?
    var onEvent: ((CallEvent) -> Void)?
    /// CallCenter's own observers, called before the screen's.
    var changed: ((CallState) -> Void)?
    var event: ((CallEvent) -> Void)?
    /// Mute and hang-up asked of CallKit (CallCenter), which performs them on the core.
    var requestMute: ((Bool) -> Void)?
    var requestEnd: (() -> Void)?
    /// A call-back from Recents, placed by CallCenter.
    var placeCallBack: ((String, CallMedia, @escaping (CallBackOutcome) -> Void) -> Void)?

    private(set) var call: NativeCall?
    private var core: CallCore? { call?.core }

    /// The new call's core is the engine's from now on.
    func use(_ call: NativeCall) {
        self.call = call
        call.core.onChange = { [weak self, weak call] state in
            guard let self, call === self.call else { return }
            self.changed?(state)
            self.onChange?(state)
        }
        call.core.onEvent = { [weak self, weak call] event in
            guard let self, call === self.call else { return }
            self.event?(event)
            self.onEvent?(event)
        }
        changed?(call.core.state)
        onChange?(call.core.state)
    }

    var state: CallState { core?.state ?? CallState() }

    func start(peer: CallPeer, media: CallMedia, context: JSON?) { core?.start(peer: peer, media: media, context: context) }
    func answer() { core?.answer() }
    func decline() { requestEnd?() }
    func hangUp() { requestEnd?() }
    func setMic(_ on: Bool) { requestMute?(!on) }
    func setCamera(_ on: Bool) { core?.setCamera(on) }
    func flipCamera() { core?.flipCamera() }
    func setBlur(_ on: Bool) { core?.setBlur(on) }
    func startScreenShare() { core?.startScreenShare() }
    func stopScreenShare() { core?.stopScreenShare() }
    func setCaptions(_ on: Bool) { core?.setCaptions(on) }
    func setTranslation(_ on: Bool) { core?.setTranslation(on) }
    func keepTranscript(_ on: Bool) { core?.keepTranscript(on) }
    func answerTranscript(allow: Bool) { core?.answerTranscript(allow: allow) }
    func refuseCaptions(_ on: Bool) { core?.refuseCaptions(on) }
    func setAudioOnly(_ on: Bool) { core?.setAudioOnly(on) }
    func keepCall() { core?.keepCall() }
    func activity() { core?.activity() }
    func askPointer() { core?.askPointer() }
    func answerPointer(allow: Bool) { core?.answerPointer(allow: allow) }
    func stopPointer() { core?.stopPointer() }
    func point(x: Double, y: Double, tap: Bool) { core?.point(x: x, y: y, tap: tap) }
    func setRoute(_ route: AudioRoute) { core?.setRoute(route) }
    func addSomeone() { core?.addSomeone() }
    func open() { core?.open() }

    func callBack(handle: String, media: CallMedia, done: @escaping (CallBackOutcome) -> Void) {
        guard let placeCallBack else { return done(.failed) }
        placeCallBack(handle, media, done)
    }

    func screenFrame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestampNs: Int64) {
        WebRTCMedia.shared.screenFrame(pixelBuffer, orientation: orientation, timestampNs: timestampNs)
    }

    func videoView(_ slot: CallVideoSlot, fill: Bool) -> UIView? {
        WebRTCMedia.shared.videoView(slot, fill: fill)
    }

    var remoteVideoSize: CGSize? { WebRTCMedia.shared.remoteVideoSize }
}
