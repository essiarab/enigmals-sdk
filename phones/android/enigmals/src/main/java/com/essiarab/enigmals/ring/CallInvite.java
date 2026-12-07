package com.essiarab.enigmals.ring;

import com.essiarab.enigmals.core.Locators;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * An FCM data message from the call service, trusted for what it is and no more: a ring ("call")
 * with its id, the caller's name as plain text, video or voice, the host's locator (`url`, handed to
 * the app unchanged, or none), the Decline ticket and its expiry; a missed call ("call-missed"); or the
 * end of a ring ("call-end"). Anything else, malformed or out of date, is dropped. The pushes are the
 * service's of before protocol 2, byte for byte (contracts/fixtures/old-shell). Plain Java, no
 * Android: unit-tested in src/test.
 */
public final class CallInvite {
    static final String KIND_CALL = "call";
    static final String KIND_END = "call-end";
    static final String KIND_MISSED = "call-missed";
    private static final Pattern HANDLE = Pattern.compile("[A-Za-z0-9_.~-]{1,500}");
    /** A ring never lasts longer than this, whatever a message says. */
    static final long MAX_RING_MS = 5 * 60 * 1000L;
    private static final Pattern CALL_ID = Pattern.compile("[A-Za-z0-9_.:-]{1,100}");
    private static final Pattern TICKET = Pattern.compile("[A-Za-z0-9_-]{1,300}\\.[A-Za-z0-9_-]{1,100}");
    private static final int MAX_NAME = 80;

    public final String callId;
    public final String name;
    public final boolean video;
    public final boolean guest;
    /** The ring's conversation, the host's locator (Locators), or null: it gave none. */
    public final String locator;
    public final String ticket;
    public final long until;

    CallInvite(String callId, String name, boolean video, boolean guest, String locator, String ticket, long until) {
        this.callId = callId;
        this.name = name;
        this.video = video;
        this.guest = guest;
        this.locator = locator;
        this.ticket = ticket;
        this.until = until;
    }

    /** Whether a call id is one the server makes. */
    public static boolean isCallId(String callId) {
        return callId != null && CALL_ID.matcher(callId).matches();
    }

    /** A name as plain text: no control characters, trimmed, at most MAX_NAME characters. */
    static String plainName(String name) {
        if (name == null) {
            return null;
        }
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < name.length() && out.length() < MAX_NAME; i++) {
            char c = name.charAt(i);
            if (!Character.isISOControl(c) && Character.getType(c) != Character.FORMAT) {
                out.append(c);
            }
        }
        String plain = out.toString().trim();
        return plain.isEmpty() ? null : plain;
    }

    /** A ring from a message, or null when it is not one, not good, or over. */
    public static CallInvite parse(Map<String, String> data, long now) {
        if (data == null || !KIND_CALL.equals(data.get("kind"))) {
            return null;
        }
        String callId = data.get("callId");
        String name = plainName(data.get("name"));
        String media = data.get("media");
        String locator = Locators.of(data.get("url"));
        String ticket = data.get("decline");
        long until;
        try {
            until = Long.parseLong(String.valueOf(data.get("until")));
        } catch (NumberFormatException e) {
            return null;
        }
        if (!isCallId(callId) || name == null || ticket == null || !TICKET.matcher(ticket).matches()
                || !("audio".equals(media) || "video".equals(media)) || until <= now) {
            return null;
        }
        return new CallInvite(callId, name, "video".equals(media), "1".equals(data.get("guest")), locator, ticket,
                Math.min(until, now + MAX_RING_MS));
    }

    /** A missed call to show (a ring its caller gave up): whom, voice or video, the ring's locator, the Recents handle. */
    public static final class Missed {
        public final String callId;
        public final String name;
        public final boolean video;
        /** The ring's conversation, the host's locator, or null. */
        public final String locator;
        /** The server's sealed call-back handle, or null (a guest, an older server). */
        public final String handle;

        Missed(String callId, String name, boolean video, String locator, String handle) {
            this.callId = callId;
            this.name = name;
            this.video = video;
            this.locator = locator;
            this.handle = handle;
        }
    }

    /** A missed-call message ("call-missed"), or null when it is not one or not good. */
    public static Missed missed(Map<String, String> data) {
        if (data == null || !KIND_MISSED.equals(data.get("kind"))) {
            return null;
        }
        String callId = data.get("callId");
        String name = plainName(data.get("name"));
        String locator = Locators.of(data.get("url"));
        String handle = data.get("handle");
        if (!isCallId(callId) || name == null) {
            return null;
        }
        return new Missed(callId, name, "video".equals(data.get("media")), locator,
                handle != null && HANDLE.matcher(handle).matches() ? handle : null);
    }

    /** The call id of an end-of-ring message, or null. */
    public static String endedCallId(Map<String, String> data) {
        if (data == null || !KIND_END.equals(data.get("kind"))) {
            return null;
        }
        String callId = data.get("callId");
        return isCallId(callId) ? callId : null;
    }
}
