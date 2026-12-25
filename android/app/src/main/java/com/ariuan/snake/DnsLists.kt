package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/**
 * The lists behind "block DNS over HTTPS" and the names that turn encrypted
 * DNS off, for the whole device (config.DNSLists in snake-core). A list that
 * is null is the built-in one, which grows with new versions of Snake; an
 * empty one has nothing. An entry a line; one that starts with # is a comment,
 * or switched off.
 */
data class DnsLists(
    val names: List<String>? = null,
    val addresses: List<String>? = null,
    val canary: List<String>? = null,
    val rest: Map<String, String> = emptyMap(),
) {
    enum class Kind(val key: String) { Names("doh_domains"), Addresses("doh_addresses"), Canary("canary_domains") }

    val isEmpty: Boolean get() = this == DnsLists()

    operator fun get(k: Kind): List<String>? = when (k) {
        Kind.Names -> names
        Kind.Addresses -> addresses
        Kind.Canary -> canary
    }

    fun with(k: Kind, l: List<String>?): DnsLists = when (k) {
        Kind.Names -> copy(names = l)
        Kind.Addresses -> copy(addresses = l)
        Kind.Canary -> copy(canary = l)
    }

    fun toJson(): JSONObject = JSONObject().apply {
        putRest(rest)
        for (k in Kind.entries) this@DnsLists[k]?.let { put(k.key, JSONArray(it)) }
    }

    /**
     * These with what the core made of the lists that were changed in the
     * editor. The others stay, also when they were changed elsewhere meanwhile.
     */
    fun with(checked: DnsLists, changed: DnsLists): DnsLists =
        Kind.entries.fold(this) { l, k -> if (changed[k] == null) l else l.with(k, checked[k]) }

    companion object {
        fun from(o: JSONObject?): DnsLists =
            if (o == null) DnsLists()
            else Kind.entries.fold(DnsLists(rest = o.rest(Kind.entries.map { it.key }.toSet()))) { l, k -> if (o.optJSONArray(k.key) == null) l else l.with(k, o.strings(k.key)) }
    }
}

/** The lists in an editor, as text. */
data class DnsListsDraft(val texts: Map<DnsLists.Kind, String>, private val opened: Map<DnsLists.Kind, String>, private val preset: Map<DnsLists.Kind, String>) {
    fun text(k: DnsLists.Kind): String = texts[k].orEmpty()
    fun with(k: DnsLists.Kind, text: String): DnsListsDraft = copy(texts = texts + (k to text))
    fun isPreset(k: DnsLists.Kind): Boolean = text(k) == preset[k]
    fun withPreset(k: DnsLists.Kind): DnsListsDraft = with(k, preset[k].orEmpty())

    /** How many entries count. */
    fun count(k: DnsLists.Kind): Int = text(k).lineSequence().map { it.trim() }.count { it.isNotEmpty() && !it.startsWith("#") }

    /** The lists that were changed here, for the core to check. */
    val changed: DnsLists
        get() = DnsLists.Kind.entries.fold(DnsLists()) { l, k -> if (texts[k] == opened[k]) l else l.with(k, text(k).lines().filter { it.isNotBlank() }) }

    companion object {
        fun of(saved: DnsLists, preset: DnsLists): DnsListsDraft {
            val built = DnsLists.Kind.entries.associateWith { preset[it].orEmpty().joinToString("\n") }
            val now = DnsLists.Kind.entries.associateWith { saved[it]?.joinToString("\n") ?: built.getValue(it) }
            return DnsListsDraft(now, now, built)
        }
    }
}
