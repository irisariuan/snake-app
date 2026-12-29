package com.ariuan.snake

import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * The way connections take, server by server (snake-core daemon/path.go),
 * this device not among them. The core words text and the notes. The same
 * as mac/Sources/SnakeKit/Path.swift.
 */
data class NetworkPath(val text: String = "", val hops: List<Hop> = emptyList()) {
    data class Hop(
        /** router, server (a snakey one), wireguard or openvpn. */
        val kind: String,
        val name: String,
        /** passed, skipped or straight. */
        val state: String,
        /** How long an answer takes, in milliseconds. */
        val ms: Double? = null,
        /** The snakey protocol of the session with it. */
        val protocol: String = "",
        /** Fast hop could skip it. */
        val canSkip: Boolean = false,
        val notes: List<String> = emptyList(),
    ) {
        val isSkipped: Boolean get() = state == "skipped"

        /** This device is connected to it past the servers before it. */
        val isStraight: Boolean get() = state == "straight"

        /** The line under its name. */
        val stateText: String
            get() = listOfNotNull(
                when (state) {
                    "skipped" -> tr("Skipped")
                    "straight" -> tr("Connected straight to it")
                    else -> tr("Traffic goes through it")
                },
                ms?.let { tr("{0} ms", it.roundToInt().coerceAtLeast(1)) },
                protocol.controlsShown().ifEmpty { null },
                if (canSkip) tr("can be skipped") else null,
            ).joinToString(" \u00b7 ")
    }

    companion object {
        fun parse(json: String): NetworkPath {
            val o = JSONObject(json)
            val hops = o.optJSONArray("hops")
            return NetworkPath(
                text = o.optString("text"),
                hops = (0 until (hops?.length() ?: 0)).map { i ->
                    val h = hops!!.getJSONObject(i)
                    val notes = h.optJSONArray("notes")
                    Hop(
                        kind = h.optString("kind"),
                        name = h.optString("name"),
                        state = h.optString("state"),
                        ms = if (h.has("ms")) h.optDouble("ms") else null,
                        protocol = h.optString("protocol"),
                        canSkip = h.optBoolean("can_skip"),
                        notes = (0 until (notes?.length() ?: 0)).map { notes!!.optString(it) },
                    )
                },
            )
        }
    }
}

/** Whose path is shown: a policy's connections, those through an exit, or what comes after a tunnel's server. */
data class ShownPath(val query: String, val name: String) {
    companion object {
        fun of(policy: Policy) = ShownPath("policy=${policy.id}", policy.name.ifEmpty { tr("Policy {0}", policy.id) })
        fun of(exit: Exit) = ShownPath("exit=${pathPart(exit.id)}", exit.name)
        fun ofTunnel(id: String, name: String) = ShownPath("tunnel=${pathPart(id)}", name)
    }
}

/** Under the switch in the tunnel's editor. */
fun fastHopNote(): String =
    tr("Fast Hop: off by default. When the server passes your traffic on to further Snakey servers, Snake connects straight to the furthest one that allows it and skips the servers between. That server then sees this device's own address, so use it only with servers you trust. Passes must be on for the next one at every server on the way.")
