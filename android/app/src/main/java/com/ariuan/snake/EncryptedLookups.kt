package com.ariuan.snake

/**
 * The DNS server of a policy, a folder or the global settings as an editor shows it: what is typed
 * so far, which may not be a whole setting yet (snake-core config.Leak: a server asked encrypted
 * needs the name on its certificate). The same as mac/Sources/SnakeKit/EncryptedLookups.swift.
 */
data class DnsChoice(
    val server: String = "",
    /** TLS, HTTPS or "" (not encrypted). */
    val over: String = "",
    /** The name on the server's certificate, and the path of DNS over HTTPS; empty: the usual one. */
    val name: String = "",
    val path: String = "",
    /** "Another server" is picked; its address may still be to be typed. */
    val own: Boolean = server.isNotEmpty() && server != DNS_ANNOUNCED,
) {
    val usualName: String? get() = names[server]

    /** Whether a server of one's own is named, which can be asked encrypted. */
    val hasServer: Boolean get() = server.isNotEmpty() && server != DNS_ANNOUNCED

    /** Encrypted is chosen, but its name is still to be typed. */
    val nameMissing: Boolean get() = hasServer && over.isNotEmpty() && name.isEmpty() && usualName == null

    /** Its address or its name is still to be typed. */
    val incomplete: Boolean get() = (own && !hasServer) || nameMissing

    /** Why it is not taken yet, for the person. */
    val missing: String?
        get() = when {
            nameMissing -> tr("Enter the name on the certificate of {0} first: until then the DNS server stays as it was.", server)
            incomplete -> tr("Enter the address of the DNS server first: until then it stays as it was.")
            else -> null
        }

    /**
     * leak with this. While it is incomplete, leak keeps what it has: a server that was asked
     * encrypted does not become another one that is not, only because the new one's name is still
     * to be typed.
     */
    fun putInto(leak: Leak): Leak {
        if (incomplete) return leak
        val whole = hasServer && over.isNotEmpty()
        return leak.copy(
            dnsServer = server,
            dnsProtocol = if (whole) over else "",
            dnsTlsName = if (whole) name else "",
            dnsDohPath = if (whole && over == HTTPS) path else "",
        )
    }

    /** "9.9.9.9 over TLS". */
    val text: String
        get() = when {
            !hasServer -> tr("the tunnel's own")
            over == TLS -> tr("{0} over TLS", server)
            over == HTTPS -> tr("{0} over HTTPS", server)
            else -> server
        }

    companion object {
        const val TLS = "dot"
        const val HTTPS = "doh"

        fun of(l: Leak) = DnsChoice(l.dnsServer, l.dnsProtocol.takeIf { it == TLS || it == HTTPS } ?: "", l.dnsTlsName, l.dnsDohPath)

        /** Certificate names of well-known servers (snake-core config.resolverNames): nobody needs to type these. */
        private val names = mapOf(
            "9.9.9.9" to "dns.quad9.net", "149.112.112.112" to "dns.quad9.net", "9.9.9.11" to "dns11.quad9.net",
            "1.1.1.1" to "cloudflare-dns.com", "1.0.0.1" to "cloudflare-dns.com",
            "8.8.8.8" to "dns.google", "8.8.4.4" to "dns.google",
            "94.140.14.14" to "dns.adguard-dns.com", "94.140.15.15" to "dns.adguard-dns.com",
            "208.67.222.222" to "dns.opendns.com", "208.67.220.220" to "dns.opendns.com",
            "194.242.2.2" to "dns.mullvad.net",
        )
    }
}

/** What is typed about the DNS server while its editor is open; the leak protection has it once it is a whole setting. */
data class DnsDraft(
    val typed: DnsChoice,
    /** What the leak protection held after that. */
    val kept: DnsChoice,
) {
    /** What to show: what is typed, unless leak changed otherwise since (a refused save undone, a change in another app). */
    fun shown(leak: Leak): DnsChoice = DnsChoice.of(leak).let { if (it == kept) typed else it }

    companion object {
        fun of(leak: Leak) = DnsDraft(DnsChoice.of(leak), DnsChoice.of(leak))
    }
}
