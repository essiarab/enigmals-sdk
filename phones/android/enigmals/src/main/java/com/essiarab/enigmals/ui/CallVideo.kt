package com.essiarab.enigmals.ui

import android.view.ViewGroup

/**
 * The pictures of a call, for the screen: an engine that has them implements this beside
 * CallEngineApi, and puts its renderers (WebRTC's SurfaceViewRenderer) into the screen's two places.
 * [remote] fills the screen and shows the other side's picture whole (a shared screen is never
 * cropped: `SCALE_ASPECT_FIT`); [local] is the small picture of this side, mirrored for the front
 * camera. Called with nulls when the screen goes; the engine then takes its renderers out.
 */
interface CallVideo {
    fun bindVideo(remote: ViewGroup?, local: ViewGroup?)

    /**
     * A tap on the small picture (WhatsApp's): [swapped] shows this side's picture in the big
     * place and the other side's in the small one; the renderers stay where they are (the small one
     * is the media overlay), only the pictures they draw change. An engine without pictures ignores it.
     */
    fun swapVideo(swapped: Boolean) = Unit
}
