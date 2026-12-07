package com.essiarab.enigmals.twa;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.checks.CallChecklist;
import com.essiarab.enigmals.ring.CallNotifications;

/**
 * The page's checklist opens a setting through here (client install/CallChecklist.jsx: a page
 * cannot open Android's settings itself):
 * `intent://open#Intent;scheme=<linkScheme>-check;package=<the app>;S.item=<item>;end`, the item one
 * of CallChecklist's. Android's own question for a permission the app may still ask for
 * (notifications, the microphone, the camera, Bluetooth), else the exact screen: the app's
 * notification settings, the "Incoming calls" channel's, full-screen notifications (Android 14+), or
 * the app's details (a permission refused for good, the battery's use). Back from it, the host is told
 * what changed (CallChecklist.report) and this closes, back to the page, which asks the host again.
 *
 * Exported for Chrome: anything that opens it can only show this app's own settings to the person,
 * who decides there. Nothing else it is given is used; an unknown item closes it at once.
 */
public class CallCheckActivity extends Activity {
    /** The page opens this with `<linkScheme>-check` (the configuration's StableIds.linkScheme). */
    static String scheme(android.content.Context context) {
        return Enigmals.config(context).getIds().getLinkScheme() + "-check";
    }
    static final String EXTRA_ITEM = "item";
    private static final int ASKED = 1;
    // A setting was opened, and then covered this: back from it at the next onResume
    private boolean opened;
    private boolean away;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (savedInstanceState != null) {
            // Recreated while a setting was open (the process went): back from it
            away = true;
            return;
        }
        Intent intent = getIntent();
        String item = scheme(this).equals(intent.getScheme()) ? intent.getStringExtra(EXTRA_ITEM) : null;
        String permission = item == null ? null : CallChecklist.permissionOf(item, Build.VERSION.SDK_INT);
        if (permission != null && checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] {permission}, ASKED);
        } else if (!open(item)) {
            done();
        }
    }

    /**
     * Opens the item's screen; false when there is none (or the phone has no such screen). Each
     * screen is opened only on the version that has it (screenOf).
     */
    @SuppressLint("InlinedApi")
    private boolean open(String item) {
        String screen = CallChecklist.screenOf(item, Build.VERSION.SDK_INT);
        if (screen == null) {
            return false;
        }
        Uri app = Uri.parse("package:" + getPackageName());
        Intent intent;
        switch (screen) {
            case "notifications":
                intent = new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName());
                break;
            case "channel":
                // Made before its screen is opened (it is made at the ring otherwise)
                CallNotifications.ensureChannel(this);
                intent = new Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName())
                        .putExtra(Settings.EXTRA_CHANNEL_ID, CallNotifications.channel(this));
                break;
            case "fullScreen":
                intent = new Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, app);
                break;
            default:
                intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app);
        }
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException e) {
            // A phone without that screen: the app's details, where every setting of the app is
            try {
                startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app));
            } catch (ActivityNotFoundException none) {
                return false;
            }
        }
        opened = true;
        return true;
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        boolean granted = grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
        // Refused for good (Android no longer asks: no rationale to show): only its screen gives it now
        if (granted || permissions.length == 0 || shouldShowRequestPermissionRationale(permissions[0])
                || !open(getIntent().getStringExtra(EXTRA_ITEM))) {
            done();
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        away = opened;
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (away) {
            done();
        }
    }

    /** The host is told what changed, and the page is back. */
    private void done() {
        CallChecklist.report(this);
        finish();
    }
}
