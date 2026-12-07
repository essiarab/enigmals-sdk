package com.essiarab.enigmals.media

import android.content.Context
import android.view.ViewGroup
import org.webrtc.Camera2Enumerator
import org.webrtc.EglBase
import org.webrtc.PeerConnectionFactory
import org.webrtc.RendererCommon
import org.webrtc.SurfaceTextureHelper
import org.webrtc.SurfaceViewRenderer
import org.webrtc.VideoSource
import org.webrtc.VideoTrack

/**
 * The phone's front camera through the background blur, shown in both places of the call screen,
 * with no call: the fake engine's `blur` scenario (debug builds), to see BlurProcessor run on a
 * phone or an emulator exactly as the engine wires it (`VideoSource.setVideoProcessor`).
 */
class CameraLoopback(context: Context, remote: ViewGroup, local: ViewGroup) {
    private val egl: EglBase = EglBase.create()
    private val factory: PeerConnectionFactory
    private val helper: SurfaceTextureHelper
    private val source: VideoSource
    private val track: VideoTrack
    private val blur = BlurProcessor(context)
    private val capturer = Camera2Enumerator(context).let { cameras ->
        val name = cameras.deviceNames.firstOrNull { cameras.isFrontFacing(it) } ?: cameras.deviceNames.first()
        cameras.createCapturer(name, null)
    }
    private val views: List<SurfaceViewRenderer>

    init {
        PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context.applicationContext).createInitializationOptions())
        factory = PeerConnectionFactory.builder().createPeerConnectionFactory()
        helper = SurfaceTextureHelper.create("enigmals-camera", egl.eglBaseContext)
        source = factory.createVideoSource(false)
        source.setVideoProcessor(blur)
        capturer.initialize(helper, context.applicationContext, source.capturerObserver)
        capturer.startCapture(1280, 720, 30)
        // A local preview, never sent: the call's own camera track is named the same (WebRtc.kt)
        track = factory.createVideoTrack("camera", source)
        views = listOf(remote to RendererCommon.ScalingType.SCALE_ASPECT_FIT, local to RendererCommon.ScalingType.SCALE_ASPECT_FILL).map { (parent, scaling) ->
            SurfaceViewRenderer(context).also { view ->
                view.init(egl.eglBaseContext, null)
                view.setScalingType(scaling)
                view.setMirror(true)
                if (parent === local) view.setZOrderMediaOverlay(true)
                parent.addView(view, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
                track.addSink(view)
            }
        }
    }

    fun setBlur(on: Boolean) {
        blur.enabled = on
    }

    fun release() {
        views.forEach {
            track.removeSink(it)
            it.release()
        }
        capturer.stopCapture()
        capturer.dispose()
        blur.release()
        track.dispose()
        source.dispose()
        helper.dispose()
        factory.dispose()
        egl.release()
    }
}
