import Foundation
import AVFoundation
import UIKit
import ImageIO
import WebRTC
import EnigmaLSCore

/// WebRTC's side of the calls in the app (docs/design/app-shell-calls.md 5, 8, 9): one factory for the
/// app's life, with the platform's audio unit, a capture post-processing delegate (the captions'
/// microphone audio, never a second capture) and a render pre-processing delegate (the far end's audio
/// as it is about to be played: what the device's AI recognises as "heard", on-device-ai.md 5.2); the microphone's track, the camera's (through the
/// privacy blur while it is on) and the shared screen's; the two video views of the call screen; and
/// the audio session, which CallKit activates (`useManualAudio`: audio runs only between CallKit's
/// `didActivate` and `didDeactivate`).
///
/// Everything here runs on the main thread, except the capture delegates (WebRTC's threads).
final class WebRTCMedia: NSObject {
    static let shared = WebRTCMedia()

    /// The tenant's names on the wire (the configuration's `service.names`; WebRTCLink's channel and
    /// stream). The kit runs no call before the app's configuration (`EnigmaLS.configure`, at launch).
    let names: TenantNames
    let factory: RTCPeerConnectionFactory
    private let captionTap: CaptionTap
    private let heardTap: CaptionTap
    private let audioProcessing: RTCDefaultAudioProcessingModule
    let audioTrack: RTCAudioTrack
    private let cameraSource: RTCVideoSource
    let cameraTrack: RTCVideoTrack
    private let screenSource: RTCVideoSource
    let screenTrack: RTCVideoTrack
    private let cameraFrames = CameraFrames()
    /// The camera's capture (WebRTC's capturer; the tests' spy).
    lazy var camera: CameraCapture = RTCCameraVideoCapturer(delegate: cameraFrames)
    private lazy var screenCapturer = RTCVideoCapturer(delegate: screenSource)
    private var cameraRunning = false
    private var front = true
    private var localView: RTCMTLVideoView?
    private var remoteView: RTCMTLVideoView?
    /// Held until the call ends: `RTCRtpReceiver.track` makes a new wrapper at every read, and a
    /// wrapper's `dealloc` takes the renderers added through it (the remote view) off the track.
    private var remoteTrack: RTCVideoTrack?
    /// The other side's picture's size, as its view reports it.
    private(set) var remoteVideoSize: CGSize?

    private override init() {
        guard let names = EnigmaLS.configuration?.service.names else { preconditionFailure("EnigmaLS.configure comes before any call") }
        self.names = names
        _ = RTCInitializeSSL()
        let session = RTCAudioSession.sharedInstance()
        session.useManualAudio = true
        session.isAudioEnabled = false
        // The delegates are held weakly by the module: kept here
        let tap = CaptionTap()
        captionTap = tap
        let heard = CaptionTap()
        heardTap = heard
        audioProcessing = RTCDefaultAudioProcessingModule(config: nil, capturePostProcessingDelegate: tap, renderPreProcessingDelegate: heard)
        factory = RTCPeerConnectionFactory(audioDeviceModuleType: .platformDefault, bypassVoiceProcessing: false,
                                           encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory(),
                                           audioProcessingModule: audioProcessing)
        audioTrack = factory.audioTrack(with: factory.audioSource(with: nil), trackId: names.mic)
        cameraSource = factory.videoSource()
        cameraTrack = factory.videoTrack(with: cameraSource, trackId: names.camera)
        screenSource = factory.videoSource(forScreenCast: true)
        // The extension sends 720 px on the short side at most 15 a second; WebRTC sends what it gets
        screenSource.adaptOutputFormat(toWidth: 1280, height: 720, fps: 15)
        screenTrack = factory.videoTrack(with: screenSource, trackId: names.screen)
        super.init()
        cameraFrames.source = cameraSource
    }

    /// Where the microphone's audio for the old speech route goes (the engine's `captionAudio`), or nowhere.
    var captionPieces: CaptionPieces? {
        get { captionTap.pieces }
        set { captionTap.pieces = newValue }
    }

    /// Where the device's AI takes the microphone's audio and the far end's (on-device-ai.md 5.2), or nowhere.
    var captionAudio: (own: CaptionAudio, heard: CaptionAudio)? {
        get { captionTap.sink.flatMap { own in heardTap.sink.map { (own: own, heard: $0) } } }
        set {
            captionTap.sink = newValue?.own
            heardTap.sink = newValue?.heard
        }
    }

    /// The privacy blur on the camera's frames (BackgroundBlur, the call screen's).
    var blur: Bool {
        get { cameraFrames.blur }
        set { cameraFrames.blur = newValue }
    }

    // MARK: - The camera

    /// The camera runs while the call sends it (and the app is in front: the engine says).
    func setCamera(_ on: Bool) {
        guard on != cameraRunning else { return }
        cameraRunning = on
        if on { camera.start(front: front) } else { camera.stopCapture() }
    }

    /// The other camera. A running one stops first: WebRTC's capturer (LiveKit's build) shares one
    /// AVCaptureMultiCamSession, and its start takes out only the input of the camera it is given,
    /// then connects the new one to its video output; over the running camera that output is still
    /// connected, and AVCaptureSession's addConnection throws on the capture queue: the app closed
    /// (back to front, the owner, 2026-12-03; RTCCameraVideoCapturer.m:713). LiveKit's own switch is
    /// a stop, then a start. Both run in order on the capturer's one serial queue.
    func flipCamera() {
        front.toggle()
        guard cameraRunning else { return }
        camera.stopCapture()
        camera.start(front: front)
    }

    // MARK: - The shared screen

    /// One frame of the broadcast extension (the screen's queue) into the screen's source.
    func screenFrame(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, timestampNs: Int64) {
        let rotation: RTCVideoRotation
        switch orientation {
        case .right, .rightMirrored: rotation = ._90
        case .down, .downMirrored: rotation = ._180
        case .left, .leftMirrored: rotation = ._270
        default: rotation = ._0
        }
        let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer), rotation: rotation, timeStampNs: timestampNs)
        screenSource.capturer(screenCapturer, didCapture: frame)
    }

    // MARK: - The call screen's views

    /// The same view for each slot every time: this side's camera, or the other side's picture.
    func videoView(_ slot: CallVideoSlot, fill: Bool) -> UIView? {
        let view: RTCMTLVideoView
        switch slot {
        case .local:
            if localView == nil {
                let made = RTCMTLVideoView(frame: .zero)
                // A front camera is shown as a mirror, as every call app does
                made.transform = CGAffineTransform(scaleX: -1, y: 1)
                cameraTrack.add(made)
                localView = made
            }
            view = localView!
            view.transform = front ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        case .remote:
            guard remoteTrack != nil || remoteView != nil else { return nil }
            if remoteView == nil {
                let made = RTCMTLVideoView(frame: .zero)
                made.delegate = self
                remoteTrack?.add(made)
                remoteView = made
            }
            view = remoteView!
        }
        view.videoContentMode = fill ? .scaleAspectFill : .scaleAspectFit
        return view
    }

    /// The other side's video track of the call's connection (a new connection: a new track). A new
    /// wrapper of the same track (`isEqual:` compares the native track) keeps the one the view is on.
    func setRemoteTrack(_ track: RTCVideoTrack?) {
        guard track != remoteTrack else { return }
        if let remoteView { remoteTrack?.remove(remoteView) }
        remoteTrack = track
        remoteVideoSize = nil
        if let remoteView { track?.add(remoteView) }
    }

    /// The call is over: the camera stops, the views let go of their tracks.
    func callEnded() {
        setCamera(false)
        blur = false
        captionPieces = nil
        captionAudio = nil
        setRemoteTrack(nil)
    }

    // MARK: - The audio session, CallKit's

    /// Set in CallKit's answer or start action (before `didActivate`): play and record, a voice call
    /// at the ear, a video call on the speaker, Bluetooth allowed.
    func configureAudio(video: Bool) {
        videoCall = video
        setUpSession(video: video)
    }

    /// The call's own session is a video call's (`configureAudio`), whatever the person chose since.
    private var videoCall = false

    private func setUpSession(video: Bool) {
        let session = RTCAudioSession.sharedInstance()
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = (video ? AVAudioSession.Mode.videoChat : AVAudioSession.Mode.voiceChat).rawValue
        configuration.categoryOptions = video ? [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker] : [.allowBluetooth, .allowBluetoothA2DP]
        session.lockForConfiguration()
        try? session.setConfiguration(configuration)
        session.unlockForConfiguration()
    }

    func audioActivated(_ audioSession: AVAudioSession) {
        let session = RTCAudioSession.sharedInstance()
        session.audioSessionDidActivate(audioSession)
        session.isAudioEnabled = true
    }

    func audioDeactivated(_ audioSession: AVAudioSession) {
        let session = RTCAudioSession.sharedInstance()
        session.audioSessionDidDeactivate(audioSession)
        session.isAudioEnabled = false
    }

    /// The route the person picked in the call screen: the speaker, or back to the receiver (a
    /// headset or a car is picked in the system's route picker). A video call's session goes to the
    /// speaker by itself, so taking the override away would leave it there: at the ear it is a voice
    /// call's session. On the speaker again it is a video call's again: the override goes with the next
    /// change of outputs, and the sound of a headset that disconnects then goes to the speaker.
    func setRoute(_ route: AudioRoute) {
        let session = RTCAudioSession.sharedInstance()
        let video = videoCall && route == .speaker
        if video != (session.mode == AVAudioSession.Mode.videoChat.rawValue) { setUpSession(video: video) }
        session.lockForConfiguration()
        try? session.overrideOutputAudioPort(route == .speaker ? .speaker : .none)
        session.unlockForConfiguration()
    }

    /// The route now, the ones there are, and the output's name, as the call screen shows them.
    static func currentRoutes() -> (AudioRoute, [AudioRoute], String?) {
        let audio = AVAudioSession.sharedInstance()
        var available: [AudioRoute] = [.earpiece, .speaker]
        let inputs = audio.availableInputs ?? []
        if inputs.contains(where: { [.bluetoothHFP, .bluetoothLE, .carAudio].contains($0.portType) }) { available.append(.bluetooth) }
        if inputs.contains(where: { [.headsetMic, .usbAudio].contains($0.portType) }) { available.append(.wired) }
        let output = audio.currentRoute.outputs.first
        let route: AudioRoute
        switch output?.portType {
        case .builtInSpeaker?: route = .speaker
        case .bluetoothHFP?, .bluetoothA2DP?, .bluetoothLE?, .carAudio?: route = .bluetooth
        case .headphones?, .headsetMic?, .usbAudio?: route = .wired
        default: route = .earpiece
        }
        if !available.contains(route) { available.append(route) }
        return (route, available, output?.portName)
    }
}

extension WebRTCMedia: RTCVideoViewDelegate {
    func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        guard (videoView as AnyObject) === remoteView else { return }
        remoteVideoSize = size
    }
}

/// The camera's frames on their way to the call's source, through the privacy blur while it is on
/// (the call screen's `BackgroundBlur`, on the capture queue).
private final class CameraFrames: NSObject, RTCVideoCapturerDelegate {
    weak var source: RTCVideoSource?
    private let lock = NSLock()
    private var blurOn = false

    var blur: Bool {
        get { lock.lock(); defer { lock.unlock() }; return blurOn }
        set { lock.lock(); blurOn = newValue; lock.unlock() }
    }

    func capturer(_ capturer: RTCVideoCapturer, didCapture frame: RTCVideoFrame) {
        guard let source else { return }
        guard blur, let buffer = frame.buffer as? RTCCVPixelBuffer else {
            return source.capturer(capturer, didCapture: frame)
        }
        // How the frame lies: Vision finds a person standing up
        let orientation: CGImagePropertyOrientation
        switch frame.rotation {
        case ._90: orientation = .right
        case ._180: orientation = .down
        case ._270: orientation = .left
        default: orientation = .up
        }
        let blurred = BackgroundBlur.shared.process(buffer.pixelBuffer, orientation: orientation)
        source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: blurred), rotation: frame.rotation,
                                                            timeStampNs: frame.timeStampNs))
    }
}

/// A call's audio as WebRTC processes it, read and never changed, on WebRTC's audio thread: the
/// microphone's after its own processing (echo cancelled, noise suppressed: the capture delegate), or
/// the far end's before it is played (the render delegate). Handed to the old speech route's caption
/// pieces, or to the device's AI while it listens. Its samples are floats in 16-bit range (WebRTC's
/// "FloatS16"): scaled to -1...1.
private final class CaptionTap: NSObject, RTCAudioCustomProcessingDelegate {
    private let lock = NSLock()
    private var target: CaptionPieces?
    private var aiTarget: CaptionAudio?
    private var sampleRate: Double = 48_000
    private var scratch: [Float] = []

    var pieces: CaptionPieces? {
        get { lock.lock(); defer { lock.unlock() }; return target }
        set { lock.lock(); target = newValue; lock.unlock() }
    }

    var sink: CaptionAudio? {
        get { lock.lock(); defer { lock.unlock() }; return aiTarget }
        set { lock.lock(); aiTarget = newValue; lock.unlock() }
    }

    func audioProcessingInitialize(sampleRate sampleRateHz: Int, channels: Int) {
        lock.lock()
        sampleRate = Double(sampleRateHz)
        lock.unlock()
    }

    func audioProcessingProcess(audioBuffer: RTCAudioBuffer) {
        lock.lock()
        let pieces = target
        let sink = aiTarget
        let rate = sampleRate
        lock.unlock()
        let toPieces = pieces?.listening == true
        let toSink = sink?.listening == true
        guard toPieces || toSink, audioBuffer.channels > 0 else { return }
        let frames = Int(audioBuffer.frames)
        let raw = audioBuffer.rawBuffer(forChannel: 0)
        if scratch.count != frames { scratch = [Float](repeating: 0, count: frames) }
        for index in 0..<frames { scratch[index] = raw[index] / 32_768 }
        if toPieces { pieces?.push(scratch, sampleRate: rate) }
        if toSink { scratch.withUnsafeBufferPointer { sink?.push($0, sampleRate: rate) } }
    }

    func audioProcessingRelease() {}
}

/// What WebRTCMedia asks of the camera: WebRTC's capturer below, a spy in the tests.
protocol CameraCapture: AnyObject {
    /// Starts the front camera, or the back one (each, or else the phone's first camera).
    func start(front: Bool)
    func stopCapture()
}

extension RTCCameraVideoCapturer: CameraCapture {
    func start(front: Bool) {
        let position: AVCaptureDevice.Position = front ? .front : .back
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == position }) ?? devices.first else { return }
        // 1280×720 where the camera has it (the HD call's picture), else the nearest
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let format = formats.min { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return abs(Int(da.width) - 1280) + abs(Int(da.height) - 720) < abs(Int(db.width) - 1280) + abs(Int(db.height) - 720)
        }
        guard let format else { return }
        let fps = min(30, Int(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30))
        startCapture(with: device, format: format, fps: fps) { _ in }
    }
}
