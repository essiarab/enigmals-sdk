import Foundation
import EnigmaLSCore

/// A text of the call screen: a key of the app's `Calls.strings` (ios/App/App/<lang>.lproj), with the
/// other person's name where the text names them (`%@`); or a host's own plain text (`literal`: a
/// standing notice's), shown as it is.
public struct CallText: Equatable {
    public let key: String
    public let name: String?
    public let literal: String?

    public init(_ key: String, name: String? = nil) {
        self.key = key
        self.name = name
        literal = nil
    }

    /// A host's text, shown as plain text and never looked up.
    public init(literal: String) {
        key = ""
        name = nil
        self.literal = literal
    }
}

/// What the native call screen shows for a state of the engine (EnigmaLSCore's `CallState`): pure
/// Foundation, so that it is checked on Linux beside the engine's core. The view (CallViewController)
/// only lays it out.
public enum CallScreenModel {
    /// The line under the name: the phase while the call is not live, else nil (the clock shows)
    public static func status(_ state: CallState) -> CallText? {
        let name = state.peer?.name ?? ""
        switch state.phase {
        case .outgoingOpening, .connecting: return CallText("status.connecting", name: name)
        case .outgoingRinging: return CallText("status.ringing", name: name)
        case .reconnecting: return CallText("status.reconnecting")
        case .idle, .incomingRinging, .inCall, .ended: return nil
        }
    }

    /// The notices of the engine (each MUST show while it holds) and the screen's own lines about the
    /// other side, most important first.
    public static func notices(_ state: CallState) -> [CallText] {
        let name = state.peer?.name ?? ""
        var texts: [CallText] = []
        // The inactivity prompt has its own banner with its button (inactivitySeconds)
        for notice in state.notices {
            switch notice {
            case .standing(_, let code, let text):
                // The protocol's one code in the kit's words; any other as its host's text
                if code == StandingNotices.assistant {
                    texts.append(CallText("notice.assistantOn"))
                    texts.append(CallText("notice.assistantDetail", name: name))
                } else if let text {
                    texts.append(CallText(literal: text))
                }
            case .captionsOn:
                // On the devices (on-device-ai.md 6.1): who reads them, made where, nothing kept
                if state.captions.onDevice {
                    if state.captions.shown { texts.append(CallText("ai.captionsOnDevice")) }
                    if state.captions.othersShowing { texts.append(CallText("ai.captionsReadBy", name: name)) }
                } else {
                    texts.append(CallText("notice.captionsOn"))
                }
            case .transcriptKept(let mine, let theirs):
                // The standing mark while a transcript is kept (6.2)
                if mine { texts.append(CallText("ai.transcriptKeptMine")) }
                if theirs { texts.append(CallText("ai.transcriptKeptTheirs", name: name)) }
            case .relayWarning: texts.append(CallText("notice.relayWarning"))
            case .peerAway: texts.append(CallText("notice.peerAway", name: name))
            case .peerOnHold: texts.append(CallText("notice.peerOnHold", name: name))
            case .inactivity: break
            }
        }
        if let meeting = state.meeting, meeting.waitingForPage {
            texts.append(CallText("meeting.waiting", name: addedBy(meeting, peer: state.peer)))
        }
        guard state.phase == .inCall else { return texts }
        if state.audioOnly {
            texts.append(CallText(state.audioOnlyAuto ? "notice.audioOnlyAuto" : "notice.audioOnly"))
        }
        if state.captions.shown, let status = state.captions.peerStatus {
            texts.append(peerCaptionsOff(state, status: status))
        }
        if state.captions.shown, state.captions.translationOff {
            texts.append(CallText("ai.translationOff"))
        }
        if !state.peerMedia.mic && !state.peerMedia.hold && !state.notices.contains(.peerOnHold) {
            texts.append(CallText("notice.peerMuted", name: name))
        }
        return texts
    }

    /// Why the other person's speech has no captions here: they refused them, this phone cannot
    /// recognise their language (named in the app's language), it is too warm, or it cannot at all;
    /// without the device's AI, the old line.
    static func peerCaptionsOff(_ state: CallState, status: CaptionPeerStatus,
                                languageName: (String) -> String = languageName) -> CallText {
        let name = state.peer?.name ?? ""
        if status == .refused { return CallText("ai.captionsRefusedBy", name: name) }
        guard state.captions.onDevice, status == .unsupported else { return CallText("notice.peerCaptionsOff", name: name) }
        switch state.captions.peerOffReason {
        case "language":
            return CallText("ai.captionsOffLanguage", name: state.captions.peerLanguage.map(languageName) ?? name)
        case "thermal": return CallText("ai.captionsStoppedHeat")
        default: return CallText("ai.captionsOffDevice")
        }
    }

    /// A language's name in the app's language (`fi`: "Finnish", "suomi"...).
    static func languageName(_ code: String) -> String {
        let language = Locale.preferredLanguages.first ?? "en"
        return Locale(identifier: language).localizedString(forLanguageCode: code) ?? code
    }

    /// The other person keeps a transcript and this one has not answered: the question, with Allow and
    /// Don't allow (6.2). It never blocks the call's controls and has no time limit.
    public static func transcriptQuestion(_ state: CallState) -> CallText? {
        guard state.transcript.asked, onScreen(state.phase), state.phase != .ended else { return nil }
        return CallText("ai.transcriptAsk", name: state.peer?.name ?? "")
    }

    /// More's switches of the device's AI while the call runs: keep a transcript (with the kit's AI),
    /// and refuse captions of one's own voice (always: it binds the other device).
    public static func keepTranscriptOffered(_ state: CallState) -> Bool {
        state.transcript.available && state.phase == .inCall
    }

    /// This person's answer to the other's transcript, once given, while they keep it: More's switch
    /// that takes it back or gives it again (the owner's answer 7; withdrawing is as easy as giving).
    /// nil: no switch (not asked, or not answered yet: the question shows).
    public static func answerSwitch(_ state: CallState) -> Bool? {
        guard state.transcript.peerKeeps, state.phase == .inCall || state.phase == .reconnecting else { return nil }
        return state.transcript.myAnswer
    }

    /// Captions are made on this device and may be wrong: the panel says so (on-device-ai.md 14).
    public static func captionsFootnote(_ state: CallState) -> CallText? {
        state.captions.shown && state.captions.onDevice ? CallText("ai.machineMade") : nil
    }

    /// Who added someone to the call, by name: the meeting's `addedBy` (call-protocol.md section 6),
    /// the other person or another of the meeting's people; the other person when the engine does not
    /// say (a meeting learnt from the lock) or names nobody the screen knows.
    public static func addedBy(_ meeting: MeetingState, peer: CallPeer?) -> String {
        let other = peer?.name ?? ""
        guard let id = meeting.addedBy, id != peer?.id else { return other }
        let named = meeting.people.first { $0["userId"]?.string == id }?["name"]?.string
        return named.flatMap { $0.isEmpty ? nil : $0 } ?? other
    }

    /// This side points on the other side's shared screen: the pointing notice shows, with Stop
    /// pointing (the engine's `stopPointer`).
    public static func pointing(_ state: CallState) -> Bool {
        !state.pointer.asked && state.pointer.allowed && state.peerMedia.screen
    }

    /// Flip camera shows (at the top, across from Minimise) while this side's camera sends.
    public static func flipShown(_ state: CallState) -> Bool {
        cameraSends(state) && !state.screen && state.phase != .ended
    }

    /// The sound's button, in the row in every call: with a headset or a car there a tap opens the
    /// system's list of outputs; without one it turns the speaker on and off.
    public static func routeChooser(_ state: CallState) -> Bool {
        state.routes.contains(.bluetooth) || state.routes.contains(.wired)
    }

    /// The sign on the sound's button (an SF Symbol): a headset's while the sound goes to one.
    public static func routeSymbol(_ route: AudioRoute) -> String {
        switch route {
        case .bluetooth, .wired: return "headphones"
        case .earpiece, .speaker: return "speaker.wave.2.fill"
        }
    }

    /// The camera's button shows on: this side's camera sends its picture. In voice only it shows off
    /// (no picture goes) and a tap turns the video back on for both sides (CallCore.setCamera).
    public static func cameraSends(_ state: CallState) -> Bool {
        state.camera && !state.audioOnly
    }

    /// A tap on the small picture swaps the two: both pictures show and nobody points.
    public static func canSwap(_ state: CallState) -> Bool {
        let theirPicture = (state.peerMedia.camera || state.peerMedia.screen) && !state.audioOnly
        let myCamera = state.camera && !state.screen && !state.audioOnly
        return theirPicture && myCamera && !pointing(state)
    }

    /// Whether the other side's picture covers its place (its edges cut off) rather than showing whole.
    /// In the big place it shows whole (letterboxed), as the web's big picture (`object-fit: contain`)
    /// and Android's (`SCALE_ASPECT_FIT`): a picture of another shape than the screen, an upright phone
    /// on a turned iPhone or a wide laptop on an upright one, is never cropped nor blown up to cover
    /// it. A small place (the tile, the small box while swapped) is covered; a shared screen never is.
    public static func remoteFills(_ state: CallState, bigPlace: Bool) -> Bool {
        !bigPlace && !state.peerMedia.screen
    }

    /// The path's mark next to the other person's name, while the call runs and its path was read: a
    /// relayed path (a tortoise) or a direct one (a bolt); none while it connects or is not known. It
    /// changes as the call moves to a direct path. Its words: the button's label, the sheet's title
    /// and body (never the colour alone).
    public enum PathBadge: Equatable {
        case relayed, direct

        public var label: CallText { CallText(self == .relayed ? "path.relayLabel" : "path.directLabel") }
        public var title: CallText { CallText(self == .relayed ? "path.relayTitle" : "path.directTitle") }
        public var body: CallText { CallText(self == .relayed ? "path.relayBody" : "path.directBody") }
        /// The button's hint (what a tap does) and the sheet's Close.
        public static let hint = CallText("path.hint")
        public static let close = CallText("path.close")
    }

    public static func pathBadge(_ state: CallState) -> PathBadge? {
        guard state.phase == .inCall, state.pathKnown else { return nil }
        return state.relayed ? .relayed : .direct
    }

    /// The path's explanation says that the call is encrypted and its connection checked: only while it is
    /// (docs/design/e2ee.md 4.1.2), and never of a meeting, which is more people than the one checked.
    public static func safe(_ state: CallState) -> CallText? {
        guard state.phase == .inCall, state.meeting == nil, state.security == .verified else { return nil }
        return CallText("path.safe")
    }

    /// The other person's microphone is off: a crossed-out microphone after their name.
    public static func peerMuted(_ state: CallState) -> Bool {
        (state.phase == .inCall || state.phase == .reconnecting) && !state.peerMedia.mic && !state.peerMedia.hold
    }

    /// The name, the clock and the buttons may go after a while without a touch (ControlsAutoHide):
    /// the call runs with the other side's picture on the screen (not paused), and neither "Are you
    /// still there?" nor this side's pointing (its taps go to the other side) shows.
    public static func controlsMayHide(_ state: CallState) -> Bool {
        let theirPicture = (state.peerMedia.camera || state.peerMedia.screen) && !state.audioOnly && !state.peerMedia.hold
        let pointsThere = state.pointer.allowed && state.peerMedia.screen
        return state.phase == .inCall && theirPicture && inactivitySeconds(state) == nil && !pointsThere
    }

    /// The corner (0 or 1 across and down, a place on the screen) nearest to the small picture's
    /// centre once dragged, in the free area [minX, maxX] x [minY, maxY] its centre may take.
    public static func previewCorner(center: (x: Double, y: Double), minX: Double, maxX: Double, minY: Double, maxY: Double) -> (x: Double, y: Double) {
        (center.x > (minX + maxX) / 2 ? 1 : 0, maxY > minY && center.y > (minY + maxY) / 2 ? 1 : 0)
    }

    /// The seconds left of the inactivity prompt, while it shows.
    public static func inactivitySeconds(_ state: CallState) -> Int? {
        for case .inactivity(let seconds) in state.notices { return max(0, seconds) }
        return nil
    }

    /// "Are you still there?" just came: the call shows large, also when it was made small.
    public static func asksNow(_ before: CallState, _ state: CallState) -> Bool {
        inactivitySeconds(state) != nil && inactivitySeconds(before) == nil
    }

    /// The captions over the call: the last two lines of each side, in the order they were said;
    /// the other side's in translation where this person reads them translated. Nothing while the
    /// captions are not shown on this side.
    public static func captionLines(_ state: CallState, perSide: Int = 2) -> [CaptionLine] {
        guard state.captions.shown else { return [] }
        let lines = state.captions.lines
        var mine = 0
        var theirs = 0
        var kept: [CaptionLine] = []
        for line in lines.reversed() {
            if line.mine {
                guard mine < perSide else { continue }
                mine += 1
            } else {
                guard theirs < perSide else { continue }
                theirs += 1
            }
            var shown = line
            if !line.mine, state.captions.translation, let translation = line.translation, !translation.isEmpty {
                shown.text = translation
            }
            kept.append(shown)
            if mine == perSide && theirs == perSide { break }
        }
        return kept.reversed()
    }

    /// What the screen says as a call ends, or nil for an end it lets go quietly (moved to another
    /// window or device, answered elsewhere, cancelled, left).
    public static func endText(_ state: CallState) -> CallText? {
        // Stopped because its connection led to nobody of the other person's
        if state.security == .refused, state.endReason == .connectFailed { return CallText("ended.unsafe") }
        return endText(state.endReason, peerName: state.peer?.name)
    }

    static func endText(_ reason: EndReason?, peerName: String?) -> CallText? {
        let name = peerName ?? ""
        switch reason ?? .hangUp {
        case .moved, .cancelled, .answeredElsewhere, .left: return nil
        case .declined: return CallText("ended.declined")
        case .noAnswer: return CallText("ended.noAnswer")
        case .busy: return CallText("ended.busy")
        case .refused: return CallText("ended.refused")
        case .inactive: return CallText("ended.inactive")
        case .relayLimit: return CallText("ended.relayLimit")
        case .connectionLost: return CallText("ended.connectionLost")
        case .noPath: return CallText("ended.noPath")
        case .connectFailed: return CallText("ended.connectFailed", name: name)
        case .mediaFailed: return CallText("ended.mediaFailed", name: name)
        case .hangUp, .hungUp, .noMedia: return CallText("ended.hangUp")
        }
    }

    /// Whether a phase is one the screen shows: placed, being joined or running. A ring is CallKit's
    /// own screen.
    public static func onScreen(_ phase: CallPhase) -> Bool {
        switch phase {
        case .outgoingOpening, .outgoingRinging, .connecting, .inCall, .reconnecting: return true
        case .idle, .incomingRinging, .ended: return false
        }
    }

    /// When the call was answered (`since`, ms since 1970), as a date for the clock.
    public static func answered(_ state: CallState) -> Date? {
        state.since.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    /// Whether the picture of this side or the other is on: the screen then keeps the phone awake.
    public static func showsPicture(_ state: CallState) -> Bool {
        guard onScreen(state.phase) else { return false }
        return state.camera || state.screen || ((state.peerMedia.camera || state.peerMedia.screen) && !state.audioOnly)
    }

    /// The proximity sensor: on for a call at the ear, with the full screen showing; while a picture shows
    /// only where the person chose the ear (the phone is looked at otherwise).
    public static func proximity(_ state: CallState, fullScreen: Bool) -> Bool {
        fullScreen && onScreen(state.phase) && state.route == .earpiece && (state.earChosen || !showsPicture(state))
    }

    /// The call's clock, `m:ss` or `h:mm:ss`, in the digits of the app's language (Arabic's own).
    public static func clock(seconds: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.usesGroupingSeparator = false
        func two(_ value: Int) -> String {
            formatter.minimumIntegerDigits = 2
            return formatter.string(from: NSNumber(value: value)) ?? String(value)
        }
        func one(_ value: Int) -> String {
            formatter.minimumIntegerDigits = 1
            return formatter.string(from: NSNumber(value: value)) ?? String(value)
        }
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        return hours > 0 ? "\(one(hours)):\(two(minutes)):\(two(rest))" : "\(one(minutes)):\(two(rest))"
    }

    /// A finger on the other side's shared screen as the pointer's place: 0…1 across the picture as it
    /// is shown whole (fitted, not cropped) in the view, rounded to 1/10,000 (call-protocol.md 5);
    /// nil outside the picture.
    public static func pointerPlace(touch: CGPoint, view: CGSize, video: CGSize?) -> CGPoint? {
        guard view.width > 0, view.height > 0 else { return nil }
        let shown = fitted(video, in: view)
        guard (shown.minX...shown.maxX).contains(touch.x), (shown.minY...shown.maxY).contains(touch.y) else { return nil }
        func round4(_ value: CGFloat) -> CGFloat { (min(1, max(0, value)) * 10_000).rounded() / 10_000 }
        return CGPoint(x: round4((touch.x - shown.minX) / shown.width), y: round4((touch.y - shown.minY) / shown.height))
    }

    /// The pointer's place back in the view (to draw this side's own dot where the finger is).
    public static func pointerSpot(_ place: CGPoint, view: CGSize, video: CGSize?) -> CGPoint {
        let shown = fitted(video, in: view)
        return CGPoint(x: shown.minX + place.x * shown.width, y: shown.minY + place.y * shown.height)
    }

    /// Where a picture of this size shows whole (fitted) in a view of that size; the whole view while
    /// its size is unknown.
    static func fitted(_ video: CGSize?, in view: CGSize) -> CGRect {
        guard let video, video.width > 0, video.height > 0, view.width > 0, view.height > 0 else {
            return CGRect(origin: .zero, size: view)
        }
        let scale = min(view.width / video.width, view.height / video.height)
        let size = CGSize(width: video.width * scale, height: video.height * scale)
        return CGRect(x: (view.width - size.width) / 2, y: (view.height - size.height) / 2, width: size.width, height: size.height)
    }
}
