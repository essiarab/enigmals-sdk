import ReplayKit
import CoreImage
import CoreMedia
import ImageIO

/// The broadcast upload extension's body (app-shell-calls.md 9.3): the phone's screen, shared into a
/// native call. An app's extension is a subclass and nothing else
/// (`final class SampleHandler: BroadcastSampleHandler {}`), its Info.plist naming the App Group
/// (`EnigmaLSAppGroup`) and its `<lang>.lproj/Localizable.strings` the one sentence it may end with
/// (`broadcast.noCall`). The person starts it from the call
/// screen's picker (the system's own sheet and red sign: Apple's consent); it captures the whole
/// phone, also while the person shows another app.
///
/// An extension's process is small (about 50 MB), so it holds no WebRTC: each frame is scaled down
/// (720 pixels on its short side at most), encoded as JPEG and written through the App Group's Unix
/// socket to the app, which feeds it into the call (BroadcastWire.swift, BroadcastSocket.swift). At
/// most 15 frames a second, and a frame that comes while the one before is still being written is
/// dropped: nothing piles up. Nothing is written to disk. No audio.
///
/// It ends when the person stops it (the system's red sign, Control Centre), and when the app lets go:
/// Stop sharing in the call screen, or the call's end; each without a message (the owner, 2026-12-03:
/// "I don't need a message when screen stops sharing"). Only a share started without a call ends with
/// a line that says so.
open class BroadcastSampleHandler: RPBroadcastSampleHandler {
    private static let shortSideAtMost: CGFloat = 720
    private static let frameEvery = CMTime(value: 1, timescale: 15)
    private static let quality: CGFloat = 0.6

    private let client = BroadcastClient()
    private let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: false])
    private let colourSpace = CGColorSpace(name: CGColorSpace.sRGB)
    private var lastSent = CMTime.invalid
    private var connected = false

    override open func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let appGroup = Bundle.main.object(forInfoDictionaryKey: BroadcastSocket.appGroupKey) as? String
        guard let path = BroadcastSocket.path(appGroup: appGroup), client.connect(path: path) else {
            stop(saying: "broadcast.noCall")
            return
        }
        connected = true
        // The app let go (Stop sharing, the call's end, or its socket closed): an ordinary end
        client.onClosed = { [weak self] _ in self?.stop(saying: nil) }
    }

    override open func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, connected, client.ready,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if lastSent.isValid, CMTimeCompare(CMTimeSubtract(time, lastSent), BroadcastSampleHandler.frameEvery) < 0 { return }
        autoreleasepool {
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            let shortSide = min(image.extent.width, image.extent.height)
            guard shortSide > 0, let colourSpace else { return }
            let scale = min(1, BroadcastSampleHandler.shortSideAtMost / shortSide)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let width = Int(scaled.extent.width.rounded(.down))
            let height = Int(scaled.extent.height.rounded(.down))
            let cropped = scaled.cropped(to: CGRect(x: scaled.extent.minX, y: scaled.extent.minY, width: CGFloat(width), height: CGFloat(height)))
            let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): BroadcastSampleHandler.quality]
            guard let jpeg = context.jpegRepresentation(of: cropped, colorSpace: colourSpace, options: options) else { return }
            let orientation = (CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.uint32Value ?? 1
            let nanoseconds = time.isValid ? UInt64(max(0, CMTimeGetSeconds(time) * 1_000_000_000)) : 0
            guard let frame = BroadcastFrame.encode(width: width, height: height, orientation: (1...8).contains(orientation) ? orientation : 1,
                                                    timestampNs: nanoseconds, jpeg: jpeg) else { return }
            if client.send(frame) { lastSent = time }
        }
    }

    override open func broadcastFinished() {
        // The person stopped it: the app sees the socket close and the call's screen share stops
        connected = false
        client.onClosed = nil
        client.end()
    }

    /// Ends the broadcast: with the system's alert saying why, in the extension's own words, or, with
    /// no words, without an alert. ReplayKit shows its alert for any error it is given, and an end
    /// without one is `finishBroadcastWithError:` with nil, which Swift's signature does not take: sent
    /// by its selector (as LiveKit's LKObjCHelpers.finishBroadcastWithoutError and Telegram do).
    private func stop(saying key: String?) {
        connected = false
        guard let key else {
            _ = perform(#selector(RPBroadcastSampleHandler.finishBroadcastWithError(_:)), with: nil)
            return
        }
        let message = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        finishBroadcastWithError(NSError(domain: Bundle.main.bundleIdentifier ?? "EnigmaLSBroadcast", code: 1,
                                         userInfo: [NSLocalizedDescriptionKey: message]))
    }
}
