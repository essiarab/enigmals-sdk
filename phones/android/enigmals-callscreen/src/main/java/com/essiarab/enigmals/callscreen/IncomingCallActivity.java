package com.essiarab.enigmals.callscreen;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.WindowManager;
import android.widget.ImageView;
import android.widget.TextView;
import androidx.core.content.ContextCompat;
import com.essiarab.enigmals.ring.CallInvite;
import com.essiarab.enigmals.ring.CallNotifications;

/**
 * The incoming-call screen, over the lock screen (the ring's full-screen intent): the caller's name,
 * video or voice, Decline and Answer. Answer unlocks the phone if needed and opens the app on the
 * call; Decline sends the ticket (DeclineReceiver). It closes when the ring ends (a "call-end"
 * message, Answer or Decline elsewhere) or runs out. Not exported: only the ring's own
 * PendingIntent opens it, and its extras are checked again all the same.
 */
public class IncomingCallActivity extends Activity {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private CallInvite ring;

    private final BroadcastReceiver ended = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (ring != null && ring.callId.equals(intent.getStringExtra(CallNotifications.EXTRA_CALL_ID))) {
                finish();
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        ring = CallNotifications.ringOf(getIntent(), System.currentTimeMillis());
        if (ring == null) {
            finish();
            return;
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true);
            setTurnScreenOn(true);
        } else {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON);
        }
        setContentView(R.layout.enigmals_activity_incoming_call);
        // The app's own icon, from its manifest: a library cannot name the app's launcher resource
        ((ImageView) findViewById(R.id.appIcon)).setImageResource(getApplicationInfo().icon);
        ((TextView) findViewById(R.id.callName)).setText(ring.name);
        ((TextView) findViewById(R.id.callWhat)).setText(CallNotifications.describe(this, ring));
        findViewById(R.id.callDecline).setOnClickListener(view -> {
            sendBroadcast(CallNotifications.declineIntent(this, ring));
            finish();
        });
        findViewById(R.id.callAnswer).setOnClickListener(view -> answer());
        ContextCompat.registerReceiver(this, ended, new IntentFilter(CallNotifications.ACTION_ENDED), ContextCompat.RECEIVER_NOT_EXPORTED);
        handler.postDelayed(this::finish, Math.max(0L, ring.until - System.currentTimeMillis()));
    }

    /** Opens the app on the call, once the phone is unlocked. */
    private void answer() {
        Intent open = CallNotifications.answerIntent(this, ring);
        if (open == null) {
            // A host without a web call never shows this ring (CallNotifications.ring)
            finish();
            return;
        }
        KeyguardManager keyguard = getSystemService(KeyguardManager.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && keyguard != null && keyguard.isKeyguardLocked()) {
            keyguard.requestDismissKeyguard(this, new KeyguardManager.KeyguardDismissCallback() {
                @Override
                public void onDismissSucceeded() {
                    startActivity(open);
                    finish();
                }
            });
            return;
        }
        startActivity(open);
        finish();
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        if (ring != null) {
            unregisterReceiver(ended);
        }
        super.onDestroy();
    }
}
