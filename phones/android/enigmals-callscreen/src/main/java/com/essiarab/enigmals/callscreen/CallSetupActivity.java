package com.essiarab.enigmals.callscreen;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.view.View;
import android.widget.ImageView;
import android.widget.TextView;
import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.checks.CallChecklist;
import com.essiarab.enigmals.ring.CallNotifications;
import java.util.ArrayList;
import java.util.List;

/**
 * What calls need, asked in the app's own words when the person turns calls on (PairActivity, after
 * the site's "Turn on"): notifications (Android 13+ asks for them), the "Incoming calls" channel not
 * muted, full-screen calls over the lock screen (Android 14+ lets the person turn them off; this
 * opens the setting), and for calls in the app (Android 8+) the microphone and camera, and
 * Bluetooth headsets (Android 12+): asked here, never at the ring. Only what is missing is offered;
 * Continue closes it in any case.
 */
public class CallSetupActivity extends Activity {
    private static final int PERMISSIONS_REQUEST = 1;

    /** The runtime permissions a call in the app still needs (none before Android 8: calls stay in the page). */
    static List<String> callPermissions(Context context) {
        List<String> missing = new ArrayList<>();
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return missing;
        }
        List<String> wanted = new ArrayList<>();
        wanted.add(Manifest.permission.RECORD_AUDIO);
        wanted.add(Manifest.permission.CAMERA);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            wanted.add(Manifest.permission.BLUETOOTH_CONNECT);
        }
        for (String permission : wanted) {
            if (context.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                missing.add(permission);
            }
        }
        return missing;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.enigmals_activity_call_setup);
        // The app's own icon, from its manifest: a library cannot name the app's launcher resource
        ((ImageView) findViewById(R.id.appIcon)).setImageResource(getApplicationInfo().icon);
        ((TextView) findViewById(R.id.setupText)).setText(getString(R.string.enigmals_setupText, Enigmals.config(this).getBrand().getAppName()));
        CallNotifications.ensureChannel(this);
        findViewById(R.id.setupNotifications).setOnClickListener(view -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !CallNotifications.allowed(this)) {
                requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, PERMISSIONS_REQUEST);
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // Allowed, but turned off in Android's settings: only that screen turns them on again
                startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()));
            }
        });
        findViewById(R.id.setupChannel).setOnClickListener(view -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startActivity(new Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName())
                        .putExtra(Settings.EXTRA_CHANNEL_ID, CallNotifications.channel(this)));
            }
        });
        findViewById(R.id.setupFullScreen).setOnClickListener(view -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startActivity(new Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:" + getPackageName())));
            }
        });
        findViewById(R.id.setupCalls).setOnClickListener(view -> {
            List<String> missing = callPermissions(this);
            if (!missing.isEmpty()) {
                requestPermissions(missing.toArray(new String[0]), PERMISSIONS_REQUEST);
            }
        });
        findViewById(R.id.setupContinue).setOnClickListener(view -> {
            setResult(RESULT_OK);
            finish();
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        refresh();
    }

    /** Only what is still missing is offered; the host is told of what changed (CallChecklist). */
    private void refresh() {
        List<String> missing = CallChecklist.missing(this);
        // Notifications off (refused, or turned off in Android's settings): their button; on, but the
        // "Incoming calls" channel off or silent: the channel's
        boolean notifications = !missing.contains(CallChecklist.NOTIFICATIONS);
        findViewById(R.id.setupNotifications).setVisibility(notifications ? View.GONE : View.VISIBLE);
        findViewById(R.id.setupChannel).setVisibility(notifications && missing.contains(CallChecklist.CHANNEL) ? View.VISIBLE : View.GONE);
        findViewById(R.id.setupFullScreen).setVisibility(missing.contains(CallChecklist.FULL_SCREEN) ? View.VISIBLE : View.GONE);
        findViewById(R.id.setupCalls).setVisibility(callPermissions(this).isEmpty() ? View.GONE : View.VISIBLE);
        CallChecklist.report(this, missing);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        refresh();
    }
}
