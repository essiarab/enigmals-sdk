import UIKit
import AVFoundation
import AVKit
import ReplayKit
import EnigmaLSCore
import EnigmaLSShell

/// The native call screen (app-shell-calls.md 5 and 9): the other person's picture or their initials,
/// the name and the clock, the notices a call MUST show (captions on, the host's standing notices), the
/// last caption lines, and the call's buttons in one row as the web's call window: microphone,
/// camera, the sound route (the speaker on and off; with a headset or a car there the system's list of
/// outputs), More and hang up. Flip camera is at the top while the camera sends. More's menu has the
/// rest: share screen (the system's broadcast picker with the app's extension), blur,
/// captions, their translation, audio only, pointing and Add someone. This side's small picture is
/// dragged to any corner and tapped to swap the two pictures. Over the other side's picture the name,
/// the clock and the buttons go after a few seconds without a touch, as WhatsApp's, and a tap on the
/// picture brings them back (ControlsAutoHide). Full screen by default; "Open chats" (over the buttons,
/// and first in More), the chevron, a pull down on the picture and VoiceOver's escape make it a small
/// tile over the app (`mode`), whose window is no larger than the tile, so that the app is used beside
/// it; it is dragged anywhere, and a tap on it brings the call back. Next to the name, the path's mark (a tortoise
/// relayed, a bolt direct) opens a short explanation in the screen. It only reads the engine's state
/// (CallScreenModel) and calls its commands.
final class CallViewController: UIViewController {
    enum Mode {
        case full, tile
    }

    private weak var engine: CallScreenEngine?
    private(set) var state = CallState()
    private(set) var mode: Mode = .full
    /// Minimise and the tile's tap
    var onMode: ((Mode) -> Void)?
    /// The status bar of the page under the tile
    var underlyingStatusBarStyle: (() -> UIStatusBarStyle)?
    /// The extension the broadcast picker offers first (the app's bundle id + ".broadcast")
    var broadcastExtension: String?
    /// Stop sharing: the broadcast is let go (ScreenShareReceiver), the engine follows
    var onStopSharing: (() -> Void)?
    /// The blur's button: the engine's and the phone's remembered choice
    var onBlur: ((Bool) -> Void)?

    // MARK: Views

    private let full = UIView()
    private let remoteBox = UIView()
    private let localBox = UIView()
    private let initials = UILabel()
    private let initialsCircle = UIView()
    private let nameLabel = UILabel()
    /// The name and the path's mark after it (before it in Arabic)
    private let nameRow = UIStackView()
    private let pathButton = UIButton(type: .system)
    private let pathSheet = PathSheet()
    /// The window that was key before the path's explanation took the keyboard (Escape closes it)
    private weak var keyBefore: UIWindow?
    private let statusLabel = UILabel()
    private let noticesStack = UIStackView()
    private let joinButton = UIButton(type: .system)
    /// Under the pointing notice while this side points on the other's shared screen
    private let stopPointButton = UIButton(type: .system)
    private let prompt = UIStackView()
    private let promptTitle = UILabel()
    private let promptSeconds = UILabel()
    private let promptButton = UIButton(type: .system)
    /// The other person's transcript asks this one (on-device-ai.md 6.2): in the notices, never over the
    /// controls, with no time limit
    private let transcriptQuestion = UIStackView()
    private let transcriptText = UILabel()
    private let allowButton = UIButton(type: .system)
    private let denyButton = UIButton(type: .system)
    private let captionsStack = UIStackView()
    private let controls = UIStackView()
    private let micButton = CallViewController.roundButton()
    private let cameraButton = CallViewController.roundButton()
    private let flipButton = CallViewController.roundButton()
    /// The row's third place, in every call: where the sound goes. A tap turns the speaker on and off; with a
    /// headset or a car there, the system's picker lies unseen over the button and takes the tap
    private let routeSlot = UIView()
    private let speakerButton = CallViewController.roundButton()
    private let routePicker = AVRoutePickerView()
    private let shareSlot = UIView()
    private let sharePicker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 52, height: 52))
    private let moreButton = CallViewController.makeRound(MenuButton(type: .system))
    private let hangUpButton = CallViewController.roundButton()
    private let minimiseButton = UIButton(type: .system)
    /// Over the row, with its name: the app's chats, the call a tile over them
    private let chatsButton = UIButton(type: .system)
    private let endedLabel = UILabel()
    private let hintLabel = PaddedLabel()
    private let pointerDot = UIView()
    /// Where Minimise is, while the controls are away: the other side muted, this side's camera off
    private let marks = UIStackView()
    private let mutedMark = CallViewController.mark("mic.slash.fill")
    private let cameraMark = CallViewController.mark("video.slash.fill")

    private let tile = UIView()
    private let tileVideo = UIView()
    private let tileName = UILabel()
    private let tileClock = UILabel()
    /// Where the tile is, for the rest of the call; the finger's place in it while it is dragged
    private var tilePlace = TilePlace()
    private var dragging = false
    private var grabbed = CGPoint.zero
    /// The keyboard's frame on the screen while it shows: the tile stays above it
    private var keyboard: CGRect?
    /// The full screen's edges: the window's, or its last size while the window is a tile
    private var fullEdges: [NSLayoutConstraint] = []
    private var fullKept: [NSLayoutConstraint] = []
    /// This side's small picture: its corner for the rest of the call (0 or 1 across and down, a
    /// place on the screen), its centre's constraints, and whether it shows the other side (swapped)
    private var localCorner = CGPoint(x: 1, y: 0)
    private var localX: NSLayoutConstraint?
    private var localY: NSLayoutConstraint?
    private var draggingLocal = false
    private var swapped = false
    /// This side's picture as the engine made it, wherever it is shown
    private weak var localView: UIView?

    private var clock: Timer?
    private var lastPointAt: CFTimeInterval = 0
    private var hintTimer: Timer?
    /// The name, the clock, Minimise, the buttons and a hint go after a while over a picture
    private var autoHide = ControlsAutoHide()
    private var hideTimer: Timer?
    private var menuOpen = false

    private static let background = UIColor(red: 0x0e / 255, green: 0x0e / 255, blue: 0x13 / 255, alpha: 1)
    /// Two bubbles: the app's chats
    private static let chatsSymbol = "bubble.left.and.bubble.right.fill"
    private static let red = UIColor(red: 0.89, green: 0.22, blue: 0.21, alpha: 1)

    init(engine: CallScreenEngine) {
        self.engine = engine
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    deinit {
        clock?.invalidate()
        hintTimer?.invalidate()
        hideTimer?.invalidate()
    }

    // MARK: Layout

    override func loadView() {
        view = CallRootView()
        view.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildFull()
        buildTile()
        // Any touch while the controls show starts their wait again; VoiceOver and Switch Control keep them
        (view as? CallRootView)?.onTouch = { [weak self] in self?.touched() }
        moreButton.onMenu = { [weak self] open in
            self?.menuOpen = open
            self?.holdControls()
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(accessibilityChanged), name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(accessibilityChanged), name: UIAccessibility.switchControlStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardMoved(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardGone), name: UIResponder.keyboardWillHideNotification, object: nil)
        center.addObserver(self, selector: #selector(turned), name: UIDevice.orientationDidChangeNotification, object: nil)
        apply(mode: .full)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        mode == .full ? .lightContent : (underlyingStatusBarStyle?() ?? .default)
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        mode == .full && CallScreenModel.showsPicture(state)
    }

    private func buildFull() {
        full.backgroundColor = CallViewController.background
        full.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(full)
        fullEdges = [full.trailingAnchor.constraint(equalTo: view.trailingAnchor), full.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
        fullKept = [full.widthAnchor.constraint(equalToConstant: 0), full.heightAnchor.constraint(equalToConstant: 0)]
        NSLayoutConstraint.activate([full.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                                     full.topAnchor.constraint(equalTo: view.topAnchor)] + fullEdges)

        remoteBox.translatesAutoresizingMaskIntoConstraints = false
        remoteBox.clipsToBounds = true
        full.addSubview(remoteBox)
        pin(remoteBox, to: full)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pictureDragged(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(pointerTapped(_:)))
        remoteBox.addGestureRecognizer(pan)
        remoteBox.addGestureRecognizer(tap)

        initialsCircle.translatesAutoresizingMaskIntoConstraints = false
        initialsCircle.backgroundColor = UIColor(white: 1, alpha: 0.12)
        initialsCircle.layer.cornerRadius = 56
        // A pull down starts on it as well (pictureDragged)
        initialsCircle.isUserInteractionEnabled = false
        initials.translatesAutoresizingMaskIntoConstraints = false
        initials.font = .systemFont(ofSize: 44, weight: .semibold)
        initials.textColor = .white
        initials.textAlignment = .center
        initialsCircle.addSubview(initials)
        full.addSubview(initialsCircle)
        NSLayoutConstraint.activate([
            initialsCircle.widthAnchor.constraint(equalToConstant: 112),
            initialsCircle.heightAnchor.constraint(equalToConstant: 112),
            initialsCircle.centerXAnchor.constraint(equalTo: full.centerXAnchor),
            initialsCircle.centerYAnchor.constraint(equalTo: full.centerYAnchor, constant: -40),
            initials.centerXAnchor.constraint(equalTo: initialsCircle.centerXAnchor),
            initials.centerYAnchor.constraint(equalTo: initialsCircle.centerYAnchor)
        ])

        pointerDot.backgroundColor = UIColor(red: 1, green: 0.42, blue: 0.21, alpha: 0.95)
        pointerDot.layer.cornerRadius = 9
        pointerDot.layer.borderColor = UIColor.white.cgColor
        pointerDot.layer.borderWidth = 2
        pointerDot.frame = CGRect(x: 0, y: 0, width: 18, height: 18)
        pointerDot.isHidden = true
        pointerDot.isUserInteractionEnabled = false
        remoteBox.addSubview(pointerDot)

        localBox.translatesAutoresizingMaskIntoConstraints = false
        localBox.backgroundColor = .black
        localBox.layer.cornerRadius = 12
        localBox.clipsToBounds = true
        localBox.isAccessibilityElement = true
        localBox.accessibilityLabel = CallStrings.text("you.camera")
        localBox.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleSwap)))
        localBox.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragLocal(_:))))
        localBox.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: CallStrings.text("button.moveCorner")) { [weak self] _ in
                self?.moveLocalToNextCorner()
                return true
            }
        ]
        // Top end to start with: the right, the left in Arabic
        if UIView.userInterfaceLayoutDirection(for: full.semanticContentAttribute) == .rightToLeft {
            localCorner = CGPoint(x: 0, y: 0)
        }
        full.addSubview(localBox)

        let safe = full.safeAreaLayoutGuide
        minimiseButton.translatesAutoresizingMaskIntoConstraints = false
        minimiseButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        minimiseButton.tintColor = .white
        minimiseButton.accessibilityLabel = CallStrings.text("button.minimise")
        minimiseButton.addTarget(self, action: #selector(minimise), for: .touchUpInside)
        full.addSubview(minimiseButton)

        chatsButton.translatesAutoresizingMaskIntoConstraints = false
        chatsButton.setImage(UIImage(systemName: CallViewController.chatsSymbol), for: .normal)
        chatsButton.setTitle(CallStrings.text("button.openChats"), for: .normal)
        chatsButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        chatsButton.titleLabel?.adjustsFontForContentSizeCategory = true
        chatsButton.titleLabel?.lineBreakMode = .byTruncatingTail
        chatsButton.tintColor = .white
        // Dark, so that it reads over any picture
        chatsButton.backgroundColor = UIColor(white: 0.1, alpha: 0.7)
        chatsButton.layer.cornerRadius = 22
        // Room between the sign and the name, on the side the language reads them
        chatsButton.semanticContentAttribute = .unspecified
        let arabic = UIView.userInterfaceLayoutDirection(for: full.semanticContentAttribute) == .rightToLeft
        chatsButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: arabic ? -8 : 8, bottom: 0, right: arabic ? 8 : -8)
        chatsButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: arabic ? 26 : 18, bottom: 10, right: arabic ? 18 : 26)
        chatsButton.addTarget(self, action: #selector(minimise), for: .touchUpInside)
        full.addSubview(chatsButton)

        marks.translatesAutoresizingMaskIntoConstraints = false
        marks.axis = .horizontal
        marks.spacing = 8
        marks.alpha = 0
        marks.isUserInteractionEnabled = false
        // VoiceOver keeps the controls (the name says muted, the camera button its state)
        marks.accessibilityElementsHidden = true
        [mutedMark, cameraMark].forEach(marks.addArrangedSubview)
        full.addSubview(marks)

        for label in [nameLabel, statusLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.textColor = .white
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 1
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.6
            label.layer.shadowRadius = 3
            label.layer.shadowOffset = .zero
        }
        nameLabel.font = .preferredFont(forTextStyle: .title2)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        statusLabel.textColor = UIColor(white: 1, alpha: 0.85)
        statusLabel.accessibilityTraits = .updatesFrequently
        pathButton.translatesAutoresizingMaskIntoConstraints = false
        pathButton.tintColor = .white
        pathButton.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(textStyle: .body, scale: .medium), forImageIn: .normal)
        pathButton.addTarget(self, action: #selector(openPath), for: .touchUpInside)
        pathButton.isHidden = true
        nameRow.translatesAutoresizingMaskIntoConstraints = false
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = 2
        [nameLabel, pathButton].forEach(nameRow.addArrangedSubview)
        full.addSubview(nameRow)
        full.addSubview(statusLabel)

        noticesStack.translatesAutoresizingMaskIntoConstraints = false
        noticesStack.axis = .vertical
        noticesStack.spacing = 6
        noticesStack.alignment = .center
        full.addSubview(noticesStack)

        for (button, title, action) in [(joinButton, "button.openPage", #selector(openInApp)),
                                        (stopPointButton, "button.stopPoint", #selector(stopPointing))] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setTitle(CallStrings.text(title), for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.tintColor = .white
            button.backgroundColor = UIColor(white: 1, alpha: 0.18)
            button.layer.cornerRadius = 18
            button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
            button.addTarget(self, action: action, for: .touchUpInside)
            button.isHidden = true
            noticesStack.addArrangedSubview(button)
        }

        transcriptQuestion.axis = .vertical
        transcriptQuestion.alignment = .center
        transcriptQuestion.spacing = 8
        transcriptQuestion.isLayoutMarginsRelativeArrangement = true
        transcriptQuestion.layoutMargins = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        transcriptQuestion.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        transcriptQuestion.layer.cornerRadius = 14
        transcriptText.font = .preferredFont(forTextStyle: .footnote)
        transcriptText.adjustsFontForContentSizeCategory = true
        transcriptText.textColor = .white
        transcriptText.numberOfLines = 0
        transcriptText.textAlignment = .center
        let answers = UIStackView(arrangedSubviews: [denyButton, allowButton])
        answers.axis = .horizontal
        answers.spacing = 12
        for (button, title, action) in [(allowButton, "ai.transcriptAllow", #selector(allowTranscript)),
                                        (denyButton, "ai.transcriptDeny", #selector(denyTranscript))] {
            button.setTitle(CallStrings.text(title), for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.tintColor = .white
            button.backgroundColor = UIColor(white: 1, alpha: 0.18)
            button.layer.cornerRadius = 16
            button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        [transcriptText, answers].forEach(transcriptQuestion.addArrangedSubview)
        transcriptQuestion.isHidden = true
        noticesStack.addArrangedSubview(transcriptQuestion)

        prompt.translatesAutoresizingMaskIntoConstraints = false
        prompt.axis = .vertical
        prompt.alignment = .center
        prompt.spacing = 8
        prompt.isLayoutMarginsRelativeArrangement = true
        prompt.layoutMargins = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        prompt.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        prompt.layer.cornerRadius = 16
        promptTitle.text = CallStrings.text("notice.stillThere")
        promptTitle.font = .preferredFont(forTextStyle: .headline)
        promptTitle.adjustsFontForContentSizeCategory = true
        promptTitle.textColor = .white
        promptTitle.numberOfLines = 0
        promptTitle.textAlignment = .center
        promptSeconds.font = .monospacedDigitSystemFont(ofSize: 34, weight: .semibold)
        promptSeconds.textColor = .white
        promptButton.setTitle(CallStrings.text("notice.keep"), for: .normal)
        promptButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        promptButton.tintColor = .white
        promptButton.backgroundColor = UIColor(red: 0.16, green: 0.55, blue: 0.33, alpha: 1)
        promptButton.layer.cornerRadius = 20
        promptButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        promptButton.addTarget(self, action: #selector(keepCall), for: .touchUpInside)
        [promptTitle, promptSeconds, promptButton].forEach(prompt.addArrangedSubview)
        prompt.isHidden = true
        full.addSubview(prompt)

        captionsStack.translatesAutoresizingMaskIntoConstraints = false
        captionsStack.axis = .vertical
        captionsStack.spacing = 4
        captionsStack.isLayoutMarginsRelativeArrangement = true
        captionsStack.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        captionsStack.backgroundColor = UIColor(white: 0, alpha: 0.6)
        captionsStack.layer.cornerRadius = 12
        captionsStack.isAccessibilityElement = false
        full.addSubview(captionsStack)

        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.axis = .horizontal
        controls.distribution = .equalSpacing
        controls.alignment = .center
        full.addSubview(controls)

        micButton.addTarget(self, action: #selector(toggleMic), for: .touchUpInside)
        cameraButton.addTarget(self, action: #selector(toggleCamera), for: .touchUpInside)
        speakerButton.addTarget(self, action: #selector(toggleSpeaker), for: .touchUpInside)
        speakerButton.accessibilityLabel = CallStrings.text("button.speaker")
        speakerButton.setImage(UIImage(systemName: "speaker.wave.2.fill"), for: .normal)
        flipButton.addTarget(self, action: #selector(flip), for: .touchUpInside)
        flipButton.accessibilityLabel = CallStrings.text("button.flip")
        flipButton.setImage(UIImage(systemName: "arrow.triangle.2.circlepath.camera"), for: .normal)
        moreButton.accessibilityLabel = CallStrings.text("button.more")
        moreButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        moreButton.showsMenuAsPrimaryAction = true
        hangUpButton.backgroundColor = CallViewController.red
        hangUpButton.setImage(UIImage(systemName: "phone.down.fill"), for: .normal)
        hangUpButton.accessibilityLabel = CallStrings.text("button.hangUp")
        hangUpButton.addTarget(self, action: #selector(hangUp), for: .touchUpInside)

        // The route: the speaker as a switch, or the system's picker when a headset or a car is there. The
        // picker draws nothing (its own sign is AirPlay's, which nobody takes for the sound of a call): the
        // button under it shows where the sound goes
        routeSlot.translatesAutoresizingMaskIntoConstraints = false
        routePicker.translatesAutoresizingMaskIntoConstraints = false
        routePicker.tintColor = .clear
        routePicker.activeTintColor = .clear
        routePicker.backgroundColor = .clear
        // VoiceOver has the button alone, in every state (toggleSpeaker opens the list from it)
        routePicker.accessibilityElementsHidden = true
        // Without this the button keeps the empty frame it was made with, against its place in the row
        speakerButton.translatesAutoresizingMaskIntoConstraints = false
        routeSlot.addSubview(speakerButton)
        routeSlot.addSubview(routePicker)
        pin(speakerButton, to: routeSlot)
        pin(routePicker, to: routeSlot)
        // Flip camera: across from Minimise, while the camera sends
        flipButton.translatesAutoresizingMaskIntoConstraints = false
        flipButton.layer.cornerRadius = 22
        // Dark, so that it reads over any picture
        flipButton.backgroundColor = UIColor(white: 0.1, alpha: 0.7)
        flipButton.isHidden = true
        full.addSubview(flipButton)

        // Share screen: the system's picker, preselecting the app's extension (the person confirms in
        // the system's sheet, which iOS shows; no microphone). More's menu presses its button, so it
        // stays in the screen, unseen and out of VoiceOver's way
        shareSlot.translatesAutoresizingMaskIntoConstraints = false
        shareSlot.alpha = 0
        shareSlot.isUserInteractionEnabled = false
        shareSlot.accessibilityElementsHidden = true
        sharePicker.translatesAutoresizingMaskIntoConstraints = false
        sharePicker.showsMicrophoneButton = false
        shareSlot.addSubview(sharePicker)
        pin(sharePicker, to: shareSlot)
        full.addSubview(shareSlot)
        NSLayoutConstraint.activate([
            shareSlot.widthAnchor.constraint(equalToConstant: 52),
            shareSlot.heightAnchor.constraint(equalToConstant: 52),
            shareSlot.centerXAnchor.constraint(equalTo: full.centerXAnchor),
            shareSlot.bottomAnchor.constraint(equalTo: full.bottomAnchor)
        ])

        // One row, as the web's call window: microphone, camera, the sound route, More, hang up
        for item in [micButton, cameraButton, routeSlot, moreButton, hangUpButton] {
            item.translatesAutoresizingMaskIntoConstraints = false
            item.widthAnchor.constraint(equalToConstant: 52).isActive = true
            item.heightAnchor.constraint(equalToConstant: 52).isActive = true
            controls.addArrangedSubview(item)
        }

        endedLabel.translatesAutoresizingMaskIntoConstraints = false
        endedLabel.textColor = .white
        endedLabel.font = .preferredFont(forTextStyle: .headline)
        endedLabel.adjustsFontForContentSizeCategory = true
        endedLabel.numberOfLines = 0
        endedLabel.textAlignment = .center
        endedLabel.isHidden = true
        full.addSubview(endedLabel)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.textColor = .white
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        hintLabel.layer.cornerRadius = 12
        hintLabel.clipsToBounds = true
        hintLabel.isHidden = true
        full.addSubview(hintLabel)

        pathSheet.onClose = { [weak self] in self?.closePath() }
        full.addSubview(pathSheet)
        pin(pathSheet, to: full)

        NSLayoutConstraint.activate([
            minimiseButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            minimiseButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            minimiseButton.widthAnchor.constraint(equalToConstant: 44),
            minimiseButton.heightAnchor.constraint(equalToConstant: 44),

            flipButton.centerYAnchor.constraint(equalTo: minimiseButton.centerYAnchor),
            flipButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            flipButton.widthAnchor.constraint(equalToConstant: 44),
            flipButton.heightAnchor.constraint(equalToConstant: 44),

            marks.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            marks.centerYAnchor.constraint(equalTo: minimiseButton.centerYAnchor),

            nameRow.centerYAnchor.constraint(equalTo: minimiseButton.centerYAnchor),
            nameRow.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            nameRow.leadingAnchor.constraint(greaterThanOrEqualTo: minimiseButton.trailingAnchor, constant: 8),
            nameRow.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -64),
            pathButton.widthAnchor.constraint(equalToConstant: 44),
            pathButton.heightAnchor.constraint(equalToConstant: 44),
            statusLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: minimiseButton.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -64),

            localBox.widthAnchor.constraint(equalToConstant: CallViewController.localSize.width),
            localBox.heightAnchor.constraint(equalToConstant: CallViewController.localSize.height),

            noticesStack.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            noticesStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            noticesStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),

            controls.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            controls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),

            captionsStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            captionsStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            captionsStack.bottomAnchor.constraint(equalTo: chatsButton.topAnchor, constant: -12),

            chatsButton.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -14),
            chatsButton.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            chatsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            chatsButton.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 20),
            chatsButton.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -20),

            prompt.centerXAnchor.constraint(equalTo: full.centerXAnchor),
            prompt.centerYAnchor.constraint(equalTo: full.centerYAnchor),
            prompt.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 24),
            prompt.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -24),

            endedLabel.centerYAnchor.constraint(equalTo: full.centerYAnchor, constant: 60),
            endedLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            endedLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),

            hintLabel.bottomAnchor.constraint(equalTo: captionsStack.topAnchor, constant: -10),
            hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),
            hintLabel.centerXAnchor.constraint(equalTo: full.centerXAnchor)
        ])
        // The small picture's centre, placed from the left whatever the language's direction (placeLocal)
        localX = localBox.centerXAnchor.constraint(equalTo: full.leftAnchor)
        localY = localBox.centerYAnchor.constraint(equalTo: full.topAnchor)
        NSLayoutConstraint.activate([localX, localY].compactMap { $0 })
    }

    private func buildTile() {
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.backgroundColor = CallViewController.background
        tile.layer.cornerRadius = 16
        tile.layer.shadowColor = UIColor.black.cgColor
        tile.layer.shadowOpacity = 0.35
        tile.layer.shadowRadius = 10
        tile.layer.shadowOffset = CGSize(width: 0, height: 4)
        // An edge that shows on a dark page too
        tile.layer.borderWidth = 1
        tile.layer.borderColor = UIColor(white: 1, alpha: 0.25).cgColor
        tile.isAccessibilityElement = true
        tile.accessibilityTraits = .button
        tile.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: CallStrings.text("button.moveCorner")) { [weak self] _ in
                self?.tilePlace.nextCorner()
                self?.placeWindow(animated: true)
                return true
            }
        ]
        // The tile is its whole window (placeWindow)
        view.addSubview(tile)
        pin(tile, to: view)

        tileVideo.translatesAutoresizingMaskIntoConstraints = false
        tileVideo.layer.cornerRadius = 16
        tileVideo.clipsToBounds = true
        tile.addSubview(tileVideo)
        pin(tileVideo, to: tile)

        let column = UIStackView(arrangedSubviews: [tileName, tileClock])
        column.translatesAutoresizingMaskIntoConstraints = false
        column.axis = .vertical
        column.alignment = .center
        tileName.font = .preferredFont(forTextStyle: .footnote)
        tileName.textColor = .white
        tileClock.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        tileClock.textColor = UIColor(white: 1, alpha: 0.85)
        tile.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 8),
            column.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -8),
            column.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -8)
        ])

        tile.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(expand)))
        tile.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragTile(_:))))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        placeLocal(animated: false)
    }

    /// The phone turned: a small window is not laid out for it, so its place is worked out again.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        turned()
    }

    @objc private func turned() {
        // Once the scene has its new size
        DispatchQueue.main.async { [weak self] in self?.placeWindow(animated: false) }
    }

    @objc private func keyboardMoved(_ notification: Notification) {
        keyboard = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        placeWindow(animated: true)
    }

    @objc private func keyboardGone() {
        keyboard = nil
        placeWindow(animated: true)
    }

    // MARK: Showing a state

    /// Shows the engine's state (on every change).
    func render(_ next: CallState) {
        loadViewIfNeeded()
        let previous = state
        state = next
        let name = next.peer?.name ?? ""

        nameLabel.attributedText = CallViewController.name(name, muted: CallScreenModel.peerMuted(next),
                                                           font: nameLabel.font, color: nameLabel.textColor)
        nameLabel.accessibilityLabel = name
        initials.text = CallViewController.initials(of: name)
        tileName.text = name
        tile.accessibilityLabel = CallStrings.text("tile.back", name: name)
        updateClock()
        if next.phase == .inCall, clock == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.updateClock() }
            RunLoop.main.add(timer, forMode: .common)
            clock = timer
        } else if next.phase != .inCall && next.phase != .reconnecting {
            clock?.invalidate()
            clock = nil
        }

        // The pictures: the other side's (shown whole while it shares its screen), this side's camera
        let theirPicture = (next.peerMedia.camera || next.peerMedia.screen) && !next.audioOnly
        placePictures(next)
        initialsCircle.isHidden = theirPicture
        remoteBox.accessibilityLabel = next.peerMedia.screen ? CallStrings.text("peer.screen", name: name) : nil
        remoteBox.isAccessibilityElement = theirPicture

        renderButtons(next)
        renderNotices(next)
        renderCaptions(next)
        renderPointer(next)
        renderPath(next)

        if next.phase == .ended {
            controls.isHidden = true
            chatsButton.isHidden = true
            prompt.isHidden = true
            captionsStack.isHidden = true
            if let text = CallScreenModel.endText(next) {
                endedLabel.text = CallStrings.text(text)
                endedLabel.isHidden = false
                UIAccessibility.post(notification: .announcement, argument: endedLabel.text)
            }
        } else {
            controls.isHidden = false
            chatsButton.isHidden = false
            endedLabel.isHidden = true
        }
        if previous.phase != next.phase || previous.camera != next.camera || previous.peerMedia != next.peerMedia {
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            if mode == .tile { placeWindow(animated: true) }
        }
        mutedMark.isHidden = !CallScreenModel.peerMuted(next)
        cameraMark.isHidden = next.camera
        holdControls()
    }

    private func updateClock() {
        let text: String
        if let status = CallScreenModel.status(state) {
            text = CallStrings.text(status)
        } else {
            text = CallStrings.clock(since: CallScreenModel.answered(state))
        }
        statusLabel.text = text
        statusLabel.accessibilityLabel = CallScreenModel.status(state) == nil ? "\(CallStrings.text("clock")) \(text)" : text
        tileClock.text = state.phase == .inCall ? CallStrings.clock(since: CallScreenModel.answered(state)) : text
        // Every second of a call: a small window put right whatever moved the scene around it
        if mode == .tile { placeWindow(animated: false) }
    }

    private func renderButtons(_ state: CallState) {
        style(micButton, active: !state.mic, symbol: state.mic ? "mic.fill" : "mic.slash.fill",
              label: CallStrings.text("button.mic"), on: state.mic)
        // In voice only the camera sends no picture: shown off, and a tap turns the video back on
        let cameraSends = CallScreenModel.cameraSends(state)
        style(cameraButton, active: cameraSends, symbol: cameraSends ? "video.fill" : "video.slash.fill",
              label: CallStrings.text("button.camera"), on: cameraSends)
        cameraButton.isEnabled = !state.screen
        flipButton.isHidden = !CallScreenModel.flipShown(state)
        // The third place: the sound. Its sign says where it goes, white while that is the speaker
        let choose = CallScreenModel.routeChooser(state)
        routePicker.isHidden = !choose
        style(speakerButton, active: state.route == .speaker, symbol: CallScreenModel.routeSymbol(state.route),
              label: CallStrings.text(choose ? "button.route" : "button.speaker"), on: state.route == .speaker)
        if choose {
            // The system's own name of the output, in the phone's language ("Speaker", "AirPods"); part of the
            // state, so that it follows a change from one headset to another. (An engine that does not tell it: as now)
            speakerButton.accessibilityValue = state.routeName ?? AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName
        }
        sharePicker.preferredExtension = broadcastExtension
        let live = state.phase == .inCall || state.phase == .reconnecting
        cameraButton.alpha = live ? 1 : 0.45
        moreButton.menu = moreMenu(state, live: live)
    }

    /// More: what the row leaves out, in the web sheet's order, each switch with its on or off.
    private func moreMenu(_ state: CallState, live: Bool) -> UIMenu {
        // First, the way to the app's chats: people look for it here (the button over the row does the same)
        var items: [UIMenuElement] = [
            UIAction(title: CallStrings.text("button.openChats"), image: UIImage(systemName: CallViewController.chatsSymbol)) { [weak self] _ in
                self?.minimise()
            }
        ]
        if live {
            if state.screen {
                items.append(UIAction(title: CallStrings.text("button.stopShare"), image: UIImage(systemName: "rectangle.on.rectangle.slash"),
                                      state: .on) { [weak self] _ in
                    self?.stopSharing()
                })
            } else {
                items.append(UIAction(title: CallStrings.text("button.share"), image: UIImage(systemName: "rectangle.on.rectangle")) { [weak self] _ in
                    self?.press(self?.sharePicker)
                })
            }
        }
        items.append(UIAction(title: CallStrings.text("button.blur"), image: UIImage(systemName: "person.crop.rectangle"),
                              state: state.blur ? .on : .off) { [weak self] _ in
            self?.onBlur?(!(self?.state.blur ?? false))
        })
        if live {
            items.append(UIAction(title: CallStrings.text("button.captions"), image: UIImage(systemName: "captions.bubble"),
                                  state: state.captions.shown ? .on : .off) { [weak self] _ in
                self?.toggleCaptions()
            })
        }
        if state.captions.shown {
            items.append(UIAction(title: CallStrings.text("button.translate"), image: UIImage(systemName: "character.bubble"),
                                  state: state.captions.translation ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.engine?.setTranslation(!self.state.captions.translation)
            })
        }
        if live {
            // The AI on the devices (on-device-ai.md 6): this person's own voice uncaptioned, a transcript here
            items.append(UIAction(title: CallStrings.text("button.refuseCaptions"), image: UIImage(systemName: "captions.bubble.fill"),
                                  state: state.captions.refused ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.engine?.refuseCaptions(!self.state.captions.refused)
            })
        }
        if let allowed = CallScreenModel.answerSwitch(state) {
            let title = CallStrings.text("button.allowMyWords", name: state.peer?.name ?? "")
            items.append(UIAction(title: title, image: UIImage(systemName: "text.badge.checkmark"), state: allowed ? .on : .off) { [weak self] _ in
                self?.engine?.answerTranscript(allow: !allowed)
                UIAccessibility.post(notification: .announcement, argument: "\(title): \(CallStrings.text(allowed ? "off" : "on"))")
            })
        }
        if CallScreenModel.keepTranscriptOffered(state) {
            let keeping = state.transcript.keeping
            items.append(UIAction(title: CallStrings.text(keeping ? "button.stopTranscript" : "button.keepTranscript"),
                                  image: UIImage(systemName: "text.quote"), state: keeping ? .on : .off) { [weak self] _ in
                self?.engine?.keepTranscript(!keeping)
            })
        }
        if live {
            let audioOnlyTitle = CallStrings.text(state.audioOnly ? "button.videoBack" : "button.audioOnly")
            items.append(UIAction(title: audioOnlyTitle, image: UIImage(systemName: "waveform")) { [weak self] _ in
                guard let self else { return }
                self.engine?.setAudioOnly(!self.state.audioOnly)
            })
            if state.meeting == nil {
                items.append(UIAction(title: CallStrings.text("button.addSomeone"), image: UIImage(systemName: "person.badge.plus")) { [weak self] _ in
                    self?.engine?.addSomeone()
                })
            }
            if state.peerMedia.screen {
                let pointing = state.pointer.allowed || state.pointer.asked
                items.append(UIAction(title: CallStrings.text(pointing ? "button.stopPoint" : "button.point"),
                                      image: UIImage(systemName: "hand.point.up.left"),
                                      attributes: state.pointer.asked ? .disabled : []) { [weak self] _ in
                    guard let self else { return }
                    if self.state.pointer.allowed {
                        self.engine?.stopPointer()
                    } else {
                        self.engine?.askPointer()
                    }
                })
            }
        }
        return UIMenu(children: items)
    }

    /// A system picker's own button, pressed from More (the share's broadcast picker), or by VoiceOver
    /// (the sound route's): the system shows its sheet as if the picker had been tapped. After the menu closes.
    private func press(_ picker: UIView?) {
        DispatchQueue.main.async {
            for case let button as UIButton in picker?.subviews ?? [] {
                button.sendActions(for: .touchUpInside)
            }
        }
    }

    private func renderNotices(_ state: CallState) {
        noticesStack.arrangedSubviews.filter { $0 !== joinButton && $0 !== stopPointButton && $0 !== transcriptQuestion }
            .forEach { $0.removeFromSuperview() }
        var texts = CallScreenModel.notices(state)
        let pointing = CallScreenModel.pointing(state)
        if state.pointer.asked {
            texts.append(CallText("pointer.waiting", name: state.peer?.name ?? ""))
        } else if pointing {
            texts.append(CallText("pointer.pointing", name: state.peer?.name ?? ""))
        }
        stopPointButton.isHidden = !pointing
        for (index, text) in texts.enumerated() {
            let label = PaddedLabel()
            label.text = CallStrings.text(text)
            label.font = .preferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white
            label.numberOfLines = 0
            label.textAlignment = .center
            label.backgroundColor = UIColor(white: 0, alpha: 0.55)
            label.layer.cornerRadius = 10
            label.clipsToBounds = true
            noticesStack.insertArrangedSubview(label, at: index)
        }
        joinButton.isHidden = state.meeting == nil
        let announced = texts.filter { !CallScreenModel.notices(lastAnnounced).contains($0) }
        if let first = announced.first {
            UIAccessibility.post(notification: .announcement, argument: CallStrings.text(first))
        }
        // The other person stopped keeping a transcript: said, as its mark goes
        if lastAnnounced.transcript.peerKeeps, !state.transcript.peerKeeps, state.phase == .inCall {
            UIAccessibility.post(notification: .announcement, argument: CallStrings.text("ai.transcriptStopped", name: state.peer?.name ?? ""))
        }
        if let question = CallScreenModel.transcriptQuestion(state) {
            transcriptText.text = CallStrings.text(question)
            if transcriptQuestion.isHidden { UIAccessibility.post(notification: .screenChanged, argument: transcriptText) }
            transcriptQuestion.isHidden = false
        } else {
            transcriptQuestion.isHidden = true
        }
        lastAnnounced = state

        if let seconds = CallScreenModel.inactivitySeconds(state), state.phase != .ended {
            promptSeconds.text = CallStrings.number(seconds)
            if prompt.isHidden { UIAccessibility.post(notification: .screenChanged, argument: promptTitle) }
            prompt.isHidden = false
        } else {
            prompt.isHidden = true
        }
    }

    private var lastAnnounced = CallState()

    private func renderCaptions(_ state: CallState) {
        captionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let lines = CallScreenModel.captionLines(state)
        captionsStack.isHidden = !state.captions.shown || state.phase == .ended
        guard state.captions.shown else { return }
        defer {
            // Made on a device, and may be wrong (on-device-ai.md 14)
            if let footnote = CallScreenModel.captionsFootnote(state) {
                let label = UILabel()
                label.text = CallStrings.text(footnote)
                label.font = .preferredFont(forTextStyle: .caption2)
                label.adjustsFontForContentSizeCategory = true
                label.textColor = UIColor(white: 1, alpha: 0.6)
                label.numberOfLines = 0
                captionsStack.addArrangedSubview(label)
            }
        }
        if lines.isEmpty {
            let empty = UILabel()
            empty.text = CallStrings.text("captions.empty")
            empty.font = .preferredFont(forTextStyle: .footnote)
            empty.textColor = UIColor(white: 1, alpha: 0.7)
            empty.numberOfLines = 0
            captionsStack.addArrangedSubview(empty)
            return
        }
        for line in lines {
            let label = UILabel()
            label.numberOfLines = 3
            label.adjustsFontForContentSizeCategory = true
            // The name isolated from the line's direction (a Latin name before Arabic words), and a
            // right-to-left line set from its own language (on-device-ai.md 14)
            let speaker = "\u{2068}" + (line.mine ? CallStrings.text("you") : line.name) + "\u{2069}"
            if let lang = line.lang, ["ar", "fa", "he", "ur"].contains(lang) {
                label.textAlignment = .right
                label.semanticContentAttribute = .forceRightToLeft
            }
            let text = NSMutableAttributedString(string: "\(speaker): ", attributes: [
                .font: UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold),
                .foregroundColor: UIColor(white: 1, alpha: 0.75)
            ])
            text.append(NSAttributedString(string: line.text, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .subheadline),
                .foregroundColor: UIColor.white
            ]))
            label.attributedText = text
            captionsStack.addArrangedSubview(label)
        }
    }

    /// The path's mark after the name; an open explanation follows a path that changes, and closes
    /// when the mark goes (the call ended or reconnects).
    private func renderPath(_ state: CallState) {
        let badge = CallScreenModel.pathBadge(state)
        pathButton.isHidden = badge == nil
        guard let badge else {
            if !pathSheet.isHidden { closePath() }
            return
        }
        pathButton.setImage(UIImage(systemName: badge == .relayed ? "tortoise.fill" : "bolt.fill"), for: .normal)
        pathButton.accessibilityLabel = CallStrings.text(badge.label)
        pathButton.accessibilityHint = CallStrings.text(CallScreenModel.PathBadge.hint)
        if !pathSheet.isHidden { pathSheet.show(badge, safe: CallScreenModel.safe(state)) }
    }

    @objc private func openPath() {
        guard let badge = CallScreenModel.pathBadge(state) else { return }
        pathSheet.show(badge, safe: CallScreenModel.safe(state))
        pathSheet.isHidden = false
        // Escape from a hardware keyboard: this screen's window takes the keys while it shows
        if let window = view.window, !window.isKeyWindow {
            keyBefore = view.window?.windowScene?.windows.first(where: \.isKeyWindow)
            window.makeKey()
        }
        becomeFirstResponder()
        UIAccessibility.post(notification: .screenChanged, argument: pathSheet.focus)
        holdControls()
    }

    private func closePath() {
        guard !pathSheet.isHidden else { return }
        pathSheet.isHidden = true
        resignFirstResponder()
        keyBefore?.makeKey()
        keyBefore = nil
        UIAccessibility.post(notification: .screenChanged, argument: pathButton.isHidden ? nameLabel : pathButton)
        holdControls()
    }

    @objc private func escapePressed() {
        closePath()
    }

    override var canBecomeFirstResponder: Bool { !pathSheet.isHidden }

    override var keyCommands: [UIKeyCommand]? {
        guard !pathSheet.isHidden else { return nil }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapePressed))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    private func renderPointer(_ state: CallState) {
        if !(state.pointer.allowed && state.peerMedia.screen) { pointerDot.isHidden = true }
    }

    /// A short line over the call (the blur's whole picture, a call-back that could not go out).
    func showHint(_ text: String) {
        loadViewIfNeeded()
        hintLabel.text = text
        hintLabel.isHidden = false
        // The hint is one of the controls: they come back for it to be read
        if autoHide.show(now: CACurrentMediaTime()) { showBars() }
        scheduleHide()
        UIAccessibility.post(notification: .announcement, argument: text)
        hintTimer?.invalidate()
        hintTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.hintLabel.isHidden = true
        }
    }

    // MARK: Full screen and tile

    func apply(mode next: Mode, animated: Bool = false) {
        loadViewIfNeeded()
        let window = view.window as? CallWindow
        if next == .tile, let size = window?.bounds.size, mode == .full {
            // Hidden, the full screen keeps its size: it is not squeezed into the tile's
            zip(fullKept, [size.width, size.height]).forEach { $0.constant = $1 }
        }
        mode = next
        // Made large under the finger that drags it: the drag's end is not told any more
        dragging = false
        NSLayoutConstraint.deactivate(next == .tile ? fullEdges : fullKept)
        NSLayoutConstraint.activate(next == .tile ? fullKept : fullEdges)
        full.isHidden = next != .full
        full.transform = .identity
        tile.isHidden = next != .tile
        window?.turn(small: next == .tile)
        placePictures(state)
        placeWindow(animated: animated)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        let focus: UIView = next == .full ? nameLabel : tile
        UIAccessibility.post(notification: .screenChanged, argument: focus)
        holdControls()
    }

    // MARK: Controls that go over a picture

    /// The views that go while the controls are away; the notices, the captions, the prompt and the
    /// small picture stay.
    private var bars: [UIView] {
        [minimiseButton, flipButton, nameRow, statusLabel, chatsButton, controls, hintLabel]
    }

    /// Whether the controls may go now: the call lets them (a running call over the other side's
    /// picture) and nothing holds them (More's menu, a sheet presented over the screen, the path's
    /// explanation, VoiceOver or Switch Control, the tile).
    private func holdControls() {
        let screenReader = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        let may = ControlsAutoHide.mayHide(callLets: CallScreenModel.controlsMayHide(state), menuOpen: menuOpen,
                                           covered: presentedViewController != nil, explaining: !pathSheet.isHidden,
                                           screenReader: screenReader, fullScreen: mode == .full)
        if autoHide.hold(may, now: CACurrentMediaTime()) { showBars() }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let at = autoHide.hideAt else { return }
        let timer = Timer(timeInterval: max(0, at - CACurrentMediaTime()), repeats: false) { [weak self] _ in self?.hideDue() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func hideDue() {
        // A sheet may have come over the screen since (the route's or the share's picker)
        holdControls()
        if autoHide.due(now: CACurrentMediaTime()) { showBars() }
        scheduleHide()
    }

    /// A touch (the root view's hit test, in the full screen only): away, the controls take no
    /// touch, so a finger is on a picture or a notice and they come back as it lands, not when it
    /// lifts (the owner: "laggy"); shown, their wait starts again.
    private func touched() {
        guard mode == .full else { return }
        holdControls()
        if autoHide.show(now: CACurrentMediaTime()) { showBars() }
        scheduleHide()
    }

    @objc private func accessibilityChanged() {
        holdControls()
    }

    /// Fades the controls to the model's choice (at once with Reduce Motion); away they take no touch
    /// (alpha 0) and the marks show where Minimise was; the small picture may go down to the edge.
    private func showBars() {
        let shown = autoHide.shown
        for bar in bars { bar.accessibilityElementsHidden = !shown }
        let fade = {
            for bar in self.bars { bar.alpha = shown ? 1 : 0 }
            self.marks.alpha = shown ? 0 : 1
        }
        let motion = !UIAccessibility.isReduceMotionEnabled
        if motion {
            // Coming back is quicker than going: they answer the finger at once
            UIView.animate(withDuration: shown ? 0.09 : 0.22, animations: fade)
        } else {
            fade()
        }
        placeLocal(animated: motion)
    }

    /// The window in its place: the whole scene, or the tile's own frame, so that every touch beside
    /// the tile is the app's.
    private func placeWindow(animated: Bool) {
        guard !dragging, let window = view.window as? CallWindow, let area = window.area(keyboard: keyboard) else { return }
        let frame = mode == .full ? area.bounds : tilePlace.frame(size: TilePlace.size(picture: showsTheirPicture), in: area)
        guard window.frame != frame else { return }
        let move = {
            window.frame = frame
            window.layoutIfNeeded()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move)
        } else {
            move()
        }
    }

    /// The other side's camera or shared screen is on and not paused.
    private var showsTheirPicture: Bool {
        (state.peerMedia.camera || state.peerMedia.screen) && !state.audioOnly
    }

    /// The window follows the finger: it moves by what keeps the grabbed place under it.
    @objc private func dragTile(_ pan: UIPanGestureRecognizer) {
        guard mode == .tile, let window = view.window as? CallWindow, let area = window.area(keyboard: keyboard) else { return }
        let finger = pan.location(in: window)
        switch pan.state {
        case .began:
            dragging = true
            grabbed = finger
        case .changed:
            window.frame = TilePlace.dragged(window.frame, x: finger.x - grabbed.x, y: finger.y - grabbed.y, in: area)
        case .ended, .cancelled, .failed:
            dragging = false
            tilePlace.drop(window.frame, in: area)
            placeWindow(animated: true)
        default:
            break
        }
    }

    // MARK: This side's small picture

    /// Its size, and its margin from the screen's edges and from what it keeps clear of.
    private static let localSize = CGSize(width: 92, height: 128)
    private static let localMargin: CGFloat = 12

    /// The two pictures in their places: the other side's big (or in the tile) and this side's
    /// small, or the other way round while swapped (only while both show and nobody points).
    private func placePictures(_ next: CallState) {
        let theirPicture = (next.peerMedia.camera || next.peerMedia.screen) && !next.audioOnly
        let myCamera = next.camera && !next.screen && !next.audioOnly
        if swapped && (mode != .full || !CallScreenModel.canSwap(next)) { swapped = false }
        let remoteHost: UIView = mode == .full ? (swapped ? localBox : remoteBox) : tileVideo
        let remote = engine?.videoView(.remote, fill: CallScreenModel.remoteFills(next, bigPlace: remoteHost === remoteBox))
        if let remote, remote.superview !== remoteHost {
            remoteHost.insertSubview(remote, at: 0)
            remote.translatesAutoresizingMaskIntoConstraints = false
            pin(remote, to: remoteHost)
        }
        remote?.isHidden = !theirPicture
        if myCamera { localView = engine?.videoView(.local, fill: true) }
        // Without a camera it goes back to its own box (hidden with it), never left over their initials
        if let local = localView {
            let localHost: UIView = swapped ? remoteBox : localBox
            if local.superview !== localHost {
                localHost.insertSubview(local, at: 0)
                local.translatesAutoresizingMaskIntoConstraints = false
                pin(local, to: localHost)
            }
        }
        localBox.isHidden = !myCamera || mode != .full
        let canSwap = CallScreenModel.canSwap(next)
        localBox.accessibilityTraits = canSwap ? .button : []
        localBox.accessibilityHint = canSwap ? CallStrings.text("button.swap") : nil
    }

    @objc private func toggleSwap() {
        guard CallScreenModel.canSwap(state) else { return }
        swapped.toggle()
        placePictures(state)
    }

    /// The free area its centre may take: under the name and the clock, above the captions and the
    /// buttons (the screen's bottom edge while they are away).
    private func localLimits() -> (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let size = CallViewController.localSize
        let margin = CallViewController.localMargin
        let insets = full.safeAreaInsets
        let minX = insets.left + margin + size.width / 2
        let maxX = max(minX, full.bounds.width - insets.right - margin - size.width / 2)
        let minY = max(insets.top + 8, statusLabel.frame.maxY + margin) + size.height / 2
        // While the controls are away it may go down to the edge
        var bottom = autoHide.shown ? chatsButton.frame.minY : full.bounds.height - insets.bottom
        if !captionsStack.isHidden { bottom = min(bottom, captionsStack.frame.minY) }
        let maxY = max(minY, bottom - margin - size.height / 2)
        return (minX, maxX, minY, maxY)
    }

    /// In its corner: dragged, it snaps there; it follows a turn of the phone and the buttons.
    private func placeLocal(animated: Bool) {
        guard mode == .full, !draggingLocal, full.bounds.width > 0 else { return }
        let limits = localLimits()
        localX?.constant = localCorner.x < 0.5 ? limits.minX : limits.maxX
        localY?.constant = localCorner.y < 0.5 ? limits.minY : limits.maxY
        if animated {
            UIView.animate(withDuration: 0.25) { self.full.layoutIfNeeded() }
        }
    }

    @objc private func dragLocal(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            draggingLocal = true
        case .changed:
            let limits = localLimits()
            let move = pan.translation(in: full)
            localX?.constant = min(max((localX?.constant ?? 0) + move.x, limits.minX), limits.maxX)
            localY?.constant = min(max((localY?.constant ?? 0) + move.y, limits.minY), limits.maxY)
            pan.setTranslation(.zero, in: full)
        case .ended, .cancelled:
            draggingLocal = false
            let limits = localLimits()
            let corner = CallScreenModel.previewCorner(center: (Double(localX?.constant ?? 0), Double(localY?.constant ?? 0)),
                                                       minX: Double(limits.minX), maxX: Double(limits.maxX),
                                                       minY: Double(limits.minY), maxY: Double(limits.maxY))
            localCorner = CGPoint(x: corner.x, y: corner.y)
            placeLocal(animated: true)
        default:
            break
        }
    }

    /// VoiceOver's "Move to another corner": round the four, clockwise.
    private func moveLocalToNextCorner() {
        switch (localCorner.x >= 0.5, localCorner.y >= 0.5) {
        case (false, false): localCorner = CGPoint(x: 1, y: 0)
        case (true, false): localCorner = CGPoint(x: 1, y: 1)
        case (true, true): localCorner = CGPoint(x: 0, y: 1)
        case (false, true): localCorner = CGPoint(x: 0, y: 0)
        }
        placeLocal(animated: true)
    }

    @objc private func minimise() {
        onMode?(.tile)
    }

    /// VoiceOver's escape (a two-finger scrub), as the button.
    override func accessibilityPerformEscape() -> Bool {
        guard mode == .full, state.phase != .ended else { return false }
        minimise()
        return true
    }

    @objc private func expand() {
        onMode?(.full)
    }

    // MARK: Commands

    @objc private func toggleMic() {
        engine?.setMic(!state.mic)
    }

    @objc private func toggleCamera() {
        engine?.setCamera(!CallScreenModel.cameraSends(state))
    }

    @objc private func flip() {
        engine?.flipCamera()
    }

    /// With a headset or a car there the picker over the button takes a finger's tap; VoiceOver's comes here.
    @objc private func toggleSpeaker() {
        if CallScreenModel.routeChooser(state) { return press(routePicker) }
        engine?.setRoute(state.route == .speaker ? .earpiece : .speaker)
    }

    @objc private func toggleCaptions() {
        engine?.setCaptions(!state.captions.shown)
    }

    @objc private func allowTranscript() {
        engine?.answerTranscript(allow: true)
    }

    @objc private func denyTranscript() {
        engine?.answerTranscript(allow: false)
    }

    @objc private func stopSharing() {
        onStopSharing?()
    }

    @objc private func hangUp() {
        engine?.hangUp()
    }

    @objc private func keepCall() {
        engine?.keepCall()
    }

    @objc private func openInApp() {
        engine?.open()
    }

    @objc private func stopPointing() {
        engine?.stopPointer()
    }

    /// A finger on the other side's picture (or where it would be): pointing on their shared screen
    /// while this side may, else pulling the call down to make it small.
    @objc private func pictureDragged(_ pan: UIPanGestureRecognizer) {
        if state.pointer.allowed, state.peerMedia.screen {
            pointerMoved(pan)
        } else {
            pulled(pan)
        }
    }

    /// The screen follows the finger down, over the app; let go, the call goes small or the screen comes back.
    private func pulled(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: view)
        switch pan.state {
        case .changed:
            guard state.phase != .ended, !UIAccessibility.isReduceMotionEnabled else { return }
            full.transform = CGAffineTransform(translationX: 0, y: SwipeDown.offset(y: moved.y))
        case .ended:
            if state.phase != .ended, SwipeDown.minimises(x: moved.x, y: moved.y, speed: pan.velocity(in: view).y, height: view.bounds.height) {
                minimise()
            } else {
                pullBack()
            }
        case .cancelled, .failed:
            pullBack()
        default:
            break
        }
    }

    private func pullBack() {
        UIView.animate(withDuration: 0.2) { self.full.transform = .identity }
    }

    private func pointerMoved(_ pan: UIPanGestureRecognizer) {
        let now = CACurrentMediaTime()
        // At most 20 moves a second (call-protocol.md 5), the last one always
        guard pan.state == .ended || now - lastPointAt >= 0.05 else { return }
        lastPointAt = now
        point(at: pan.location(in: remoteBox), tap: false)
    }

    @objc private func pointerTapped(_ tap: UITapGestureRecognizer) {
        // Not pointing, the touch itself brought the controls back (touched)
        guard state.pointer.allowed, state.peerMedia.screen else { return }
        point(at: tap.location(in: remoteBox), tap: true)
    }

    private func point(at touch: CGPoint, tap: Bool) {
        guard let place = CallScreenModel.pointerPlace(touch: touch, view: remoteBox.bounds.size, video: engine?.remoteVideoSize) else { return }
        engine?.point(x: Double(place.x), y: Double(place.y), tap: tap)
        pointerDot.center = CallScreenModel.pointerSpot(place, view: remoteBox.bounds.size, video: engine?.remoteVideoSize)
        pointerDot.isHidden = false
        remoteBox.bringSubviewToFront(pointerDot)
    }

    // MARK: Helpers

    private static func roundButton() -> UIButton {
        makeRound(UIButton(type: .system))
    }

    private static func makeRound<Button: UIButton>(_ button: Button) -> Button {
        button.backgroundColor = UIColor(white: 1, alpha: 0.18)
        button.tintColor = .white
        button.layer.cornerRadius = 26
        button.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold), forImageIn: .normal)
        return button
    }

    /// A small round mark over the picture (a crossed-out microphone or camera).
    private static func mark(_ symbol: String) -> UIImageView {
        let mark = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.contentMode = .center
        mark.tintColor = .white
        mark.backgroundColor = UIColor(white: 0, alpha: 0.4)
        mark.layer.cornerRadius = 16
        mark.clipsToBounds = true
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 32),
            mark.heightAnchor.constraint(equalToConstant: 32)
        ])
        return mark
    }

    /// An active switch shows white with a dark sign (a muted microphone, the speaker on).
    private func style(_ button: UIButton, active: Bool, symbol: String, label: String, on: Bool) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.backgroundColor = active ? .white : UIColor(white: 1, alpha: 0.18)
        button.tintColor = active ? CallViewController.background : .white
        button.accessibilityLabel = label
        button.accessibilityValue = CallStrings.text(on ? "on" : "off")
    }

    private func pin(_ inner: UIView, to outer: UIView) {
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
            inner.topAnchor.constraint(equalTo: outer.topAnchor),
            inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor)
        ])
    }

    /// Their name, with a crossed-out microphone after it while they are muted (the notice says it in words).
    static func name(_ name: String, muted: Bool, font: UIFont, color: UIColor) -> NSAttributedString {
        let text = NSMutableAttributedString(string: name, attributes: [.font: font, .foregroundColor: color])
        guard muted, let mark = UIImage(systemName: "mic.slash.fill", withConfiguration: UIImage.SymbolConfiguration(font: font))?
            .withTintColor(color, renderingMode: .alwaysOriginal) else { return text }
        let attachment = NSTextAttachment()
        attachment.image = mark
        text.append(NSAttributedString(string: " ", attributes: [.font: font]))
        text.append(NSAttributedString(attachment: attachment))
        return text
    }

    static func initials(of name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

/// The call's root view: it tells the screen of every touch (the controls' wait starts again).
final class CallRootView: UIView {
    var onTouch: (() -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches { onTouch?() }
        return super.hitTest(point, with: event)
    }
}

/// The path's explanation over the call screen: its title, its words and Close, on a card at the
/// bottom; a tap outside the card, VoiceOver's escape and Escape (the screen's key command) close it
/// too. Laid out from the language's direction (Arabic from the right).
final class PathSheet: UIView {
    var onClose: (() -> Void)?
    private let card = UIStackView()
    private let title = UILabel()
    private let body = UILabel()
    private let close = UIButton(type: .system)

    /// Where VoiceOver starts reading.
    var focus: UIView { title }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor(white: 0, alpha: 0.45)
        isHidden = true
        accessibilityViewIsModal = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))

        card.translatesAutoresizingMaskIntoConstraints = false
        card.axis = .vertical
        card.alignment = .fill
        card.spacing = 10
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 18, bottom: 10, trailing: 18)
        card.backgroundColor = UIColor(white: 0.12, alpha: 0.98)
        card.layer.cornerRadius = 16
        title.font = .preferredFont(forTextStyle: .headline)
        title.accessibilityTraits = .header
        body.font = .preferredFont(forTextStyle: .body)
        for label in [title, body] {
            label.textColor = .white
            label.numberOfLines = 0
            label.textAlignment = .natural
            label.adjustsFontForContentSizeCategory = true
        }
        close.setTitle(CallStrings.text(CallScreenModel.PathBadge.close), for: .normal)
        close.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        close.titleLabel?.adjustsFontForContentSizeCategory = true
        close.tintColor = .white
        close.contentHorizontalAlignment = .trailing
        close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        [title, body, close].forEach(card.addArrangedSubview)
        addSubview(card)

        let safe = safeAreaLayoutGuide
        let wide = card.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            card.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
            card.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 16),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
            wide
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// `safe`: what is known of whom the path leads to; nothing is said of a connection that was not checked.
    func show(_ badge: CallScreenModel.PathBadge, safe: CallText?) {
        title.text = CallStrings.text(badge.title)
        body.text = [badge.body, safe].compactMap { $0.map(CallStrings.text) }.joined(separator: "\n\n")
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard !card.frame.contains(tap.location(in: self)) else { return }
        onClose?()
    }

    @objc private func closeTapped() {
        onClose?()
    }

    override func accessibilityPerformEscape() -> Bool {
        onClose?()
        return true
    }
}

/// More's button: says when its menu opens and closes (the call screen's controls stay while it shows).
final class MenuButton: UIButton {
    var onMenu: ((Bool) -> Void)?

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenu?(true)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willEndFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenu?(false)
    }
}

/// A label with room around its text (the notices' pills).
final class PaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let inner = super.textRect(forBounds: bounds.inset(by: insets), limitedToNumberOfLines: numberOfLines)
        return inner.inset(by: UIEdgeInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right))
    }
}
