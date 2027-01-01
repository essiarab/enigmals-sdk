package com.essiarab.enigmals.callscreen

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.KeyguardManager
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Rect
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Rational
import android.view.KeyEvent
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.Space
import android.widget.TextView
import android.widget.Toast
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.CallEngineApi
import com.essiarab.enigmals.core.CallState
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.Phase
import com.essiarab.enigmals.core.Route
import com.essiarab.enigmals.ui.CallVideo
import com.essiarab.enigmals.callscreen.R
import com.essiarab.enigmals.service.CallService
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * The native call screen (docs/design/app-shell-calls.md 5 and 9): full screen and over the lock
 * screen, as WhatsApp's. It rings (Answer, Decline), shows a voice call (the other person's initial,
 * the clock) and a video call (their picture whole, this side's small, which can be dragged to any
 * corner and tapped to swap the two), and has the buttons of a browser call in one row, as the web's
 * call window: microphone, camera, flip (the sound output while no camera sends), More and hang up;
 * More opens a sheet with the rest: the sound output, screen share, blur, captions, their translation,
 * audio only, Add someone, the conversation and the pointer. It shows the notices
 * a call screen MUST show (captions on, the assistant on, a relay's limit, "Are you still there?",
 * the other side away or on another call) and the last caption lines of each side. A video call
 * floats as picture in picture when the person leaves it. "Open chats" (over the buttons, and first
 * in More), the arrow and a pull down bring the app to the front with the call small over it: a video
 * call floats, a voice call goes on behind its notification. Over the other side's picture the name, the clock and the
 * buttons go after a few seconds without a touch, as WhatsApp's, and a tap on the picture brings
 * them back (ControlsAutoHide); the notices, the captions and this side's small picture stay.
 *
 * It reads the running engine (CallService.engine) and holds no call state of its own: the engine
 * starts it, without extras, for a ring or an answer, and the screen closes once the call ended and
 * said why. A debug build also opens it on a fake engine (`--es fake <scenario>`, FakeCallEngine) to
 * be built and looked at before the engine runs.
 */
class CallActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var engine: CallEngineApi
    private var incoming = false
    private var closing = false
    private var inPip = false
    private var proximity: PowerManager.WakeLock? = null
    private var last: CallState = CallState()
    private var spec: CallScreenSpec? = null
    private var overPicture = false
    private val toggles = mutableListOf<Control>()
    /** The More sheet's controls in their order, and those it shows now (in rows of [SHEET_COLUMNS]). */
    private val sheetControls = mutableListOf<Control>()
    private var sheetShown: List<Control> = emptyList()
    private var sheetOpen = false
    private var backCallback: Any? = null
    /** The path badge's explanation is open, and the path it explains. */
    private var pathOpen = false
    private var pathShown: PathUi? = null
    private var safeShown = false
    private var pathBackCallback: Any? = null
    /** The system bars and cutout the screen keeps clear of. */
    private var bars: Insets = Insets.NONE
    /** The small picture's corner, for the rest of the call; swapped: it shows the other side. */
    private lateinit var corner: PreviewCorner
    private var swapped = false
    private var dragging = false
    private var dragFrom = floatArrayOf(0f, 0f, 0f, 0f)
    private var dragMoved = false
    /** The name, the clock and the buttons go after a while over a picture (ControlsAutoHide). */
    private lateinit var autoHide: ControlsAutoHide
    private var accessibility: AccessibilityManager? = null
    private val screenReaderChanged = AccessibilityManager.TouchExplorationStateChangeListener { holdControls() }
    private var windowFocused = false
    /** The bars' views with the visibility the call wants for each, and how much they show (0 away, 1 shown). */
    private val barWanted = LinkedHashMap<View, Int>()
    private var barsAlpha = 1f
    private var barsFade: ValueAnimator? = null

    private lateinit var title: TextView
    private lateinit var status: TextView
    private lateinit var notices: LinearLayout
    private lateinit var avatar: TextView
    private lateinit var captions: LinearLayout
    private lateinit var banner: View
    private lateinit var bannerText: TextView
    private lateinit var bannerButton: Button
    private lateinit var remoteVideo: FrameLayout
    private lateinit var localVideo: FrameLayout
    private lateinit var pointerLayer: PointerLayer
    private lateinit var inactivity: View
    private lateinit var inactivityText: TextView
    private lateinit var titleRow: View
    private lateinit var pathBadge: ImageButton
    private lateinit var pathScrim: View
    private lateinit var pathSheet: View
    private lateinit var pathTitle: TextView
    private lateinit var pathBody: TextView
    private lateinit var minimise: View
    private lateinit var chats: View
    private lateinit var chatsButton: Control
    private lateinit var swipe: SwipeDown
    private lateinit var marks: View
    private lateinit var markMuted: View
    private lateinit var markCamera: View
    private lateinit var content: View
    private lateinit var moreScrim: View
    private lateinit var moreSheet: View
    private lateinit var moreGrid: LinearLayout
    private lateinit var mainRow: LinearLayout
    private lateinit var ringRow: LinearLayout

    private lateinit var mic: Control
    private lateinit var camera: Control
    private lateinit var route: Control
    private lateinit var flip: Control
    private lateinit var blur: Control
    private lateinit var share: Control
    private lateinit var captionsButton: Control
    private lateinit var translate: Control
    private lateinit var audioOnly: Control
    private lateinit var pointer: Control
    private lateinit var addSomeone: Control
    private lateinit var conversation: Control
    private lateinit var more: Control
    private lateinit var transcriptButton: Control
    private lateinit var refuseButton: Control
    private lateinit var answerButton: Control
    private lateinit var question: View
    private lateinit var questionText: TextView

    private val tick = object : Runnable {
        override fun run() {
            showClock()
            main.postDelayed(this, 1000)
        }
    }

    private val hideTick = Runnable {
        if (autoHide.due(now())) showBars()
        scheduleHide()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val running = engineToShow()
        if (running == null) {
            finish()
            return
        }
        engine = running
        incoming = engine.state.value.phase == Phase.INCOMING_RINGING
        // Answer on the ring's notification opens this screen first: Android 14 gives the call
        // service the microphone only while a screen of the app is visible
        if (savedInstanceState == null && intent.getBooleanExtra(CallService.EXTRA_ANSWER, false)) engine.answer()
        showOverLockScreen()
        setTitle(screenTitle)
        setContentView(R.layout.enigmals_activity_call)
        // The screen's name for a screen reader, with the app's name (a layout's attribute cannot take it)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) findViewById<View>(R.id.callRoot).accessibilityPaneTitle = screenTitle
        corner = PreviewCorner.start(resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL)
        bindViews()
        makeAutoHide()
        edgeToEdge()
        makeControls()
        makeLocalMovable()
        (engine as? CallVideo)?.bindVideo(remoteVideo, localVideo)
        scope.launch { engine.state.collect { render(it) } }
        if (!isFake()) {
            // The call service lets the engine go when the call is over: the screen goes with it
            scope.launch { CallService.engine.collect { if (it !== engine) close() } }
        }
    }

    /** The app's name, as the sentences that name it take it (the configuration's brand). */
    private val appName: String by lazy { Enigmals.config(this).brand.appName }

    /** "<app> call": the screen's title. */
    private val screenTitle: String by lazy { getString(R.string.enigmals_callScreenTitle, appName) }

    /**
     * The engine of the running call, or (a debuggable build of the app only) a fake one the intent
     * names. The app's flag, not a library's BuildConfig.DEBUG (always false in a published library).
     */
    private fun engineToShow(): CallEngineApi? {
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            intent.getStringExtra(FakeCallEngine.EXTRA)?.let { return FakeCallEngine.scenario(this, it) }
        }
        return CallService.engine.value
    }

    private fun isFake(): Boolean = engine is FakeCallEngine

    private fun showOverLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun bindViews() {
        title = findViewById(R.id.callTitle)
        status = findViewById(R.id.callStatus)
        notices = findViewById(R.id.notices)
        question = findViewById(R.id.transcriptQuestion)
        questionText = findViewById(R.id.transcriptQuestionText)
        findViewById<View>(R.id.transcriptAllow).setOnClickListener { engine.answerTranscript(true) }
        findViewById<View>(R.id.transcriptDeny).setOnClickListener { engine.answerTranscript(false) }
        avatar = findViewById(R.id.avatar)
        captions = findViewById(R.id.captions)
        banner = findViewById(R.id.banner)
        bannerText = findViewById(R.id.bannerText)
        bannerButton = findViewById(R.id.bannerButton)
        remoteVideo = findViewById(R.id.remoteVideo)
        localVideo = findViewById(R.id.localVideo)
        pointerLayer = findViewById(R.id.pointerLayer)
        inactivity = findViewById(R.id.inactivity)
        inactivityText = findViewById(R.id.inactivityText)
        titleRow = findViewById(R.id.titleRow)
        pathBadge = findViewById(R.id.pathBadge)
        pathScrim = findViewById(R.id.pathScrim)
        pathSheet = findViewById(R.id.pathSheet)
        pathTitle = findViewById(R.id.pathTitle)
        pathBody = findViewById(R.id.pathBody)
        minimise = findViewById(R.id.minimise)
        marks = findViewById(R.id.marks)
        markMuted = findViewById(R.id.markMuted)
        markCamera = findViewById(R.id.markCamera)
        for (mark in listOf(markMuted, markCamera)) (mark as ImageView).imageTintList = getColorStateList(R.color.enigmals_callOnVideo)
        content = findViewById(R.id.callContent)
        moreScrim = findViewById(R.id.moreScrim)
        moreSheet = findViewById(R.id.moreSheet)
        moreGrid = findViewById(R.id.moreGrid)
        mainRow = findViewById(R.id.mainRow)
        ringRow = findViewById(R.id.ringRow)
        minimise.setOnClickListener { minimiseCall() }
        chats = findViewById(R.id.callChats)
        chats.setOnClickListener { minimiseCall() }
        swipe = SwipeDown(resources.displayMetrics.density)
        (minimise as ImageButton).imageTintList = getColorStateList(R.color.enigmals_callControlIcon)
        findViewById<View>(R.id.keepCall).setOnClickListener { engine.keepCall() }
        // A tap outside the sheet closes it; one on the sheet stays there
        moreScrim.setOnClickListener { closeMore() }
        findViewById<View>(R.id.moreDone).setOnClickListener { closeMore() }
        // The path badge opens its explanation; Close or a tap outside closes it, one on it stays
        pathBadge.setOnClickListener { openPath() }
        pathScrim.setOnClickListener { closePath() }
        findViewById<View>(R.id.pathClose).setOnClickListener { closePath() }
        pointerLayer.onPoint = { x, y, tap -> engine.point(x, y, tap) }
    }

    /**
     * The name, the clock and the buttons go after a while over the other side's picture: the wait is
     * the phone's "time to take action" where it asks for longer (Android 10+); a tap on the picture
     * brings them back or sends them away; TalkBack keeps them (it reads them).
     */
    private fun makeAutoHide() {
        val manager = getSystemService(AccessibilityManager::class.java)
        accessibility = manager
        val wait = if (manager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            manager.getRecommendedTimeoutMillis(ControlsAutoHide.HIDE_AFTER_MS.toInt(), AccessibilityManager.FLAG_CONTENT_ICONS or AccessibilityManager.FLAG_CONTENT_CONTROLS).toLong()
        } else {
            ControlsAutoHide.HIDE_AFTER_MS
        }
        autoHide = ControlsAutoHide(wait)
        manager?.addTouchExplorationStateChangeListener(screenReaderChanged)
        // A keyboard's or a switch's focus on a control holds them
        window.decorView.viewTreeObserver.addOnGlobalFocusChangeListener { _, _ -> holdControls() }
        // TalkBack has no use for the picture (the controls stay while it runs)
        remoteVideo.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        setBar(title, View.VISIBLE)
        setBar(status, View.VISIBLE)
    }

    /** Target 36 draws behind the bars: the content and the sheet keep clear of them and of a display cutout. */
    private fun edgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val padH = content.paddingStart
        val padV = content.paddingTop
        val sheetH = moreSheet.paddingStart
        val sheetTop = moreSheet.paddingTop
        val sheetBottom = moreSheet.paddingBottom
        ViewCompat.setOnApplyWindowInsetsListener(content) { view, insets ->
            bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            view.setPadding(padH + bars.left, padV + bars.top, padH + bars.right, padV + bars.bottom)
            moreSheet.setPadding(sheetH + bars.left, sheetTop, sheetH + bars.right, sheetBottom + bars.bottom)
            insets
        }
        // The small picture follows whatever moves around it: the buttons, captions, the sheet, a turn of the phone
        val follow = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> if (!dragging) placeLocal(animate = false) }
        content.addOnLayoutChangeListener(follow)
        moreSheet.addOnLayoutChangeListener(follow)
    }

    /**
     * A button of the call screen (call_control.xml): a round icon, its name under it, on or off. One
     * of the More sheet ([inSheet], made without a parent: the sheet's rows take it) is drawn on the
     * sheet, never over the picture.
     */
    private inner class Control(parent: ViewGroup?, icon: Int, label: Int, var inSheet: Boolean = false, onClick: () -> Unit) {
        init {
            toggles += this
            if (inSheet) sheetControls += this
        }

        // Every row is a LinearLayout: the main row gives the button its share of the width
        val view: View = LayoutInflater.from(this@CallActivity).inflate(R.layout.enigmals_call_control, mainRow, false)
        val button: ImageButton = view.findViewById(R.id.controlButton)
        val text: TextView = view.findViewById(R.id.controlLabel)

        init {
            set(icon, label)
            paint(false)
            button.setOnClickListener { onClick() }
            parent?.addView(view)
        }

        private var active = false

        /** Over a picture the buttons are a dark veil with white icons and white names; on, they are white. */
        fun paint(active: Boolean = this.active) {
            this.active = active
            val picture = overPicture && !inSheet
            val (background, icon) = when {
                active && picture -> R.drawable.enigmals_round_control_video_on to R.color.enigmals_callVideoActiveIcon
                active -> R.drawable.enigmals_round_control_active to R.color.enigmals_callControlActiveIcon
                picture -> R.drawable.enigmals_round_control_video to R.color.enigmals_callOnVideo
                else -> R.drawable.enigmals_round_control to R.color.enigmals_callControlIcon
            }
            button.setBackgroundResource(background)
            button.imageTintList = getColorStateList(icon)
            paintLabel(text, picture)
        }

        fun set(icon: Int, label: Int) {
            button.setImageResource(icon)
            button.contentDescription = getString(label)
            text.setText(label)
        }

        /** A switch's state: highlighted while on; TalkBack says "On" or "Off". */
        fun on(value: Boolean) {
            paint(value)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) button.stateDescription = getString(if (value) R.string.enigmals_callOn else R.string.enigmals_callOff)
        }

        fun show(visible: Boolean) {
            view.visibility = if (visible) View.VISIBLE else View.GONE
        }
    }

    private fun makeControls() {
        // One row, as the web's call window: microphone, camera, flip (or the sound output), More, hang up
        mic = Control(mainRow, R.drawable.enigmals_ic_call_mic, R.string.enigmals_callMicrophone) { engine.setMic(!last.mic) }
        camera = Control(mainRow, R.drawable.enigmals_ic_call_video, R.string.enigmals_callCamera) { engine.setCamera(spec?.cameraSends != true) }
        flip = Control(mainRow, R.drawable.enigmals_ic_call_flip, R.string.enigmals_callFlip) { engine.flipCamera() }
        more = Control(mainRow, R.drawable.enigmals_ic_call_more, R.string.enigmals_callMore) { openMore() }
        // First, the way to the app's chats: people look for it here (the button over the row does the same)
        chatsButton = Control(null, R.drawable.enigmals_ic_call_chats, R.string.enigmals_callOpenChats, inSheet = true) {
            closeMore()
            minimiseCall()
        }
        // The sheet, in the web's order; the sound output moves to the row while no camera sends (placeRoute)
        route = Control(null, R.drawable.enigmals_ic_call_speaker, R.string.enigmals_callSpeaker, inSheet = true) { chooseRoute() }
        share = Control(null, R.drawable.enigmals_ic_call_screen, R.string.enigmals_callShareScreen, inSheet = true) { toggleShare() }
        blur = Control(null, R.drawable.enigmals_ic_call_blur, R.string.enigmals_callBlur, inSheet = true) { engine.setBlur(!last.blur) }
        captionsButton = Control(null, R.drawable.enigmals_ic_call_captions, R.string.enigmals_callCaptions, inSheet = true) { engine.setCaptions(!last.captions.shown) }
        translate = Control(null, R.drawable.enigmals_ic_call_translate, R.string.enigmals_callTranslate, inSheet = true) { engine.setTranslation(!last.captions.translation) }
        audioOnly = Control(null, R.drawable.enigmals_ic_call_video_off, R.string.enigmals_callAudioOnly, inSheet = true) { engine.setAudioOnly(!last.audioOnly) }
        addSomeone = Control(null, R.drawable.enigmals_ic_call_add, R.string.enigmals_callAddSomeone, inSheet = true) {
            closeMore()
            engine.addSomeone()
        }
        conversation = Control(null, R.drawable.enigmals_ic_call_chat, R.string.enigmals_callOpenChat, inSheet = true) {
            closeMore()
            engine.open()
        }
        // AI on the phone: a transcript kept here (everyone is asked), and a refusal of captions of this person's voice
        transcriptButton = Control(null, R.drawable.enigmals_ic_call_transcript, R.string.enigmals_callTranscriptKeep, inSheet = true) { engine.setTranscript(spec?.keepingTranscript != true) }
        refuseButton = Control(null, R.drawable.enigmals_ic_call_captions, R.string.enigmals_callCaptionsRefuse, inSheet = true) { engine.refuseCaptions(spec?.refusingCaptions != true) }
        // The answer to the other side's transcript, changed or taken back at any time (review A-4)
        answerButton = Control(null, R.drawable.enigmals_ic_call_transcript, R.string.enigmals_callTranscriptAllowTheirs, inSheet = true) { engine.answerTranscript(spec?.allowingTheirs != true) }
        pointer = Control(null, R.drawable.enigmals_ic_call_pointer, R.string.enigmals_callPointerAsk, inSheet = true) {
            closeMore()
            engine.askPointer()
        }
        val hangUp = Control(mainRow, R.drawable.enigmals_ic_call_hang_up, R.string.enigmals_callHangUp) { engine.hangUp() }
        hangUp.button.setBackgroundResource(R.drawable.enigmals_round_decline)
        hangUp.button.imageTintList = getColorStateList(R.color.enigmals_callOnVideo)
        val decline = Control(ringRow, R.drawable.enigmals_ic_call_hang_up, R.string.enigmals_callDecline) { engine.decline() }
        decline.button.setBackgroundResource(R.drawable.enigmals_round_decline)
        val answer = Control(ringRow, R.drawable.enigmals_ic_call_phone, R.string.enigmals_callAnswer) { engine.answer() }
        answer.button.setBackgroundResource(R.drawable.enigmals_round_answer)
        // Hang up, Decline and Answer keep their colours over a picture
        toggles -= listOf(hangUp, decline, answer)
        for (ring in listOf(decline, answer)) {
            ring.button.layoutParams = ring.button.layoutParams.apply { width = dp(72); height = dp(72) }
            ring.button.imageTintList = getColorStateList(R.color.enigmals_callOnVideo)
            ring.text.textSize = 14f
        }
    }

    private fun render(state: CallState) {
        val before = last
        last = state
        // Asked to point and not let: the other side declined or did not answer
        if (before.pointer.asked && !before.pointer.allowed && !state.pointer.asked && state.peerMedia.screen && state.phase == Phase.IN_CALL) {
            Toast.makeText(this, getString(R.string.enigmals_callPointerDeclined, state.peer?.name ?: ""), Toast.LENGTH_LONG).show()
        }
        val s = CallScreenModel.spec(state, incoming, screenTitle, appName)
        spec = s
        if (s.ended != null || (state.phase == Phase.ENDED)) {
            endWith(s.ended)
            return
        }
        title.text = s.title
        // Their microphone off: a crossed-out microphone after their name (the notice says it in words)
        title.setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, if (s.peerMuted) R.drawable.enigmals_ic_call_mic_off else 0, 0)
        avatar.text = initialOf(s.title)
        avatar.visibility = if (s.avatar) View.VISIBLE else View.INVISIBLE
        remoteVideo.visibility = if (s.remoteVideo) View.VISIBLE else View.GONE
        // Swapped only while both pictures show; picture in picture shows the other side alone
        if (swapped && (!s.canSwap || inPip)) swap(false)
        localVideo.isClickable = s.canSwap
        ViewCompat.replaceAccessibilityAction(localVideo, AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_CLICK, if (s.canSwap) getString(R.string.enigmals_callSwapPictures) else null, null)
        placeLocal(animate = false)
        // The small picture sits top end: the name and the clock keep clear of it, on both sides
        val clear = if (s.localVideo) dp(LOCAL_CLEARANCE_DP) else 0
        titleRow.setPaddingRelative(clear, 0, clear, 0)
        status.setPaddingRelative(clear, 0, clear, 0)
        notices.setPaddingRelative(0, 0, clear, 0)
        onPicture(s.remoteVideo)
        showPath(s.path, s.safe)
        showStatus(s)
        showNotices(s)
        showCaptions(s)
        showBanner(s)
        showInactivity(s)

        ringRow.visibility = if (s.ringing) View.VISIBLE else View.GONE
        setBar(mainRow, if (s.controls) View.VISIBLE else View.GONE)
        if (sheetOpen && (!s.controls || inPip)) closeMore()
        if (pathOpen && (s.path == null || inPip)) closePath()
        setBar(minimise, if (s.controls) View.VISIBLE else View.INVISIBLE)
        setBar(chats, if (s.controls) View.VISIBLE else View.GONE)

        mic.set(if (state.mic) R.drawable.enigmals_ic_call_mic else R.drawable.enigmals_ic_call_mic_off, R.string.enigmals_callMicrophone)
        mic.on(!state.mic)
        // In voice only the camera sends no picture: shown off, a tap turns the video back on
        camera.set(if (s.cameraSends) R.drawable.enigmals_ic_call_video else R.drawable.enigmals_ic_call_video_off, R.string.enigmals_callCamera)
        camera.on(s.cameraSends)
        showRoute(state)
        placeRoute(s.routeInMainRow)
        flip.show(s.canFlip)
        blur.on(state.blur)
        share.set(R.drawable.enigmals_ic_call_screen, if (state.screen) R.string.enigmals_callStopShare else R.string.enigmals_callShareScreen)
        share.on(state.screen)
        captionsButton.on(state.captions.shown)
        translate.on(state.captions.translation)
        transcriptButton.on(s.keepingTranscript)
        refuseButton.on(s.refusingCaptions)
        answerButton.on(s.allowingTheirs)
        showQuestion(s)
        // The other side stopped keeping a transcript: said once
        if (state.peer != null && before.ai.keptBy.any { it != "me" } && state.ai.keptBy.none { it != "me" } && state.phase == Phase.IN_CALL) {
            Toast.makeText(this, getString(R.string.enigmals_callTranscriptStopped, state.peer?.name ?: ""), Toast.LENGTH_LONG).show()
        }
        audioOnly.set(R.drawable.enigmals_ic_call_video_off, if (state.audioOnly) R.string.enigmals_callAudioOnlyBack else R.string.enigmals_callAudioOnly)
        audioOnly.on(state.audioOnly)
        showSheet(
            listOfNotNull(
                chatsButton,
                route.takeIf { !s.routeInMainRow },
                share,
                blur.takeIf { s.canBlur },
                captionsButton,
                translate.takeIf { state.captions.shown },
                transcriptButton.takeIf { s.aiControls },
                answerButton.takeIf { s.answerControl },
                refuseButton.takeIf { s.refuseControl },
                audioOnly.takeIf { s.video },
                addSomeone.takeIf { s.canAddSomeone },
                conversation,
                pointer.takeIf { s.pointer == PointerUi.ASK },
            ),
        )
        pointerLayer.visibility = if (s.pointer == PointerUi.POINTING) View.VISIBLE else View.GONE
        if (s.pointer != PointerUi.POINTING) pointerLayer.clear()
        holdProximity(state)
        showMarks()
        holdControls()
        if (s.clockSince != null) {
            main.removeCallbacks(tick)
            main.post(tick)
        } else {
            main.removeCallbacks(tick)
        }
    }

    /** Over the other side's picture the words turn white on a shadow, as WhatsApp's do. */
    private fun onPicture(picture: Boolean) {
        setBar(findViewById(R.id.scrimTop), if (picture && !inPip) View.VISIBLE else View.GONE)
        setBar(findViewById(R.id.scrimBottom), if (picture && !inPip) View.VISIBLE else View.GONE)
        if (picture != overPicture) {
            overPicture = picture
            toggles.forEach { it.paint() }
        }
        val primary = getColor(if (picture) R.color.enigmals_callOnVideo else R.color.enigmals_callText)
        val secondary = getColor(if (picture) R.color.enigmals_callOnVideo else R.color.enigmals_callTextSecondary)
        val shadow = if (picture) dp(3).toFloat() else 0f
        title.setTextColor(primary)
        title.setShadowLayer(shadow, 0f, 0f, 0x80000000.toInt())
        title.compoundDrawableTintList = ColorStateList.valueOf(primary)
        // The path's badge in the name's colour: its shape says the path, never the colour alone
        pathBadge.imageTintList = ColorStateList.valueOf(primary)
        status.setTextColor(secondary)
        status.setShadowLayer(shadow, 0f, 0f, 0x80000000.toInt())
        // Hang up keeps its colours, its name follows the picture as the others' do
        for (i in 0 until mainRow.childCount) paintLabel(mainRow.getChildAt(i).findViewById(R.id.controlLabel), picture)
    }

    private fun paintLabel(label: TextView, picture: Boolean) {
        label.setTextColor(getColor(if (picture) R.color.enigmals_callOnVideo else R.color.enigmals_callText))
        label.setShadowLayer(if (picture) dp(3).toFloat() else 0f, 0f, 0f, 0x80000000.toInt())
    }

    // ---- the controls that go over a picture ----

    /**
     * Whether the name, the clock and the buttons may go now: the call lets them (a running call over
     * the other side's picture) and nothing on the screen holds them (the More sheet, a dialog or a
     * system sheet over the screen, TalkBack, a keyboard's focus on a control, picture in picture).
     */
    private fun holdControls() {
        if (!this::autoHide.isInitialized || closing) return
        val s = spec ?: return
        val may = ControlsAutoHide.mayHide(
            callLets = s.controlsMayHide,
            sheetOpen = sheetOpen,
            covered = !windowFocused,
            screenReader = accessibility?.isTouchExplorationEnabled == true,
            focused = !content.isInTouchMode && content.findFocus() != null,
            inPip = inPip,
            pathSheetOpen = pathOpen,
        )
        if (autoHide.hold(may, now())) showBars()
        scheduleHide()
    }

    private fun scheduleHide() {
        main.removeCallbacks(hideTick)
        autoHide.hideAt?.let { main.postAtTime(hideTick, it) }
    }

    /** A view of the bars as the call wants it ([wanted]: VISIBLE, INVISIBLE or GONE), away while the controls are. */
    private fun setBar(view: View, wanted: Int) {
        barWanted[view] = wanted
        applyBar(view, wanted)
    }

    /** Away, a view keeps its place but takes no touch (INVISIBLE); on the way, it fades. */
    private fun applyBar(view: View, wanted: Int) {
        view.visibility = if (wanted == View.VISIBLE && barsAlpha == 0f) View.INVISIBLE else wanted
        view.alpha = barsAlpha
    }

    /** Fades the bars to the model's choice; with the phone's animations off they go and come at once. */
    private fun showBars() {
        val to = if (autoHide.shown) 1f else 0f
        barsFade?.cancel()
        barsFade = null
        if (barsAlpha == to) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !ValueAnimator.areAnimatorsEnabled()) {
            setBarsAlpha(to)
            return
        }
        barsFade = ValueAnimator.ofFloat(barsAlpha, to).apply {
            duration = if (to == 1f) SHOW_MS else FADE_MS
            addUpdateListener { setBarsAlpha(it.animatedValue as Float) }
            start()
        }
    }

    private fun setBarsAlpha(alpha: Float) {
        val wasAway = barsAlpha == 0f
        barsAlpha = alpha
        barWanted.forEach { (view, wanted) -> applyBar(view, wanted) }
        showMarks()
        // The small picture may go down to the edge while the buttons are away, and back up with them
        if (wasAway != (alpha == 0f)) placeLocal(animate = true)
    }

    /** While the controls are away the other side's muted microphone and this side's camera off still show. */
    private fun showMarks() {
        val muted = spec?.peerMuted == true
        val cameraOff = !last.camera
        markMuted.visibility = if (muted) View.VISIBLE else View.GONE
        markCamera.visibility = if (cameraOff) View.VISIBLE else View.GONE
        marks.visibility = if (barsAlpha < 1f && (muted || cameraOff) && !closing) View.VISIBLE else View.GONE
        marks.alpha = 1f - barsAlpha
    }

    /** Any touch while the controls show starts their wait again (a button, a drag of the small picture). */
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        // Someone is there: the rule of five silent minutes
        if (ev.actionMasked == MotionEvent.ACTION_DOWN && this::engine.isInitialized) engine.activity()
        if (ev.actionMasked == MotionEvent.ACTION_DOWN && this::autoHide.isInitialized) {
            // Away, the controls take no touch, so a finger is on a picture (theirs or the small
            // one) or a notice: they come back as it lands, not when it lifts (the owner: "laggy")
            if (autoHide.show(now())) showBars()
            scheduleHide()
        }
        pull(ev)
        return super.dispatchTouchEvent(ev)
    }

    /** A pull down on the call makes it small (SwipeDown): not from the small picture, over a sheet, while pointing or ringing. */
    private fun pull(ev: MotionEvent) {
        if (!this::swipe.isInitialized) return
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val s = spec
                val free = s != null && s.controls && s.pointer != PointerUi.POINTING && !closing && !sheetOpen && !pathOpen
                swipe.down(ev.rawX, ev.rawY, ev.eventTime, free && !on(localVideo, ev) && ev.y > bars.top)
            }
            MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_CANCEL -> swipe.cancel()
            MotionEvent.ACTION_UP -> if (swipe.up(ev.rawX, ev.rawY, ev.eventTime, window.decorView.height)) minimiseCall()
        }
    }

    private fun on(view: View, ev: MotionEvent): Boolean {
        val place = Rect()
        return view.visibility == View.VISIBLE && view.getGlobalVisibleRect(place) && place.contains(ev.x.toInt(), ev.y.toInt())
    }

    /** A key brings the controls back (a keyboard or a switch has nothing to reach while they are away). */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // A hardware keyboard's Escape closes the path's explanation, as Close does
        if (pathOpen && event.keyCode == KeyEvent.KEYCODE_ESCAPE) {
            if (event.action == KeyEvent.ACTION_UP) closePath()
            return true
        }
        if (event.action == KeyEvent.ACTION_DOWN && this::autoHide.isInitialized) {
            if (autoHide.show(now())) showBars()
            scheduleHide()
        }
        return super.dispatchKeyEvent(event)
    }

    /** A dialog (the sound output's choice) or a system sheet over the screen holds the controls. */
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        windowFocused = hasFocus
        holdControls()
    }

    private fun now(): Long = SystemClock.uptimeMillis()

    // ---- the More sheet ----

    /** The sound output sits third in the row while no camera sends (a voice call), else in the sheet. */
    private fun placeRoute(inRow: Boolean) {
        val inRowNow = route.view.parent === mainRow
        if (inRow == inRowNow) return
        (route.view.parent as? ViewGroup)?.removeView(route.view)
        route.inSheet = !inRow
        if (inRow) {
            mainRow.addView(route.view, mainRow.indexOfChild(more.view))
            route.view.visibility = View.VISIBLE
        } else {
            sheetShown = emptyList() // the sheet takes it at its next showing
        }
        route.paint()
    }

    /** The sheet's controls in rows of [SHEET_COLUMNS], re-made only when the ones shown change. */
    private fun showSheet(items: List<Control>) {
        if (items == sheetShown) return
        sheetShown = items
        for (control in sheetControls) {
            if (control.inSheet) (control.view.parent as? ViewGroup)?.removeView(control.view)
        }
        moreGrid.removeAllViews()
        for (row in items.chunked(SHEET_COLUMNS)) {
            val line = LinearLayout(this)
            line.orientation = LinearLayout.HORIZONTAL
            for (control in row) {
                control.view.visibility = View.VISIBLE
                line.addView(control.view)
            }
            // The last row keeps the columns of the others
            repeat(SHEET_COLUMNS - row.size) { line.addView(Space(this), LinearLayout.LayoutParams(0, 1, 1f)) }
            moreGrid.addView(line, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(12) })
        }
    }

    /**
     * Opens the sheet over the bottom of the call: the rest of the screen is hidden from TalkBack
     * while it shows, the focus goes to its first control, and Back closes it.
     */
    private fun openMore() {
        if (sheetOpen) return
        sheetOpen = true
        moreScrim.visibility = View.VISIBLE
        content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        localVideo.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = OnBackInvokedCallback { closeMore() }
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback)
            backCallback = callback
        }
        sheetShown.firstOrNull()?.button?.let { moreScrim.post { focus(it) } }
        holdControls()
    }

    /** Closes the sheet (Done, Back, a tap outside, an action that leaves it); the focus goes back to More. */
    private fun closeMore() {
        if (!sheetOpen) return
        sheetOpen = false
        moreScrim.visibility = View.GONE
        content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        localVideo.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            (backCallback as? OnBackInvokedCallback)?.let { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
        }
        backCallback = null
        if (!closing) focus(more.button)
        holdControls()
    }

    /** The input focus (a keyboard, a switch); TalkBack follows the focus event and the sheet's pane title. */
    private fun focus(view: View) {
        view.requestFocus()
        view.sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_FOCUSED)
    }

    /**
     * Back closes the sheet first on Android 12 and older; Android 13+ calls the callback openMore
     * registers instead (the manifest puts this screen on the system's back callbacks).
     */
    @SuppressLint("GestureBackNavigation")
    @Deprecated("Activity's own back, the app has no androidx.activity")
    override fun onBackPressed() {
        when {
            pathOpen -> closePath()
            sheetOpen -> closeMore()
            else -> super.onBackPressed()
        }
    }

    // ---- the path badge and its explanation ----

    /**
     * The badge beside the name: a turtle (relayed) or a bolt (direct), nothing while the call
     * connects; a button whose label says the path in words. An open explanation follows a path
     * that changed.
     */
    private fun showPath(path: PathUi?, safe: Boolean) {
        if (safe != safeShown) {
            safeShown = safe
            pathShown?.takeIf { pathOpen }?.let(::fillPath)
        }
        setBar(pathBadge, if (path != null && !inPip) View.VISIBLE else View.GONE)
        if (path == null || path == pathShown) return
        pathShown = path
        pathBadge.setImageResource(path.icon)
        pathBadge.contentDescription = getString(path.label)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) pathBadge.tooltipText = getString(path.label)
        if (pathOpen) fillPath(path)
    }

    private fun fillPath(path: PathUi) {
        pathTitle.setText(path.title)
        pathTitle.setCompoundDrawablesRelativeWithIntrinsicBounds(path.icon, 0, 0, 0)
        pathTitle.compoundDrawableTintList = getColorStateList(R.color.enigmals_callText)
        // The path, then what is known of whom it leads to: nothing is said of a connection that was not checked
        pathBody.text = if (safeShown) "${getString(path.body)}\n\n${getString(R.string.enigmals_callSafe)}" else getString(path.body)
        ViewCompat.setAccessibilityPaneTitle(pathSheet, getString(path.title))
    }

    /**
     * Opens the explanation over the bottom of the call, as the More sheet: the rest of the screen
     * is hidden from TalkBack, the focus goes to its title, Back closes it; the controls stay while it is open.
     */
    private fun openPath() {
        val path = pathShown ?: return
        if (pathOpen || closing) return
        closeMore()
        pathOpen = true
        fillPath(path)
        pathScrim.visibility = View.VISIBLE
        content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        localVideo.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = OnBackInvokedCallback { closePath() }
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_OVERLAY, callback)
            pathBackCallback = callback
        }
        pathTitle.isFocusable = true
        pathScrim.post { focus(pathTitle) }
        holdControls()
    }

    /** Closes the explanation (Close, Back, Escape, a tap outside); the focus goes back to the badge. */
    private fun closePath() {
        if (!pathOpen) return
        pathOpen = false
        pathScrim.visibility = View.GONE
        content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        localVideo.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            (pathBackCallback as? OnBackInvokedCallback)?.let { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
        }
        pathBackCallback = null
        if (!closing && pathBadge.visibility == View.VISIBLE) focus(pathBadge)
        holdControls()
    }

    // ---- this side's small picture ----

    /**
     * Dragged anywhere, it snaps to the nearest corner on release; a tap swaps the two pictures;
     * TalkBack has "Move to another corner" (round the four, clockwise).
     */
    @SuppressLint("ClickableViewAccessibility") // a tap is performClick, the click has its own action
    private fun makeLocalMovable() {
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        localVideo.setOnClickListener { if (spec?.canSwap == true) swap(!swapped) }
        localVideo.setOnTouchListener { view, event ->
            val area = previewArea() ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    view.animate().cancel()
                    dragFrom = floatArrayOf(event.rawX, event.rawY, view.translationX, view.translationY)
                    dragMoved = false
                    dragging = true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - dragFrom[0]
                    val dy = event.rawY - dragFrom[1]
                    if (!dragMoved && dx * dx + dy * dy > slop * slop) dragMoved = true
                    if (dragMoved) {
                        view.translationX = area.clampX(dragFrom[2] + dx)
                        view.translationY = area.clampY(dragFrom[3] + dy)
                    }
                }
                MotionEvent.ACTION_UP -> {
                    dragging = false
                    if (dragMoved) {
                        corner = PreviewCorner.nearest(view.translationX, view.translationY, area)
                        placeLocal(animate = true)
                    } else {
                        view.performClick()
                    }
                }
                MotionEvent.ACTION_CANCEL -> {
                    dragging = false
                    placeLocal(animate = true)
                }
            }
            true
        }
        ViewCompat.addAccessibilityAction(localVideo, getString(R.string.enigmals_callMoveCorner)) { _, _ ->
            corner = corner.next()
            placeLocal(animate = true)
            true
        }
    }

    private fun swap(on: Boolean) {
        swapped = on
        (engine as? CallVideo)?.swapVideo(on)
    }

    /**
     * Where the small picture may go: under the name and the clock (as before), above the
     * captions, the banners, the buttons and an open sheet, clear of the bars; null before the
     * first layout.
     */
    private fun previewArea(): PreviewArea? {
        val root = findViewById<View>(R.id.callRoot)
        if (root.width == 0) return null
        var bottom = (root.height - bars.bottom).toFloat()
        for (view in listOf(captions, banner, chats, mainRow, ringRow)) {
            if (view.visibility == View.VISIBLE && view.height > 0) bottom = minOf(bottom, (content.top + view.top).toFloat())
        }
        if (sheetOpen && moreSheet.height > 0) bottom = minOf(bottom, (moreScrim.top + moreSheet.top).toFloat())
        val size = localVideo.layoutParams
        return PreviewArea.of(
            bars.left.toFloat(), (bars.top + dp(LOCAL_TOP_DP)).toFloat(), (root.width - bars.right).toFloat(), bottom,
            size.width.toFloat(), size.height.toFloat(), dp(LOCAL_MARGIN_DP).toFloat(),
        )
    }

    /**
     * Shows the small picture in its corner (or hides it: no picture of this side, picture in
     * picture, or an open sheet with no room beside it: a media overlay would draw over the sheet).
     */
    private fun placeLocal(animate: Boolean) {
        val wanted = spec?.localVideo == true && !inPip && !closing
        if (!wanted) {
            localVideo.visibility = View.GONE
            return
        }
        val area = previewArea()
        localVideo.visibility = if (area != null && !area.fits && sheetOpen) View.INVISIBLE else View.VISIBLE
        if (area == null || dragging) return
        val (x, y) = area.position(corner)
        if (animate) {
            localVideo.animate().translationX(x).translationY(y).setDuration(SNAP_MS).start()
        } else if (localVideo.translationX != x || localVideo.translationY != y) {
            localVideo.animate().cancel()
            localVideo.translationX = x
            localVideo.translationY = y
        }
    }

    private fun showStatus(s: CallScreenSpec) {
        if (s.clockSince != null) showClock() else status.text = s.status?.let { text(it) } ?: ""
    }

    private fun showClock() {
        val since = spec?.clockSince ?: return
        status.text = CallClock.elapsed(System.currentTimeMillis() - since, locale())
    }

    private fun showNotices(s: CallScreenSpec) {
        val texts = if (inPip) emptyList() else s.notices.map { text(it) }
        val shown = (0 until notices.childCount).map { (notices.getChildAt(it) as TextView).text.toString() }
        if (shown == texts) return
        notices.removeAllViews()
        for (line in texts) {
            val view = TextView(this)
            view.text = line
            view.setTextColor(getColor(R.color.enigmals_callNoticeText))
            view.textSize = 14f
            view.setBackgroundResource(R.drawable.enigmals_notice_background)
            view.setPadding(dp(12), dp(8), dp(12), dp(8))
            notices.addView(view, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(6) })
        }
    }

    /** The other side's transcript question, with its two answers; no time limit, the buttons stay usable. */
    private fun showQuestion(s: CallScreenSpec) {
        val q = s.transcriptQuestion
        if (q == null || inPip) {
            question.visibility = View.GONE
            return
        }
        val text = text(q)
        if (question.visibility != View.VISIBLE || questionText.text.toString() != text) {
            questionText.text = text
            // Its live region tells a screen reader (design 14)
            question.visibility = View.VISIBLE
        }
    }

    private fun showCaptions(s: CallScreenSpec) {
        val lines = s.captions.toMutableList()
        s.captionNote?.let { lines += text(it) }
        captions.visibility = if (lines.isEmpty() || inPip) View.GONE else View.VISIBLE
        captions.removeAllViews()
        for (line in lines) {
            val view = TextView(this)
            view.text = line
            view.setTextColor(getColor(R.color.enigmals_callOnVideo))
            view.textSize = 16f
            captions.addView(view)
        }
    }

    private fun showBanner(s: CallScreenSpec) {
        val name = s.title
        when {
            s.group == GroupUi.WAITING -> {
                // Who added someone (the meeting's addedBy): in a call that grew it is the other person
                val adder = last.meeting?.addedBy?.takeIf { it == last.peer?.id }?.let { last.peer?.name } ?: name
                bannerText.text = getString(R.string.enigmals_callGroupWaiting, adder, appName)
                bannerButton.text = getString(R.string.enigmals_callOpenApp, appName)
                bannerButton.visibility = View.VISIBLE
                bannerButton.setOnClickListener { engine.open() }
            }
            s.group == GroupUi.JOINING -> {
                bannerText.setText(R.string.enigmals_callGroupJoining)
                bannerButton.visibility = View.GONE
            }
            s.pointer == PointerUi.WAITING -> {
                bannerText.text = getString(R.string.enigmals_callPointerWaiting, name)
                bannerButton.visibility = View.GONE
            }
            s.pointer == PointerUi.POINTING -> {
                bannerText.text = getString(R.string.enigmals_callPointerPointing, name)
                bannerButton.setText(R.string.enigmals_callPointerStop)
                bannerButton.visibility = View.VISIBLE
                bannerButton.setOnClickListener { engine.stopPointer() }
            }
            else -> {
                banner.visibility = View.GONE
                return
            }
        }
        banner.visibility = if (inPip) View.GONE else View.VISIBLE
    }

    private fun showInactivity(s: CallScreenSpec) {
        val seconds = s.inactivitySeconds
        // Too small to read or to answer in the floating picture: the call shows large, as on the iPhone
        if (seconds != null && inPip && inactivity.visibility != View.VISIBLE) CallService.showCall(this)
        inactivity.visibility = if (seconds == null) View.GONE else View.VISIBLE
        if (seconds != null) inactivityText.text = text(ScreenText.Plural(R.plurals.enigmals_callEndsIn, seconds))
    }

    private fun showRoute(state: CallState) {
        val (icon, label) = when (state.route) {
            Route.BLUETOOTH -> R.drawable.enigmals_ic_call_bluetooth to R.string.enigmals_callRouteBluetooth
            Route.WIRED -> R.drawable.enigmals_ic_call_wired to R.string.enigmals_callRouteWired
            Route.EARPIECE -> R.drawable.enigmals_ic_call_earpiece to R.string.enigmals_callRouteEarpiece
            Route.SPEAKER, null -> R.drawable.enigmals_ic_call_speaker to R.string.enigmals_callSpeaker
        }
        route.set(icon, label)
        route.on(state.route == Route.SPEAKER)
    }

    /** The speaker on and off; with a headset there, Android's choice of every output. */
    private fun chooseRoute() {
        val state = last
        if (spec?.routeChooser != true) {
            engine.setRoute(if (state.route == Route.SPEAKER) Route.EARPIECE else Route.SPEAKER)
            return
        }
        val routes = state.routes
        val names = routes.map {
            getString(
                when (it) {
                    Route.EARPIECE -> R.string.enigmals_callRouteEarpiece
                    Route.SPEAKER -> R.string.enigmals_callSpeaker
                    Route.BLUETOOTH -> R.string.enigmals_callRouteBluetooth
                    Route.WIRED -> R.string.enigmals_callRouteWired
                },
            )
        }.toTypedArray()
        AlertDialog.Builder(this)
            .setTitle(R.string.enigmals_callAudioRoute)
            .setSingleChoiceItems(names, routes.indexOf(state.route)) { dialog, which ->
                engine.setRoute(routes[which])
                dialog.dismiss()
            }
            .show()
    }

    /**
     * Sharing the screen: Android asks the person every time (one app or the whole screen); only a
     * yes reaches the engine, which then adds the service's mediaProjection type and starts the
     * capture (app-shell-calls.md 9.3: consent, the service's type, the projection, in that order).
     */
    private fun toggleShare() {
        if (last.screen) {
            engine.stopScreenShare()
            return
        }
        val projection = getSystemService(MediaProjectionManager::class.java) ?: return
        closeMore()
        startActivityForResult(projection.createScreenCaptureIntent(), SHARE_REQUEST)
    }

    @Deprecated("Activity's own result, the app has no androidx.activity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SHARE_REQUEST || resultCode != RESULT_OK || data == null) return
        if (isFake()) engine.startScreenShare() else CallService.screenConsent(this, resultCode, data)
    }

    /** Says why the call ended, then closes; one's own decline closes at once. */
    private fun endWith(text: ScreenText?) {
        if (closing) return
        closing = true
        main.removeCallbacks(tick)
        main.removeCallbacks(hideTick)
        releaseProximity()
        // The end is said under the name: the bars come back at once
        barsFade?.cancel()
        setBarsAlpha(1f)
        if (text == null) {
            close()
            return
        }
        closeMore()
        closePath()
        ringRow.visibility = View.GONE
        setBar(mainRow, View.GONE)
        setBar(chats, View.GONE)
        inactivity.visibility = View.GONE
        notices.removeAllViews()
        captions.visibility = View.GONE
        banner.visibility = View.GONE
        status.text = text(text)
        main.postDelayed({ close() }, ENDED_SHOWN_MS)
    }

    private fun close() {
        if (!isFinishing) finish()
    }

    /**
     * The app comes to the front with the call small over it: a video call floats as picture in
     * picture, a voice call goes on behind the call's notification, from which the screen comes back.
     * The call screen is a task of its own and may lie over the home screen (a call answered from the
     * lock screen or a notification): leaving it alone would end there, not in the app. A locked phone
     * is unlocked first; not unlocked, the call screen stays.
     */
    private fun minimiseCall() {
        val keyguard = getSystemService(KeyguardManager::class.java)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || keyguard?.isKeyguardLocked != true) {
            toApp()
            return
        }
        keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
            override fun onDismissSucceeded() {
                if (!closing && !isFinishing) toApp()
            }
        })
    }

    private fun toApp() {
        // Before the app starts: a call screen that is already behind may not float any more
        val floats = enterPip()
        Enigmals.config(this).host.appIntent(this)?.let { app -> runCatching { startActivity(app) } }
        if (!floats) moveTaskToBack(true)
    }

    /** The service takes the microphone and camera types, and runs the camera, only while this shows. */
    override fun onStart() {
        super.onStart()
        if (this::engine.isInitialized && !isFake()) CallService.screenShown(this, true)
    }

    override fun onStop() {
        if (this::engine.isInitialized && !isFake()) CallService.screenShown(this, false)
        super.onStop()
    }

    /** The service brings this screen back with a new intent: it may carry Answer. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (this::engine.isInitialized && intent.getBooleanExtra(CallService.EXTRA_ANSWER, false)) engine.answer()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        enterPip()
    }

    private fun enterPip(): Boolean {
        val s = spec ?: return false
        if (inPip) return true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !s.remoteVideo || last.phase != Phase.IN_CALL) return false
        if (!packageManager.hasSystemFeature("android.software.picture_in_picture")) return false
        return try {
            enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(9, 16)).build())
        } catch (_: IllegalStateException) {
            false // the activity does not support it (the manifest's supportsPictureInPicture)
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
        findViewById<View>(R.id.callContent).visibility = if (inPip) View.GONE else View.VISIBLE
        render(last)
    }

    /** A voice call at the ear turns the screen off, so a cheek presses nothing. */
    private fun holdProximity(state: CallState) {
        val wanted = state.phase in setOf(Phase.IN_CALL, Phase.RECONNECTING, Phase.OUTGOING_RINGING, Phase.CONNECTING) &&
            state.media == Media.VOICE && !state.camera && state.route == Route.EARPIECE
        if (wanted && proximity == null) {
            val power = getSystemService(PowerManager::class.java)
            if (power?.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK) == true) {
                proximity = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "enigmals:call-proximity").also {
                    it.setReferenceCounted(false)
                    it.acquire(PROXIMITY_MAX_MS)
                }
            }
        } else if (!wanted) {
            releaseProximity()
        }
    }

    private fun releaseProximity() {
        proximity?.let { if (it.isHeld) it.release() }
        proximity = null
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        barsFade?.cancel()
        accessibility?.removeTouchExplorationStateChangeListener(screenReaderChanged)
        releaseProximity()
        if (this::engine.isInitialized) {
            (engine as? CallVideo)?.bindVideo(null, null)
            if (isFake()) (engine as FakeCallEngine).stop()
        }
        scope.cancel()
        super.onDestroy()
    }

    private fun text(t: ScreenText): String = when (t) {
        is ScreenText.Res -> getString(t.id, *t.args.toTypedArray())
        is ScreenText.Plural -> resources.getQuantityString(t.id, t.count, CallClock.number(t.count, locale()))
        is ScreenText.Plain -> t.text
    }

    private fun locale(): Locale = resources.configuration.locales[0]

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun initialOf(name: String): String = name.trim().firstOrNull()?.uppercase() ?: ""

    companion object {
        private const val SHARE_REQUEST = 7
        /** The small picture's width and its margin: the name and the clock keep clear of it. */
        private const val LOCAL_CLEARANCE_DP = 112
        /** The small picture's highest place (under the Minimise button) and its margin from the edges. */
        private const val LOCAL_TOP_DP = 72
        private const val LOCAL_MARGIN_DP = 16
        private const val SNAP_MS = 180L
        /** The controls' fade, away and back. */
        private const val FADE_MS = 220L

        /** Coming back is quicker than going: they answer the finger at once. */
        private const val SHOW_MS = 90L
        private const val SHEET_COLUMNS = 4
        private const val ENDED_SHOWN_MS = 2_000L
        /** A wake lock always has an end: the longest call it waits for, re-taken by any change. */
        private const val PROXIMITY_MAX_MS = 3L * 60 * 60 * 1000
    }
}
