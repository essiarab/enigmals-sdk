import UIKit
import CoreVideo
import ImageIO
import EnigmaLSCore

/// The engine as the native call screen drives it: call protocol 2's interface (section 6:
/// EnigmaLSCore's `CallEngine`, its state and its commands) and what the screen hands the engine
/// besides: a call-back from the phone's Recents, the shared screen's frames, and the views that show
/// the pictures. The kit's engine conforms to it and hands itself to the app's screens
/// (`EnigmaLSScreens.attach(engine:)`, the configuration's `screens`); a debug build's screen may run
/// on a fake engine instead.
///
/// Every member is called on the main thread, except `screenFrame`.
public protocol CallScreenEngine: CallEngine {
    /// A call-back from the phone's Recents (an `INStartCallIntent`'s handle): the session is asked
    /// with the handle and the call goes out as any (app-shell-calls.md 6, step 4).
    func callBack(handle: String, media: CallMedia, done: @escaping (CallBackOutcome) -> Void)

    /// One frame of the shared screen from the broadcast extension, upright as `orientation` says.
    /// Called on the screen share's own queue, never the main thread, between `startScreenShare` and
    /// `stopScreenShare`.
    func screenFrame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestampNs: Int64)

    /// The view that shows this side's camera (`.local`) or the other side's picture (`.remote`), nil
    /// while there is none. `fill`: cropped to fill the view (a camera); else shown whole (a shared
    /// screen). The same view each time: the screen moves it between its layouts.
    func videoView(_ slot: CallVideoSlot, fill: Bool) -> UIView?

    /// The other side's picture's size as it arrives (`RTCVideoViewDelegate`), nil while unknown:
    /// where a shared screen sits in the view, for the pointer.
    var remoteVideoSize: CGSize? { get }
}

public enum CallVideoSlot {
    case local, remote
}

/// What came of a call-back from the phone's Recents.
public enum CallBackOutcome: Equatable {
    case started
    /// A "Call me" guest, a blocked contact, a handle of another phone: no call
    case cannotCallBack
    /// Offline, the setting off, an old app: the call could not be placed
    case failed
}

/// The screens the kit shows a call in (the configuration's `screens`): EnigmaLSCallScreen's
/// `DefaultCallScreen`, or the app's own. Called on the main thread.
public protocol EnigmaLSScreens: AnyObject {
    /// The kit's engine, once it runs (at launch): the screens observe it from now on, beside the
    /// kit's own observer, which keeps being called first.
    func attach(engine: CallScreenEngine)
    /// The host asks for the running call's screen, full screen (its "Call on this phone" bar).
    func show()
}
