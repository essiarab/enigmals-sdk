package com.essiarab.enigmals.core

import org.json.JSONObject
import java.security.MessageDigest

/*
 * The reach sensor's pure rules (docs/design/reach-sensor.md, call-protocol.md addendum "The reach
 * sensor"): the three classes of a network, how a probe's candidates read as one, the STUN servers a
 * probe asks, the network's fingerprint, the result kept on the device, when it is told, and the start
 * rule a call takes from both sides' classes. Only the class and the network's kind ever leave the
 * device; never an address, a candidate or the fingerprint.
 */

/** How reachable a device's network is. */
enum class Reach(val wire: String) {
    /** Another device can reach this one directly (one mapping whatever the destination, or a public address). */
    DIRECT("direct"),

    /** The mapping differs per destination (a symmetric NAT): a direct path needs the other side to be open. */
    RESTRICTED("restricted"),

    /** No mapping at all: UDP does not get out, only a relay over TCP or TLS will. */
    BLOCKED("blocked");

    companion object {
        /** The class a wire value names, or null (absent, or not one of the three). */
        fun of(wire: Any?): Reach? = entries.firstOrNull { it.wire == wire }
    }
}

/** The network's kind, as told with the class. */
enum class NetKind(val wire: String) {
    WIFI("wifi"),
    CELLULAR("cellular"),
    WIRED("wired"),
    OTHER("other");

    companion object {
        fun of(wire: Any?): NetKind? = entries.firstOrNull { it.wire == wire }
    }
}

/** One gathered candidate, as much of it as the classification reads. */
data class ReachCandidate(
    val type: String,
    val protocol: String,
    val component: Int,
    val address: String,
    val port: Int,
    val relatedAddress: String? = null,
    val relatedPort: Int = 0,
) {
    companion object {
        /** A candidate's SDP line (`candidate:<foundation> <component> <protocol> <priority> <address> <port> typ <type> …`), or null. */
        fun parse(line: String): ReachCandidate? {
            val parts = line.trim().removePrefix("a=").removePrefix("candidate:").split(' ').filter { it.isNotEmpty() }
            if (parts.size < 8 || parts[6] != "typ") return null
            val component = parts[1].toIntOrNull() ?: return null
            val port = parts[5].toIntOrNull() ?: return null
            var relatedAddress: String? = null
            var relatedPort = 0
            var i = 8
            while (i + 1 < parts.size) {
                when (parts[i]) {
                    "raddr" -> relatedAddress = parts[i + 1]
                    "rport" -> relatedPort = parts[i + 1].toIntOrNull() ?: 0
                }
                i += 2
            }
            return ReachCandidate(parts[7].lowercase(), parts[2].lowercase(), component, parts[4].lowercase(), port, relatedAddress?.lowercase(), relatedPort)
        }
    }
}

/** How a probe's candidates read as a class (reach-sensor.md 2): the same rules on the web and the iPhone. */
object ReachClassify {
    /**
     * 1. UDP candidates of component 1; host addresses that are mDNS names, loopback or link-local
     *    are not addresses. 2. A public host address, or a server-reflexive address equal to a host
     *    address: direct (no NAT). 3. No server-reflexive candidate: blocked when there was any
     *    candidate at all, else no class (offline). 4. Server-reflexive candidates grouped by their
     *    base when every one names it (`relatedPort > 0`), else by public IP: a group with two or more
     *    mappings is restricted. 5. Otherwise direct.
     */
    fun classify(candidates: List<ReachCandidate>): Reach? {
        val udp = candidates.filter { it.protocol == "udp" && it.component == 1 }
        val hosts = udp.filter { it.type == "host" && isAddress(it.address) }.map { it.address }.toSet()
        val reflexive = udp.filter { it.type == "srflx" }
        if (hosts.any { isPublic(it) } || reflexive.any { it.address in hosts }) return Reach.DIRECT
        if (reflexive.isEmpty()) return if (candidates.isEmpty()) null else Reach.BLOCKED
        val byBase = reflexive.all { it.relatedPort > 0 }
        val groups = reflexive.groupBy { if (byBase) "${it.relatedAddress}:${it.relatedPort}" else it.address }
        return if (groups.values.any { group -> group.map { "${it.address}:${it.port}" }.toSet().size >= 2 }) Reach.RESTRICTED else Reach.DIRECT
    }

    /** An IP address that is one: not an mDNS name (or any other name), not loopback, not link-local. */
    fun isAddress(address: String): Boolean {
        ipv4(address)?.let { o -> return o[0] != 127 && !(o[0] == 169 && o[1] == 254) }
        val first = ipv6First(address) ?: return false
        val loopback = address.trim('[', ']').substringBefore('%').let { it == "::1" }
        return !loopback && first and 0xFFC0 != 0xFE80
    }

    /**
     * Reachable from the internet as it is: IPv4 outside 10/8, 172.16/12, 192.168/16, 100.64/10,
     * 169.254/16, 127/8 and 0/8; IPv6 in 2000::/3 (global unicast: fc00::/7 and fe80::/10 lie outside it).
     */
    fun isPublic(address: String): Boolean {
        ipv4(address)?.let { o ->
            return !(o[0] == 10 || (o[0] == 172 && o[1] in 16..31) || (o[0] == 192 && o[1] == 168) ||
                (o[0] == 100 && o[1] in 64..127) || (o[0] == 169 && o[1] == 254) || o[0] == 127 || o[0] == 0)
        }
        val first = ipv6First(address) ?: return false
        return first and 0xE000 == 0x2000
    }

    private fun ipv4(address: String): IntArray? {
        val parts = address.split('.')
        if (parts.size != 4) return null
        val octets = IntArray(4)
        for ((i, part) in parts.withIndex()) {
            if (part.isEmpty() || part.length > 3 || !part.all { it.isDigit() }) return null
            octets[i] = part.toInt().takeIf { it <= 255 } ?: return null
        }
        return octets
    }

    /** An IPv6 address's first 16 bits, or null when it is not one. */
    private fun ipv6First(address: String): Int? {
        val text = address.trim('[', ']').substringBefore('%').lowercase()
        if (':' !in text || !text.all { it in "0123456789abcdef:." }) return null
        val first = text.substringBefore(':')
        if (first.length > 4) return null
        return if (first.isEmpty()) 0 else first.toInt(16)
    }
}

/** The STUN servers a probe asks: the first two `stun:` addresses of distinct hosts, never a relay (`turn:`). */
object ReachStun {
    fun pick(urls: List<String>): List<String> {
        val chosen = ArrayList<String>(2)
        val hosts = HashSet<String>()
        for (url in urls) {
            if (!url.startsWith("stun:", ignoreCase = true)) continue
            val host = hostOf(url) ?: continue
            if (hosts.add(host)) chosen.add(url)
            if (chosen.size == 2) break
        }
        return chosen
    }

    /** The host of `stun:<host>[:port][?…]`, `[v6]` kept whole. */
    fun hostOf(url: String): String? {
        val rest = url.substring("stun:".length).substringBefore('?')
        val host = if (rest.startsWith("[")) rest.substringBefore(']').plus("]").takeIf { ']' in rest } else rest.substringBefore(':')
        return host?.lowercase()?.takeIf { it.isNotEmpty() && it != "[]" }
    }
}

/**
 * The network's fingerprint: its kind and the set of its interfaces' addresses, hashed. Read and
 * kept on the device only; it says whether the network a result was measured on is still the one.
 */
object ReachFingerprint {
    fun of(kind: NetKind, addresses: Collection<String>): String {
        val text = kind.wire + "|" + addresses.map { it.lowercase() }.sorted().joinToString(",")
        val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
        return digest.take(8).joinToString("") { "%02x".format(it) }
    }
}

/** The network the device is on now: its kind and its fingerprint. */
data class NetSnapshot(val kind: NetKind, val fp: String)

/** The result kept on the device: `at` when measured, `seen` when last measured or confirmed, `fp` the network's fingerprint. */
data class ReachResult(val reach: Reach, val at: Long, val seen: Long, val net: NetKind, val fp: String) {
    /** Fresh for a call: seen within [ReachSensor.REACH_FRESH_MS] on the network it was measured on (where that is known). */
    fun fresh(now: Long, fpNow: String?): Boolean = now - seen in 0..ReachSensor.REACH_FRESH_MS && (fpNow == null || fpNow == fp)

    fun toJson(): JSONObject = JSONObject().put("reach", reach.wire).put("at", at).put("seen", seen).put("net", net.wire).put("fp", fp)

    companion object {
        fun of(json: JSONObject?): ReachResult? {
            val reach = Reach.of(json?.opt("reach")) ?: return null
            val net = NetKind.of(json?.opt("net")) ?: return null
            val fp = json?.optString("fp")?.takeIf { it.isNotEmpty() } ?: return null
            return ReachResult(reach, json.optLong("at"), json.optLong("seen"), net, fp)
        }
    }
}

/** What was last told on the call socket (`call-reach`), and when. */
data class ReachTold(val reach: Reach, val net: NetKind, val at: Long) {
    fun toJson(): JSONObject = JSONObject().put("reach", reach.wire).put("net", net.wire).put("at", at)

    companion object {
        /** Told only when the class or the kind changed since the last one told, or a day passed. */
        const val REACH_TELL_MS = 24 * 60 * 60_000L

        fun of(json: JSONObject?): ReachTold? {
            val reach = Reach.of(json?.opt("reach")) ?: return null
            val net = NetKind.of(json?.opt("net")) ?: return null
            return ReachTold(reach, net, json?.optLong("at") ?: 0L)
        }

        fun due(mine: ReachResult, told: ReachTold?, now: Long): Boolean =
            told == null || told.reach != mine.reach || told.net != mine.net || now - told.at !in 0 until REACH_TELL_MS
    }
}

/** How a call's connection starts (`startPolicy`). */
enum class StartPolicy {
    /** The relay alone first, then every path once it is up (an ICE restart toward a direct path). */
    RELAY_FIRST,

    /** Every path from the start: both classes known, a direct path likely. */
    ALL,

    /** A class missing: as before the sensor (on the phones, every path). */
    DEFAULT;

    /** The predicted path told with `call-setup`: `relay`, `direct` or `unknown`. */
    val predicted: String
        get() = when (this) {
            RELAY_FIRST -> "relay"
            ALL -> "direct"
            DEFAULT -> "unknown"
        }

    companion object {
        /** Relay first when either side is blocked or both are restricted; every path when both are known and neither holds. */
        fun of(mine: Reach?, theirs: Reach?): StartPolicy = when {
            mine == Reach.BLOCKED || theirs == Reach.BLOCKED || (mine == Reach.RESTRICTED && theirs == Reach.RESTRICTED) -> RELAY_FIRST
            mine != null && theirs != null -> ALL
            else -> DEFAULT
        }
    }
}

/**
 * This device's class as the call engine reads it (calls/service gives the sensor's): the fresh
 * result, and what was last told on the call socket.
 */
interface ReachPort {
    /** This device's result when fresh (reach-sensor.md 3), else null. */
    fun fresh(): ReachResult?

    fun told(): ReachTold?

    fun tell(told: ReachTold)
}
