package com.essiarab.enigmals.ring;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.Person;
import androidx.core.content.ContextCompat;
import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.R;

/**
 * An incoming call as a phone shows one: a CallStyle notification with Answer and Decline, the
 * incoming-call screen over the lock screen (its full-screen intent), the ringtone looping and the
 * phone vibrating on the "Incoming calls" channel, until it is answered, declined, ended by the
 * server (a "call-end" message) or over (its expiry). Every intent is explicit, to this app's own
 * components, and every PendingIntent immutable.
 */
public final class CallNotifications {
    public static final String ACTION_ENDED = "com.essiarab.enigmals.RING_OVER";
    public static final String EXTRA_CALL_ID = "callId";
    static final String EXTRA_NAME = "name";
    static final String EXTRA_VIDEO = "video";
    static final String EXTRA_GUEST = "guest";
    static final String EXTRA_PATH = "path";
    static final String EXTRA_TICKET = "ticket";
    static final String EXTRA_UNTIL = "until";
    private static final int ID = 7001;
    private static final long[] VIBRATION = {0, 800, 600, 800, 600};

    private CallNotifications() {
    }

    /** The "Incoming calls" channel's id (the configuration's StableIds.ringChannel). */
    public static String channel(Context context) {
        return Enigmals.config(context).getIds().getRingChannel();
    }

    /** The "Incoming calls" channel: high importance, the phone's ringtone, vibration. */
    public static void ensureChannel(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(channel(context), context.getString(R.string.enigmals_callChannelName),
                NotificationManager.IMPORTANCE_HIGH);
        channel.setDescription(context.getString(R.string.enigmals_callChannelDescription, Enigmals.config(context).getBrand().getAppName()));
        Uri ringtone = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE);
        channel.setSound(ringtone, new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build());
        channel.enableVibration(true);
        channel.setVibrationPattern(VIBRATION);
        channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        context.getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    /**
     * Whether a ring can show: the app's notifications on (Android 13+ asks; any version lets the
     * person turn them off) and the "Incoming calls" channel alerting (high importance, or not made
     * yet: it is made at the ring). A "Silent" channel shows no heads-up, plays no ringtone and opens
     * no full screen. Read on the phone by CallChecklist.
     */
    public static boolean canShow(boolean notificationsEnabled, int channelImportance) {
        return notificationsEnabled && (channelImportance == NotificationManager.IMPORTANCE_UNSPECIFIED
                || channelImportance >= NotificationManager.IMPORTANCE_HIGH);
    }

    /** Whether the app may post notifications at all (Android 13+ asks). */
    public static boolean allowed(Context context) {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU
                || ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED;
    }

    /** The extras that carry a ring to the incoming-call screen and the Decline receiver. */
    public static Intent withRing(Intent intent, CallInvite ring) {
        return intent.putExtra(EXTRA_CALL_ID, ring.callId).putExtra(EXTRA_NAME, ring.name)
                .putExtra(EXTRA_VIDEO, ring.video).putExtra(EXTRA_GUEST, ring.guest).putExtra(EXTRA_PATH, ring.locator)
                .putExtra(EXTRA_TICKET, ring.ticket).putExtra(EXTRA_UNTIL, ring.until);
    }

    /** A ring from those extras, checked again as a message would be. */
    public static CallInvite ringOf(Intent intent, long now) {
        java.util.Map<String, String> data = new java.util.HashMap<>();
        data.put("kind", CallInvite.KIND_CALL);
        data.put("callId", intent.getStringExtra(EXTRA_CALL_ID));
        data.put("name", intent.getStringExtra(EXTRA_NAME));
        data.put("media", intent.getBooleanExtra(EXTRA_VIDEO, false) ? "video" : "audio");
        data.put("url", intent.getStringExtra(EXTRA_PATH));
        data.put("decline", intent.getStringExtra(EXTRA_TICKET));
        data.put("until", String.valueOf(intent.getLongExtra(EXTRA_UNTIL, 0L)));
        data.put("guest", intent.getBooleanExtra(EXTRA_GUEST, false) ? "1" : "0");
        return CallInvite.parse(data, now);
    }

    /** What the ring says under the caller's name. */
    public static String describe(Context context, CallInvite ring) {
        if (ring.guest) {
            return context.getString(ring.video ? R.string.enigmals_callGuestVideo : R.string.enigmals_callGuestAudio);
        }
        return context.getString(ring.video ? R.string.enigmals_callIncomingVideo : R.string.enigmals_callIncomingAudio);
    }

    /** Answer: the host's own web call opens and answers it (HostBridge.webCallIntent), or null: it has none. */
    public static Intent answerIntent(Context context, CallInvite ring) {
        return Enigmals.config(context).getHost().webCallIntent(context, ring.callId, ring.locator);
    }

    /** Decline: sent from the receiver with the ticket, without opening the app. */
    public static Intent declineIntent(Context context, CallInvite ring) {
        return withRing(new Intent(context, DeclineReceiver.class), ring);
    }

    private static int requestCode(CallInvite ring, int which) {
        return ring.callId.hashCode() * 4 + which;
    }

    private static final int IMMUTABLE = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT;

    /**
     * Rings: shows the call, or does nothing when notifications are not allowed or the host has no
     * web call to answer it with.
     */
    public static void ring(Context context, CallInvite ring) {
        Intent open = answerIntent(context, ring);
        if (!allowed(context) || open == null) {
            return;
        }
        ensureChannel(context);
        Person caller = new Person.Builder().setName(ring.name).setImportant(true).build();
        PendingIntent answer = PendingIntent.getActivity(context, requestCode(ring, 0), open, IMMUTABLE);
        PendingIntent decline = PendingIntent.getBroadcast(context, requestCode(ring, 1), declineIntent(context, ring), IMMUTABLE);
        // The incoming-call screen over the lock screen (the configuration's CallScreens), else Answer's
        Intent incoming = Enigmals.config(context).getScreens().incoming(context);
        PendingIntent fullScreen = incoming == null ? answer : PendingIntent.getActivity(context, requestCode(ring, 2),
                withRing(incoming, ring).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_USER_ACTION), IMMUTABLE);
        long left = Math.max(1000L, ring.until - System.currentTimeMillis());
        Notification notification = new NotificationCompat.Builder(context, channel(context))
                .setSmallIcon(Enigmals.config(context).getBrand().getSmallIcon())
                .setContentTitle(ring.name)
                .setContentText(describe(context, ring))
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setAutoCancel(false)
                .setOnlyAlertOnce(true)
                .setTimeoutAfter(left)
                .setContentIntent(fullScreen)
                .setFullScreenIntent(fullScreen, true)
                .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE), AudioManager.STREAM_RING)
                .setVibrate(VIBRATION)
                .addPerson(caller)
                .setStyle(NotificationCompat.CallStyle.forIncomingCall(caller, decline, answer).setIsVideo(ring.video))
                .build();
        // The ringtone loops until the ring is taken off the screen
        notification.flags |= Notification.FLAG_INSISTENT;
        try {
            NotificationManagerCompat.from(context).notify(ring.callId, ID, notification);
        } catch (SecurityException e) {
            // Notifications were refused between the check and now: nothing rings
        }
    }

    /** The ring is over: off the screen, its sound stops, and the incoming-call screen closes. */
    public static void end(Context context, String callId) {
        NotificationManagerCompat.from(context).cancel(callId, ID);
        context.sendBroadcast(new Intent(ACTION_ENDED).setPackage(context.getPackageName()).putExtra(EXTRA_CALL_ID, callId));
    }
}
