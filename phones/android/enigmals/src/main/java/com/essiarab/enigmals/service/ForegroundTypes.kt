package com.essiarab.enigmals.service

import android.annotation.SuppressLint
import android.content.pm.ServiceInfo

/**
 * The call service's foreground types (Android 10+), worked out from the call as it is now so the
 * JVM tests pin them (CallService.promote takes them):
 * - `phoneCall` always (MANAGE_OWN_CALLS, from the ring);
 * - `microphone` and `camera` added only while the call screen shows a live call (Android 14 refuses
 *   them from the background), then kept for the rest of the call (a screen that goes does not take
 *   them away: the call goes on behind the notification);
 * - `mediaProjection` only while a screen share runs. Android 14+ allows that type only while the
 *   person's consent is live: asked again once the share stopped, startForeground threw a
 *   SecurityException that ended the call (2026-12-02, the owner's Pixel 3a on 1.6.1, Stop sharing).
 *
 * The constants are inlined numbers: below Android 10 CallService passes 0 instead (no types there).
 */
@SuppressLint("InlinedApi")
internal object ForegroundTypes {
    const val PHONE_CALL = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL
    const val MICROPHONE = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
    const val CAMERA = ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
    const val MEDIA_PROJECTION = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION

    /**
     * The types to hold now. [held]: the types the service holds; [screenLive]: the call screen shows
     * a live call (microphone and camera may be taken now); [mic] and [camera]: their permission is
     * the app's (and, for the camera, the call sends a picture); [sharing]: a screen share runs or is
     * about to start on a consent just given.
     */
    fun next(held: Int, screenLive: Boolean, mic: Boolean, camera: Boolean, sharing: Boolean): Int {
        var types = PHONE_CALL or (held and (MICROPHONE or CAMERA))
        if (screenLive && mic) types = types or MICROPHONE
        if (screenLive && camera) types = types or CAMERA
        if (sharing) types = types or MEDIA_PROJECTION
        return types
    }

    /**
     * What to ask Android for, in order, until one is taken: what is wanted, then without the
     * projection (its consent may have ended a moment before the engine heard of it), then without
     * the camera (its permission taken back), then the call alone. A refusal never ends the call.
     */
    fun fallbacks(wanted: Int): List<Int> = listOf(
        wanted,
        wanted and MEDIA_PROJECTION.inv(),
        wanted and (MEDIA_PROJECTION or CAMERA).inv(),
        PHONE_CALL,
    ).distinct()
}
