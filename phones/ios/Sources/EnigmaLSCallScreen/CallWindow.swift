import UIKit

/// The window a call shows in, over the app's own (DefaultCallScreen): the whole scene, or no larger
/// than the tile once the call was made small. A window over the whole scene takes every touch, also
/// where it shows nothing: a plain window's hit test answers with the window itself when its views let
/// a touch through, and the app under it never hears of it. A window of the tile's own size leaves the
/// rest of the screen to the app on every iOS version.
///
/// While it is small it never is the key window: the keyboard and the first responder stay the app's,
/// also after a tap or a drag on the tile.
final class CallWindow: UIWindow {
    /// The call is a tile over the app.
    private(set) var small = false
    /// A finger landed on the call, on the tile too: someone is there.
    var touched: (() -> Void)?

    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches, event.allTouches?.contains(where: { $0.phase == .began }) == true { touched?() }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { !small }

    /// The windows the app itself shows in this scene, the key one first.
    private var appWindows: [UIWindow] {
        let others = (windowScene?.windows ?? []).filter { $0 !== self && !$0.isHidden && $0.windowLevel == .normal }
        return others.filter(\.isKeyWindow) + others.filter { !$0.isKeyWindow }
    }

    /// Turns to the tile (the app has the keyboard again) or back to the whole scene (the app's keyboard goes).
    func turn(small next: Bool) {
        if !next { appWindows.forEach { $0.endEditing(true) } }
        guard next != small else { return }
        small = next
        // A window of a part of the scene keeps its size as the phone turns; the controller places it
        autoresizingMask = next ? [] : [.flexibleWidth, .flexibleHeight]
        if next { giveKeysBack() }
    }

    /// The app's window is the key window again: the page under the tile takes the keyboard.
    private func giveKeysBack() {
        guard let app = appWindows.first, !app.isKeyWindow else { return }
        app.makeKey()
    }

    /// The scene and what the tile keeps clear of: the bars around the app, and the keyboard, whose
    /// frame on the screen (`keyboard`) is nil while none shows.
    func area(keyboard: CGRect?) -> TilePlace.Area? {
        guard let scene = windowScene else { return nil }
        let bounds = scene.coordinateSpace.bounds
        // The app's window reaches the scene's edges: its safe area is the scene's. A small window's own is not
        let safe = appWindows.first?.safeAreaInsets ?? .zero
        let covered = keyboard.map { scene.coordinateSpace.convert($0, from: scene.screen.coordinateSpace) }
        return TilePlace.Area(bounds: bounds, top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right,
                              keyboard: covered.map { TilePlace.Area.keyboard($0, in: bounds) } ?? 0)
    }
}
