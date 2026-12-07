import Foundation
import CoreImage
import CoreVideo
import ImageIO
import EnigmaLSBroadcast

/// The app's end of the screen share (app-shell-calls.md 9.3): while a call runs it listens on the App
/// Group's socket; the app's broadcast extension (EnigmaLSBroadcast's base), started from the call screen's
/// picker, connects and sends the phone's screen as JPEG frames. A connection starts the share in the
/// engine (`startScreenShare`), each frame becomes a pixel buffer for the call's screen source
/// (`screenFrame`), and the connection's end stops it. Stop sharing in the call screen, or the call's
/// end, lets the broadcast go, and the extension ends it with the reason.
public final class ScreenShareReceiver {
    /// The App Group of both targets: the configuration's, else Info.plist `EnigmaLSAppGroup` (the
    /// entitlements name the same group)
    static var appGroup: String? {
        EnigmaLS.configuration?.ids.appGroup ?? Bundle.main.object(forInfoDictionaryKey: BroadcastSocket.appGroupKey) as? String
    }

    private var server: BroadcastServer?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    /// Whether a broadcast is connected now (main thread)
    public private(set) var connected = false

    public init() {}

    /// Listens while a call runs (idempotent); false without the App Group (an unsigned build).
    @discardableResult
    public func listen(engine: CallScreenEngine) -> Bool {
        if server != nil { return true }
        guard let path = BroadcastSocket.path(appGroup: ScreenShareReceiver.appGroup) else { return false }
        let server = BroadcastServer(path: path)
        server.onConnection = { [weak self, weak engine] on in
            DispatchQueue.main.async {
                self?.connected = on
                if on {
                    engine?.startScreenShare()
                } else {
                    engine?.stopScreenShare()
                }
            }
        }
        server.onFrame = { [weak self, weak engine] frame in
            guard let self, let engine, let buffer = self.pixelBuffer(of: frame) else { return }
            let orientation = CGImagePropertyOrientation(rawValue: frame.header.orientation) ?? .up
            engine.screenFrame(buffer, orientation: orientation, timestampNs: Int64(clamping: frame.header.timestampNs))
        }
        guard server.start() else { return false }
        self.server = server
        return true
    }

    /// Stop sharing (the call screen's button, or the engine left the share): the extension ends the
    /// broadcast; the engine is told by the connection's end.
    public func stopSharing() {
        server?.disconnect(.byPerson)
    }

    /// The call ended: the broadcast goes and nothing listens any more.
    public func end() {
        server?.stop(.callEnded)
        server = nil
        pool = nil
        poolSize = .zero
        connected = false
    }

    /// The JPEG as a pixel buffer (BGRA, from a pool of the frame's size), on the server's queue; nil
    /// for a picture that does not decode or does not match its header.
    private func pixelBuffer(of frame: BroadcastFrame) -> CVPixelBuffer? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(frame.jpeg as CFData, options),
              CGImageSourceGetType(source).map({ ($0 as String) == "public.jpeg" }) == true,
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              image.width == Int(frame.header.width), image.height == Int(frame.header.height) else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        if pool == nil || poolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: image.width,
                kCVPixelBufferHeightKey as String: image.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created)
            pool = created
            poolSize = size
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        context.render(CIImage(cgImage: image), to: buffer)
        return buffer
    }
}
