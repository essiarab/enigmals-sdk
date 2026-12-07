package com.essiarab.enigmals.checks;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.ActivityManager;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;
import androidx.annotation.RequiresApi;
import androidx.core.app.NotificationManagerCompat;
import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.HostAnswer;
import com.essiarab.enigmals.PushStore;
import com.essiarab.enigmals.ring.CallNotifications;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * What a call on this phone needs, checked at "Turn on" (the pairing), at every launch and every
 * time the app comes back to the front (Enigmals.reportChecks), after a setting the page opened
 * (CallCheckActivity) and at a ring (Enigmals.onPushMessage). The owner's Pixel
 * (2026-12-02): with the app's notifications off nothing rang, and with full-screen notifications off
 * the ring was a heads-up that slid away after a few seconds, and the call was missed.
 *
 * Required (without one the phone does not take its calls: the server rings the page, and a ring
 * that comes is not taken by the app's call): the app's notifications on, the "Incoming calls" channel
 * alerting, full-screen notifications (Android 14+), the microphone, and Telecom's self-managed calls
 * (Core-Telecom: the connection service). Recommended: the camera, Bluetooth headsets (Android 12+)
 * and a battery use that is not restricted. The microphone, the camera, Bluetooth and Telecom count
 * from Android 8 on only: before it, calls stay in the page, which Chrome asks for them.
 *
 * The list goes to the host (HostApi.reportChecks, with the phone's token: only the phone knows it)
 * when it changed since the host last had it; the host's page shows it from its server's answer.
 */
public final class CallChecklist {
    public static final String NOTIFICATIONS = "notifications";
    public static final String CHANNEL = "channel";
    public static final String FULL_SCREEN = "fullScreen";
    public static final String MICROPHONE = "microphone";
    public static final String TELECOM = "telecom";
    public static final String CAMERA = "camera";
    public static final String BLUETOOTH = "bluetooth";
    public static final String BATTERY = "battery";
    /** Without one of these the phone does not ring for its calls (the server's REQUIRED too). */
    static final List<String> REQUIRED = Collections.unmodifiableList(Arrays.asList(NOTIFICATIONS, CHANNEL, FULL_SCREEN, MICROPHONE, TELECOM));

    /** The list being sent to the host now (one request at a time for one list). */
    private static String sending;

    private CallChecklist() {
    }

    /** What the phone says of each item (read by facts(Context); plain values for the unit tests). */
    static final class Facts {
        boolean notifications;
        int channelImportance = NotificationManager.IMPORTANCE_UNSPECIFIED;
        boolean fullScreen;
        boolean microphone;
        boolean telecom;
        boolean camera;
        boolean bluetooth;
        boolean batteryRestricted;
    }

    /** The items missing, the required first, each once, in a fixed order (the host compares lists). */
    static List<String> missing(Facts facts) {
        List<String> missing = new ArrayList<>();
        if (!facts.notifications) {
            missing.add(NOTIFICATIONS);
        }
        // A channel not made yet is made at the ring, alerting (CallNotifications.canShow)
        if (!CallNotifications.canShow(true, facts.channelImportance)) {
            missing.add(CHANNEL);
        }
        if (!facts.fullScreen) {
            missing.add(FULL_SCREEN);
        }
        if (!facts.microphone) {
            missing.add(MICROPHONE);
        }
        if (!facts.telecom) {
            missing.add(TELECOM);
        }
        if (!facts.camera) {
            missing.add(CAMERA);
        }
        if (!facts.bluetooth) {
            missing.add(BLUETOOTH);
        }
        if (facts.batteryRestricted) {
            missing.add(BATTERY);
        }
        return missing;
    }

    /** Whether nothing required is missing. */
    public static boolean ready(List<String> missing) {
        for (String item : missing) {
            if (REQUIRED.contains(item)) {
                return false;
            }
        }
        return true;
    }

    /** The list as the host and the kit's preferences keep it: the items joined by commas ("" for none). */
    public static String encode(List<String> missing) {
        return String.join(",", missing);
    }

    /** What this phone says now. */
    static Facts facts(Context context) {
        Facts facts = new Facts();
        facts.notifications = NotificationManagerCompat.from(context).areNotificationsEnabled();
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = manager.getNotificationChannel(CallNotifications.channel(context));
            if (channel != null) {
                facts.channelImportance = channel.getImportance();
            }
        }
        facts.fullScreen = Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || manager.canUseFullScreenIntent();
        // Calls in the app need Android 8 (Core-Telecom); before it they stay in the page
        boolean inApp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O;
        facts.microphone = !inApp || granted(context, Manifest.permission.RECORD_AUDIO);
        facts.camera = !inApp || granted(context, Manifest.permission.CAMERA);
        facts.bluetooth = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || granted(context, Manifest.permission.BLUETOOTH_CONNECT);
        facts.telecom = !inApp || telecom(context);
        facts.batteryRestricted = batteryRestricted(context);
        return facts;
    }

    private static boolean granted(Context context, String permission) {
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    /**
     * Whether a self-managed call can be registered with Telecom, and MANAGE_OWN_CALLS is the app's.
     * Android 13+ says it with FEATURE_TELECOM, which Core-Telecom's calls (transactional on Android
     * 14+) need alone; FEATURE_CONNECTION_SERVICE is the older word, and phones that have Telecom do
     * not all declare it (2026-12-02, the owner's Pixel 3a on LineageOS 22, Android 15: no
     * connectionservice feature, yet Telecom added and rang 1.6.0's call): requiring both sent every
     * ring to the plain ring and its page.
     */
    @RequiresApi(Build.VERSION_CODES.O)
    private static boolean telecom(Context context) {
        PackageManager packages = context.getPackageManager();
        boolean hasTelecom = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                ? packages.hasSystemFeature(PackageManager.FEATURE_TELECOM)
                : packages.hasSystemFeature(PackageManager.FEATURE_CONNECTION_SERVICE);
        return hasTelecom && granted(context, Manifest.permission.MANAGE_OWN_CALLS);
    }

    /**
     * Whether the person restricted the app's battery use (App info, Battery: "Restricted"), which
     * holds back its work in the background: Android 9's background restriction, or Android 11's
     * restricted standby bucket. "Optimized", every app's default, is fine for a ring (a
     * high-priority FCM message).
     */
    private static boolean batteryRestricted(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return false;
        }
        ActivityManager activities = context.getSystemService(ActivityManager.class);
        if (activities != null && activities.isBackgroundRestricted()) {
            return true;
        }
        UsageStatsManager usage = context.getSystemService(UsageStatsManager.class);
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && usage != null && usage.getAppStandbyBucket() == UsageStatsManager.STANDBY_BUCKET_RESTRICTED;
    }

    /**
     * The runtime permission of an item, when Android lets the app ask for it on this version
     * (notifications from Android 13, Bluetooth from 12, the microphone and the camera from 6: the
     * app's minimum), else null. Each name is used only on the version that has it.
     */
    @SuppressLint("InlinedApi")
    public static String permissionOf(String item, int sdk) {
        switch (item) {
            case NOTIFICATIONS:
                return sdk >= Build.VERSION_CODES.TIRAMISU ? Manifest.permission.POST_NOTIFICATIONS : null;
            case MICROPHONE:
                return Manifest.permission.RECORD_AUDIO;
            case CAMERA:
                return Manifest.permission.CAMERA;
            case BLUETOOTH:
                return sdk >= Build.VERSION_CODES.S ? Manifest.permission.BLUETOOTH_CONNECT : null;
            default:
                return null;
        }
    }

    /**
     * The screen of an item on this version: "notifications" (the app's notification settings, Android
     * 8+), "channel" (the "Incoming calls" channel's, Android 8+), "fullScreen" (Android 14+),
     * "details" (the app's details: the permissions, the battery's use), or null (nothing to open).
     */
    public static String screenOf(String item, int sdk) {
        if (item == null) {
            return null;
        }
        switch (item) {
            case NOTIFICATIONS:
                return sdk >= Build.VERSION_CODES.O ? "notifications" : "details";
            case CHANNEL:
                return sdk >= Build.VERSION_CODES.O ? "channel" : "details";
            case FULL_SCREEN:
                return sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ? "fullScreen" : null;
            case MICROPHONE:
            case CAMERA:
            case BLUETOOTH:
            case BATTERY:
                return "details";
            default:
                return null;
        }
    }
    /** What is missing on this phone now. */
    public static List<String> missing(Context context) {
        return missing(facts(context));
    }

    /** Whether nothing required is missing on this phone now. */
    public static boolean ready(Context context) {
        return ready(missing(context));
    }

    /**
     * Whether the call setup screen has something to offer: an item it can fix (all but Telecom,
     * which no setting gives, and the battery, which the page's checklist opens).
     */
    public static boolean setupOffers(Context context) {
        for (String item : missing(context)) {
            if (!TELECOM.equals(item) && !BATTERY.equals(item)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Tells the host the list when it changed since it last had it (PushStore.checksSent: none
     * before the phone is paired, so nothing is sent for a phone the host does not know). The host
     * forgot the phone (404): nothing more is sent until it pairs again. Offline or refused
     * otherwise: sent at the next check.
     */
    public static void report(Context context) {
        report(context, missing(context));
    }

    /** report, with the list just read. */
    public static void report(Context context, List<String> missing) {
        Context app = context.getApplicationContext();
        String token = PushStore.token(app);
        String sent = PushStore.checksSent(app);
        String now = encode(missing);
        if (!PushStore.isToken(token) || sent == null || sent.equals(now) || !claim(now)) {
            return;
        }
        new Thread(() -> {
            try {
                HostAnswer answer = Enigmals.config(app).getHost().getApi().reportChecks(token, missing);
                if (answer == HostAnswer.OK) {
                    PushStore.saveChecksSent(app, now);
                } else if (answer == HostAnswer.FORGOTTEN) {
                    PushStore.saveChecksSent(app, null);
                }
                // Offline: the next check sends it
            } finally {
                release(now);
            }
        }, "enigmals-checks").start();
    }

    /** Whether this list may be sent now (not on its way already). */
    static synchronized boolean claim(String list) {
        if (list.equals(sending)) {
            return false;
        }
        sending = list;
        return true;
    }

    static synchronized void release(String list) {
        if (list.equals(sending)) {
            sending = null;
        }
    }
}
