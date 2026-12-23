import Foundation

/// Where the small tile of a call is (CallViewController, CallWindow), pure Foundation so that it is
/// tested on Linux beside the screen's model. The tile's window is only as large as the tile, so every
/// touch beside it is the app's own, whatever iOS version asks the windows for a touch: the app can be
/// used during a call. The person drags it over the app: let go, it goes to the nearer side and stays
/// at the height it was dropped at, clear of the bars and above the keyboard.
///
/// All frames are in the scene's coordinates.
public struct TilePlace: Equatable {
    /// The scene and what the tile keeps clear of on each side (the safe area; the keyboard below).
    public struct Area: Equatable {
        public let bounds: CGRect
        public let top: CGFloat
        public let left: CGFloat
        public let bottom: CGFloat
        public let right: CGFloat

        /// `keyboard`: the height the keyboard covers from the bottom edge (the safe area is under it).
        public init(bounds: CGRect, top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0, keyboard: CGFloat = 0) {
            self.bounds = bounds
            self.top = top
            self.left = left
            self.bottom = max(bottom, keyboard)
            self.right = right
        }

        /// How much of the bottom a keyboard at `frame` covers: none while it is away, or floats over the page.
        public static func keyboard(_ frame: CGRect, in bounds: CGRect) -> CGFloat {
            guard frame.maxY >= bounds.maxY, frame.minY < bounds.maxY else { return 0 }
            return bounds.maxY - frame.minY
        }
    }

    private static let margin: CGFloat = 12
    /// Where it starts: under the header most apps have at the top, so that the header's buttons stay free.
    private static let start: CGFloat = 0.1

    /// The side it is on; and how far down the free height it is, 0 at the top to 1 at the bottom (so
    /// that it keeps its place as the phone turns or the keyboard comes).
    public private(set) var right = true
    public private(set) var down = TilePlace.start

    public init() {}

    /// A picture (upright) while the other side's shows, else a pill with the name and the clock.
    public static func size(picture: Bool) -> CGSize {
        picture ? CGSize(width: 112, height: 160) : CGSize(width: 168, height: 64)
    }

    /// The places the tile's top left corner may take. An area too small for the tile leaves one: its top left.
    private static func free(_ size: CGSize, in area: Area) -> CGRect {
        let minX = area.bounds.minX + area.left + margin
        let minY = area.bounds.minY + area.top + margin
        let maxX = max(minX, area.bounds.maxX - area.right - margin - size.width)
        let maxY = max(minY, area.bounds.maxY - area.bottom - margin - size.height)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The tile's frame at rest.
    public func frame(size: CGSize, in area: Area) -> CGRect {
        let free = TilePlace.free(size, in: area)
        return CGRect(x: right ? free.maxX : free.minX, y: free.minY + down * free.height, width: size.width, height: size.height)
    }

    /// Under the finger: anywhere it stays whole.
    public static func dragged(_ frame: CGRect, x: CGFloat, y: CGFloat, in area: Area) -> CGRect {
        let free = free(frame.size, in: area)
        return CGRect(x: min(max(frame.minX + x, free.minX), free.maxX), y: min(max(frame.minY + y, free.minY), free.maxY),
                      width: frame.width, height: frame.height)
    }

    /// Let go there: the nearer side, at that height.
    public mutating func drop(_ frame: CGRect, in area: Area) {
        let free = TilePlace.free(frame.size, in: area)
        right = frame.minX >= free.midX
        down = free.height > 0 ? min(max((frame.minY - free.minY) / free.height, 0), 1) : 0
    }

    /// VoiceOver's "Move to another corner": round the four, clockwise.
    public mutating func nextCorner() {
        let low = down >= 0.5
        (right, down) = right ? (!low, 1) : (low ? (false, 0) : (true, 0))
    }
}

/// A finger that pulls the call screen down makes the call small (CallViewController), as the button
/// does: far enough, or fast enough; more down than across.
public enum SwipeDown {
    /// How far the screen follows the finger: only down.
    public static func offset(y: CGFloat) -> CGFloat { max(0, y) }

    /// Whether the call goes small as the finger lifts: `x` and `y` moved, `speed` down in points a
    /// second, on a screen of `height`.
    public static func minimises(x: CGFloat, y: CGFloat, speed: CGFloat, height: CGFloat) -> Bool {
        guard y > abs(x), speed >= 0 else { return false }
        return y >= height / 5 || (y >= 40 && speed >= 800)
    }
}
