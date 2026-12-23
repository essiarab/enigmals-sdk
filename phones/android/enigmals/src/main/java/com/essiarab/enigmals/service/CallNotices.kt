package com.essiarab.enigmals.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.CallEngine
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.OpenTarget
import com.essiarab.enigmals.ring.CallNotifications
import com.essiarab.enigmals.R

/**
 * The notifications of a call in the app: the ring (CallStyle with Answer and Decline, full screen
 * over the lock screen, the ringtone looping on the "Incoming calls" channel), the call going on
 * (CallStyle with Hang up, on "Calls in progress"), a missed call with Call back and Message (on
 * "Missed calls", which FcmService also builds for the server's missed-call message), and a call
 * that grew into a meeting while the app was away (9.6 C). Every intent explicit, every
 * PendingIntent immutable. Answer opens the call screen, which answers: Android 14 lets the service
 * take the microphone only while a screen of the app is visible. The channels' ids, the small icon,
 * the call screen and the host's pages are the configuration's.
 */
object CallNotices {
    /** The call service's foreground notification. */
    const val ID = 7003
    const val MISSED_ID = 7004
    const val MEETING_ID = 7005
    const val STILL_THERE_ID = 7006
    private const val IMMUTABLE = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    fun ensureChannels(context: Context) {
        CallNotifications.ensureChannel(context)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val ids = Enigmals.config(context).ids
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(ids.ongoingChannel, context.getString(R.string.enigmals_ongoingChannelName), NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(ids.missedChannel, context.getString(R.string.enigmals_missedChannelName), NotificationManager.IMPORTANCE_HIGH).apply {
                description = context.getString(R.string.enigmals_missedChannelDescription)
            },
        )
    }

    private fun smallIcon(context: Context) = Enigmals.config(context).brand.smallIcon

    /** The call screen (the configuration's CallScreens.call); `answer`: it answers the ring as it opens. */
    private fun screen(context: Context, answer: Boolean): PendingIntent? {
        val intent = Enigmals.config(context).screens.call(context) ?: return null
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        if (answer) intent.putExtra(CallService.EXTRA_ANSWER, true)
        return PendingIntent.getActivity(context, if (answer) 1 else 0, intent, IMMUTABLE)
    }

    private fun service(context: Context, action: String, code: Int): PendingIntent {
        val intent = CallService.intentFor(context, action)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            PendingIntent.getForegroundService(context, code, intent, IMMUTABLE)
        } else {
            PendingIntent.getService(context, code, intent, IMMUTABLE)
        }
    }

    private fun person(name: String) = Person.Builder().setName(name.ifEmpty { " " }).setImportant(true).build()

    /** While the session is asked for an outgoing call. */
    fun connecting(context: Context): Notification = ongoing(context, "", video = false, since = null, outgoing = true)

    /** The ring: Answer opens the call screen, which answers; Decline goes to the service. */
    fun incoming(context: Context, callId: String, name: String, video: Boolean): Notification {
        ensureChannels(context)
        val caller = person(name)
        val full = screen(context, answer = false)
        val notification = NotificationCompat.Builder(context, CallNotifications.channel(context))
            .setSmallIcon(smallIcon(context))
            .setContentTitle(name)
            .setContentText(context.getString(if (video) R.string.enigmals_callIncomingVideo else R.string.enigmals_callIncomingAudio))
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(full)
            .setFullScreenIntent(full, true)
            .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE), AudioManager.STREAM_RING)
            .addPerson(caller)
            // A call of the app's own has a call screen (CallService.available asks for one)
            .setStyle(NotificationCompat.CallStyle.forIncomingCall(caller, service(context, CallService.ACTION_DECLINE, callId.hashCode()), checkNotNull(screen(context, answer = true))).setIsVideo(video))
            .build()
        // The ringtone loops until the ring is answered, declined or over
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        return notification
    }

    /** A call placed or going on: Hang up; a tap brings the call screen back. */
    fun ongoing(context: Context, name: String, video: Boolean, since: Long?, outgoing: Boolean): Notification {
        ensureChannels(context)
        val other = person(name)
        val builder = NotificationCompat.Builder(context, Enigmals.config(context).ids.ongoingChannel)
            .setSmallIcon(smallIcon(context))
            .setContentTitle(name)
            .setContentText(context.getString(if (outgoing) R.string.enigmals_callOutgoing else if (video) R.string.enigmals_ongoingVideoCall else R.string.enigmals_ongoingCall))
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(screen(context, answer = false))
            .addPerson(other)
            .setStyle(NotificationCompat.CallStyle.forOngoingCall(other, service(context, CallService.ACTION_HANG_UP, 2)).setIsVideo(video))
        if (since != null) builder.setWhen(since).setUsesChronometer(true).setShowWhen(true)
        return builder.build()
    }

    /**
     * "Missed call" under the caller's name: Call back (a native call-back by the server's handle,
     * when there is one: a guest has none) and Message (the conversation); a tap opens the ring's
     * conversation (the host's locator, or the app's choice when it gave none).
     */
    fun missed(context: Context, callId: String, name: String, video: Boolean, handle: String?, locator: String?) {
        if (!CallNotifications.allowed(context)) return
        ensureChannels(context)
        val page = PendingIntent.getActivity(context, callId.hashCode(), openIntent(context, OpenTarget.Conversation(locator)), IMMUTABLE)
        val builder = NotificationCompat.Builder(context, Enigmals.config(context).ids.missedChannel)
            .setSmallIcon(smallIcon(context))
            .setContentTitle(name)
            .setContentText(context.getString(if (video) R.string.enigmals_missedVideoCall else R.string.enigmals_missedCall))
            .setCategory(NotificationCompat.CATEGORY_MISSED_CALL)
            .setAutoCancel(true)
            .setContentIntent(page)
            .addPerson(person(name))
        if (handle != null) {
            // An activity, not the service: Android 12 refuses an activity started from a notification's service
            val back = CallBackActivity.callBackIntent(context, handle, if (video) Media.VIDEO else Media.VOICE)
            builder.addAction(0, context.getString(R.string.enigmals_callBack), PendingIntent.getActivity(context, callId.hashCode() + 1, back, IMMUTABLE))
        }
        builder.addAction(0, context.getString(R.string.enigmals_callMessage), page)
        try {
            // One per call: the server's missed-call message replaces this one, never doubles it
            NotificationManagerCompat.from(context).notify(callId, MISSED_ID, builder.build())
        } catch (e: SecurityException) {
            // Notifications refused meanwhile
        }
    }

    /** 9.6 C: the other side added someone while the app was away. */
    fun meetingGrew(context: Context, name: String) {
        if (!CallNotifications.allowed(context)) return
        ensureChannels(context)
        val config = Enigmals.config(context)
        val notification = NotificationCompat.Builder(context, config.ids.missedChannel)
            .setSmallIcon(config.brand.smallIcon)
            .setContentTitle(context.getString(R.string.enigmals_meetingGrewTitle, name))
            .setContentText(context.getString(R.string.enigmals_meetingGrewText, config.brand.appName))
            .setAutoCancel(true)
            .setContentIntent(screen(context, answer = false))
            .build()
        try {
            NotificationManagerCompat.from(context).notify(MEETING_ID, notification)
        } catch (e: SecurityException) {
            // Notifications refused meanwhile
        }
    }

    /** "Are you still there?" while the call screen is not in sight: a tap brings it back, with its button. */
    fun stillThere(context: Context, name: String) {
        if (!CallNotifications.allowed(context)) return
        ensureChannels(context)
        val config = Enigmals.config(context)
        val notification = NotificationCompat.Builder(context, config.ids.missedChannel)
            .setSmallIcon(config.brand.smallIcon)
            .setContentTitle(context.getString(R.string.enigmals_stillThereTitle))
            .setContentText(context.getString(R.string.enigmals_stillThereText, name))
            .setAutoCancel(true)
            .setTimeoutAfter(CallEngine.PROMPT_MS)
            .setContentIntent(screen(context, answer = false))
            .build()
        try {
            NotificationManagerCompat.from(context).notify(STILL_THERE_ID, notification)
        } catch (e: SecurityException) {
            // Notifications refused meanwhile
        }
    }

    /** The question was answered, here or by the other side, or the call is over. */
    fun answered(context: Context) = NotificationManagerCompat.from(context).cancel(STILL_THERE_ID)

    /** A target in the host's own pages or screens: HostBridge.openIntent (the app decides where). */
    fun openIntent(context: Context, target: OpenTarget): Intent = Enigmals.config(context).host.openIntent(context, target)
}
