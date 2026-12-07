package com.essiarab.enigmals.ring;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.JsonPost;
import java.io.IOException;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Decline, from the notification or the incoming-call screen: the ring goes off the screen at once,
 * and its ticket (made by the server for this call and this person, good until the ring ends) is
 * sent to the call service's /api/calls/decline (the configuration's service.restBase), as the web
 * notification's Decline does. Nothing else: no session, no cookie. Not exported: only this app's
 * own PendingIntent reaches it.
 */
public class DeclineReceiver extends BroadcastReceiver {
    static final String DECLINE_PATH = "/api/calls/decline";

    @Override
    public void onReceive(Context context, Intent intent) {
        CallInvite ring = CallNotifications.ringOf(intent, System.currentTimeMillis());
        String callId = intent.getStringExtra(CallNotifications.EXTRA_CALL_ID);
        if (CallInvite.isCallId(callId)) {
            CallNotifications.end(context, callId);
        }
        if (ring == null) {
            return;
        }
        String url = Enigmals.config(context).getService().getRestBase() + DECLINE_PATH;
        PendingResult pending = goAsync();
        new Thread(() -> {
            try {
                JsonPost.post(url, new JSONObject().put("ticket", ring.ticket));
            } catch (IOException | JSONException e) {
                // Offline or refused: the caller's ring runs out on its own
            } finally {
                pending.finish();
            }
        }, "enigmals-decline").start();
    }
}
