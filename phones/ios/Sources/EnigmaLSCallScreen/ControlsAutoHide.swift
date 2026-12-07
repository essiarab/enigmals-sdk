import Foundation

/// When the call screen's controls show (CallViewController), pure Foundation so that it is tested
/// on Linux beside the screen's model, as WhatsApp's (owner, 2026-12-02: "they should appear only
/// when i touch the screen"): during a video call the name, the clock, Minimise and the buttons go
/// after `hideAfter` seconds without a touch and the other side's picture fills the screen; a tap on
/// the picture brings them back (and starts the wait again); they only ever go by themselves (owner,
/// 2026-12-02: a tap that sent them away read as a tap that did nothing).
/// They stay while anything holds them (`mayHide` false): no picture of the other side, the call not
/// running, More's menu, a sheet over the screen or the path's explanation, VoiceOver or Switch
/// Control, the tile.
///
/// Times are the caller's clock in seconds (CACurrentMediaTime on the phone, made up in tests).
public struct ControlsAutoHide {
    /// WhatsApp's wait, about four seconds.
    public static let defaultWait: TimeInterval = 4

    /// The controls show.
    public private(set) var shown = true
    /// When they go unless touched before; nil while they stay.
    public private(set) var hideAt: TimeInterval?

    private var mayHide = false
    private let hideAfter: TimeInterval

    public init(hideAfter: TimeInterval = ControlsAutoHide.defaultWait) {
        self.hideAfter = hideAfter
    }

    /// Whether they may go now (see `mayHide(callLets:menuOpen:covered:explaining:screenReader:fullScreen:)`);
    /// true when `shown` changed.
    @discardableResult
    public mutating func hold(_ mayHide: Bool, now: TimeInterval) -> Bool {
        guard mayHide != self.mayHide else { return false }
        self.mayHide = mayHide
        let was = shown
        shown = true
        hideAt = mayHide ? now + hideAfter : nil
        return !was
    }

    /// Brings them back for a while, or starts their wait again (a touch, a hint to read); true when `shown` changed.
    @discardableResult
    public mutating func show(now: TimeInterval) -> Bool {
        guard mayHide else { return false }
        let was = shown
        shown = true
        hideAt = now + hideAfter
        return !was
    }

    /// The wait is over: they go. True when `shown` changed.
    @discardableResult
    public mutating func due(now: TimeInterval) -> Bool {
        guard let at = hideAt, shown, now >= at else { return false }
        shown = false
        hideAt = nil
        return true
    }

    /// The controls may go: the call lets them (`CallScreenModel.controlsMayHide`) and nothing on the
    /// screen holds them: More's menu, a sheet presented over the screen (`covered`), the path's
    /// explanation open in the screen (`explaining`), VoiceOver or Switch Control (`screenReader`), the
    /// tile over the site (not `fullScreen`).
    public static func mayHide(callLets: Bool, menuOpen: Bool, covered: Bool, explaining: Bool, screenReader: Bool,
                               fullScreen: Bool) -> Bool {
        callLets && !menuOpen && !covered && !explaining && !screenReader && fullScreen
    }
}
