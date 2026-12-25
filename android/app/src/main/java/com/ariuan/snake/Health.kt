package com.ariuan.snake

import org.json.JSONObject
import java.text.Collator
import java.util.Locale
import kotlin.math.roundToInt

/** What Snake's checks of a tunnel found (snake-core daemon/health.go). The same as mac/Sources/SnakeKit/Health.swift. */
data class TunnelHealth(
    /** So many checks in a row got no answer that a policy's other tunnels go first. */
    val down: Boolean = false,
    /** Why the last check got no answer. */
    val error: String = "",
    /** How long an answer takes, in milliseconds. */
    val rttMs: Double? = null,
    /** How fast downloads through it are, in Mbit/s, while a policy goes by that. */
    val mbps: Double? = null,
    /** How the internet sees the tunnel's connections: the address, and the country's code of two letters. */
    val exitIp: String = "",
    val country: String = "",
    val countryError: String = "",
) {
    /** One line for the tunnel's row, "" when there is nothing to say. */
    val text: String
        get() = when {
            // No fault: it leads to its server's own network alone.
            error == "the tunnel does not lead to the internet" -> capital(error)
            error.isNotEmpty() && down -> tr("Nothing answers through it: {0}", said(error))
            error.isNotEmpty() -> tr("No answer to the last check: {0}", said(error))
            else -> listOfNotNull(
                rttMs?.let { tr("Answers in {0} ms", it.roundToInt().coerceAtLeast(1)) },
                mbps?.takeIf { it > 0 }?.let { tr("downloads at {0} Mbit/s", String.format(Locale.getDefault(), if (it < 9.95) "%.1f" else "%.0f", it.coerceAtLeast(0.1))) },
                when {
                    country.isNotEmpty() -> tr("comes out in {0}", countryName(country)) + if (exitIp.isEmpty()) "" else " ($exitIp)"
                    countryError.isNotEmpty() -> tr("country not known")
                    else -> null
                },
            ).joinToString(" \u00b7 ")
        }

    companion object {
        fun from(o: JSONObject) = TunnelHealth(
            down = o.optBoolean("down"),
            error = o.optString("error"),
            rttMs = if (o.has("rtt_ms")) o.optDouble("rtt_ms") else null,
            mbps = if (o.has("mbps")) o.optDouble("mbps") else null,
            exitIp = o.optString("exit_ip"),
            country = o.optString("country"),
            countryError = o.optString("country_error"),
        )
    }
}

/** What to show of a tunnel's health: nothing while it does not run or was not checked yet. */
fun TunnelStatus.healthText(checking: Boolean): String? = when {
    checking -> tr("Checking\u2026")
    !running || isRestarting -> null
    else -> health?.text?.ifEmpty { null }
}

/** A country's name in the app's language, or its code of two letters where the system does not know it. */
fun countryName(code: String, locale: Locale = Locale.getDefault()): String =
    Locale.Builder().runCatching { setRegion(code).build().getDisplayCountry(locale) }.getOrNull()?.ifEmpty { null } ?: code

/** The countries to choose from, code and name, by name. keeping is in it even if the system does not know it. */
fun countries(keeping: String = "", locale: Locale = Locale.getDefault()): List<Pair<String, String>> {
    val order = Collator.getInstance(locale)
    val known = Locale.getISOCountries().map { it to countryName(it, locale) }.sortedWith { a, b -> order.compare(a.second, b.second) }
    return if (keeping.isEmpty() || known.any { it.first == keeping }) known else known + (keeping to countryName(keeping, locale))
}
