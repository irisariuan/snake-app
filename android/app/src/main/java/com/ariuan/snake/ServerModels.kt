package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

// A computer as a server for other devices, as a router is: a snakey
// server (devices connect to it), gateway mode (devices without an app
// use it as their router), an OpenVPN and a WireGuard server. The
// computer's helper keeps the setup (snake-core daemon/server.go):
//
//     GET /v1/server   what is set up, without private keys, and how it goes
//     PUT /v1/server   a new setup; keys left out are kept
//
// The same as the Mac app's SnakeKit (Server.swift, ServerSettings.swift).

private fun <T> array(list: List<T>, make: (T) -> Any): JSONArray = JSONArray().also { a -> list.forEach { a.put(make(it)) } }

/** A device the snakey server lets in. Its key's pin tells it apart. */
data class ServerDevice(val name: String, val pin: String, val mambaKey: String = "", val address: String = "")

/** A name for a device of gateway mode, by its address. */
data class GatewayDevice(val name: String, val address: String)

/** The servers for devices that have a VPN app but not Snake; key as in the helper's paths. */
enum class ServerVpn(val key: String, val title: String) {
    OPENVPN("openvpn", "OpenVPN"),
    WIREGUARD("wireguard", "WireGuard"),
}

/** A client of one of them; key: its certificate's name, or its public key. */
data class VpnClient(val vpn: ServerVpn, val key: String, val name: String, val address: String = "")

/**
 * The setup. Every field the helper sends is here, because a save
 * replaces the whole setup: a field left out would be switched off.
 */
data class ServerConfig(
    val on: Boolean = false,
    /** The name or address devices dial. */
    val host: String = "",
    /** The server's certificate (public), sent back as it came. */
    val cert: String = "",
    /** Viper's UDP port, and Boa's TCP port. */
    val port: Int = 0,
    val noViper: Boolean = false,
    /** Boa. */
    val ws: Boolean = false,
    val wsPath: String = "",
    /** 0: that protocol is off. */
    val mambaPort: Int = 0,
    val cobraPort: Int = 0,
    /** Devices and the computer find each other through the meeting point (an https address); no port has to be open. */
    val krait: Boolean = false,
    val kraitMeet: String = "",
    /** Servers that tell the computer its public address (none: the default). */
    val kraitStun: List<String> = emptyList(),
    val passthrough: Boolean = false,
    val congestion: String = "",
    val mtu: Int = 0,
    val address: String = "",
    /** What devices send through the server (none: everything). */
    val routes: List<String> = emptyList(),
    val devices: List<ServerDevice> = emptyList(),
    val gatewayOn: Boolean = false,
    /** The interface the gateway's devices are on ("": the real network's). */
    val gatewayInterface: String = "",
    val gatewayDevices: List<GatewayDevice> = emptyList(),
    /** Set by the helper; only sent back (JSON; "": none). */
    val gatewayHome: String = "",
    val openVpnOn: Boolean = false,
    /** 0: 1194. */
    val openVpnPort: Int = 0,
    val openVpnTcp: Boolean = false,
    val openVpnNetwork: String = "",
    /** Public certificates, sent back as they came. */
    val openVpnCa: String = "",
    val openVpnCert: String = "",
    val openVpnClients: List<VpnClient> = emptyList(),
    val wireGuardOn: Boolean = false,
    /** 0: 51820. */
    val wireGuardPort: Int = 0,
    val wireGuardNetwork: String = "",
    val wireGuardClients: List<VpnClient> = emptyList(),
    /** The computer may sleep while it serves. */
    val allowSleep: Boolean = false,
) {
    /** Never switched on and no port chosen: the helper then starts Viper and Mamba on their default ports. */
    val isNew: Boolean get() = cert.isEmpty() && port == 0 && mambaPort == 0 && cobraPort == 0 && !krait && !noViper

    /** Something is switched on. */
    val servesAny: Boolean get() = on || gatewayOn || openVpnOn || wireGuardOn

    fun clients(vpn: ServerVpn): List<VpnClient> = if (vpn == ServerVpn.OPENVPN) openVpnClients else wireGuardClients

    fun without(client: VpnClient): ServerConfig = copy(openVpnClients = openVpnClients - client, wireGuardClients = wireGuardClients - client)

    fun isOn(vpn: ServerVpn): Boolean = if (vpn == ServerVpn.OPENVPN) openVpnOn else wireGuardOn

    /** "UDP 1194", as in a router's port forwarding. */
    fun portText(vpn: ServerVpn): String = when (vpn) {
        ServerVpn.OPENVPN -> (if (openVpnTcp) "TCP " else "UDP ") + if (openVpnPort == 0) OPENVPN_PORT else openVpnPort
        ServerVpn.WIREGUARD -> "UDP " + if (wireGuardPort == 0) WIREGUARD_PORT else wireGuardPort
    }

    /** Whether a device has this name already (capitals do not count): every kind of device shares one set of names. */
    fun nameTaken(name: String): Boolean =
        (devices.map { it.name } + gatewayDevices.map { it.name } + (openVpnClients + wireGuardClients).map { it.name })
            .any { it.equals(name.trim(), ignoreCase = true) }

    /** What to do on the router at home. */
    fun portsNote(here: String): String {
        val ports = protocols.mapNotNull { it.second }
        if (ports.isEmpty()) return tr("Krait needs no port on your router. Devices find {0} through the meeting point, then connect to it directly.", here)
        val list = ports.joinToString(", ")
        return if (krait) {
            tr("To connect from outside your home, forward these ports to {0} on your router: {1}. Krait works without that.", here, list)
        } else {
            tr("To connect from outside your home, forward these ports to {0} on your router: {1}.", here, list)
        }
    }

    /** The protocols that are on, with "UDP 7443"; null: no port that devices must reach (Krait). */
    val protocols: List<Pair<SnakeyProtocol, String?>>
        get() = buildList {
            val p = if (port == 0) PORT else port
            val mamba = if (isNew) MAMBA_PORT else mambaPort
            if (mamba != 0) add(SnakeyProtocol.MAMBA to "UDP $mamba")
            if (krait) add(SnakeyProtocol.KRAIT to null)
            if (cobraPort != 0) add(SnakeyProtocol.COBRA to "TCP $cobraPort")
            if (!noViper) add(SnakeyProtocol.VIPER to "UDP $p")
            if (ws) add(SnakeyProtocol.BOA to "TCP $p")
        }

    fun toJson(): JSONObject = JSONObject()
        .put("on", on).put("host", host).put("cert", cert).put("port", port).put("no_viper", noViper).put("ws", ws).put("ws_path", wsPath)
        .put("mamba_port", mambaPort).put("cobra_port", cobraPort)
        .put("krait", krait).put("krait_meet", kraitMeet).put("krait_stun", array(kraitStun) { it }).put("passthrough", passthrough).put("congestion", congestion)
        .put("mtu", mtu).put("address", address).put("routes", array(routes) { it })
        .put("devices", array(devices) { JSONObject().put("name", it.name).put("pin", it.pin).put("mamba_key", it.mambaKey).put("address", it.address) })
        .put(
            "gateway",
            JSONObject().put("on", gatewayOn).put("interface", gatewayInterface)
                .put("devices", array(gatewayDevices) { JSONObject().put("name", it.name).put("address", it.address) })
                .also { if (gatewayHome.isNotEmpty()) it.put("home", JSONObject(gatewayHome)) },
        )
        .put(
            "openvpn",
            JSONObject().put("on", openVpnOn).put("port", openVpnPort).put("tcp", openVpnTcp).put("network", openVpnNetwork)
                .put("ca", openVpnCa).put("cert", openVpnCert).put("clients", clientsJson(openVpnClients, "cn")),
        )
        .put(
            "wireguard",
            JSONObject().put("on", wireGuardOn).put("port", wireGuardPort).put("network", wireGuardNetwork)
                .put("clients", clientsJson(wireGuardClients, "public_key")),
        )
        .put("allow_sleep", allowSleep)

    companion object {
        const val PORT = 4443
        const val MAMBA_PORT = 7443
        const val COBRA_PORT = 7443
        const val OPENVPN_PORT = 1194
        const val WIREGUARD_PORT = 51820
        const val ADDRESS = "10.98.0.1/24"
        const val OPENVPN_NETWORK = "10.99.0.0/24"
        const val WIREGUARD_NETWORK = "10.97.0.0/24"

        /** Where the server waits for a device to pair (TCP). */
        const val PAIR_PORT = 7445

        private fun clientsJson(list: List<VpnClient>, key: String) =
            array(list) { JSONObject().put("name", it.name).put(key, it.key).put("address", it.address) }

        private fun clients(o: JSONObject, vpn: ServerVpn, key: String) =
            o.objects("clients").map { VpnClient(vpn, it.optString(key), it.optString("name"), it.optString("address")) }

        fun from(o: JSONObject): ServerConfig {
            val g = o.optJSONObject("gateway") ?: JSONObject()
            val v = o.optJSONObject("openvpn") ?: JSONObject()
            val w = o.optJSONObject("wireguard") ?: JSONObject()
            return ServerConfig(
                on = o.optBoolean("on"), host = o.optString("host"), cert = o.optString("cert"), port = o.optInt("port"),
                noViper = o.optBoolean("no_viper"), ws = o.optBoolean("ws"), wsPath = o.optString("ws_path"),
                mambaPort = o.optInt("mamba_port"), cobraPort = o.optInt("cobra_port"),
                krait = o.optBoolean("krait"), kraitMeet = o.optString("krait_meet"), kraitStun = o.strings("krait_stun"), passthrough = o.optBoolean("passthrough"),
                congestion = o.optString("congestion"), mtu = o.optInt("mtu"), address = o.optString("address"), routes = o.strings("routes"),
                devices = o.objects("devices").map { ServerDevice(it.optString("name"), it.optString("pin"), it.optString("mamba_key"), it.optString("address")) },
                gatewayOn = g.optBoolean("on"), gatewayInterface = g.optString("interface"),
                gatewayDevices = g.objects("devices").map { GatewayDevice(it.optString("name"), it.optString("address")) },
                gatewayHome = g.optJSONObject("home")?.toString() ?: "",
                openVpnOn = v.optBoolean("on"), openVpnPort = v.optInt("port"), openVpnTcp = v.optBoolean("tcp"), openVpnNetwork = v.optString("network"),
                openVpnCa = v.optString("ca"), openVpnCert = v.optString("cert"), openVpnClients = clients(v, ServerVpn.OPENVPN, "cn"),
                wireGuardOn = w.optBoolean("on"), wireGuardPort = w.optInt("port"), wireGuardNetwork = w.optString("network"),
                wireGuardClients = clients(w, ServerVpn.WIREGUARD, "public_key"),
                allowSleep = o.optBoolean("allow_sleep"),
            )
        }
    }
}

/** How one part of the server goes. */
data class PartStatus(val on: Boolean = false, val running: Boolean = false, val error: String = "") {
    /** wanted is the switch on screen, which can be ahead of the helper's word for a moment. */
    fun text(wanted: Boolean): String = when {
        !wanted -> tr("Off")
        !on -> tr("Starting\u2026")
        error.isNotEmpty() -> sentence(error)
        running -> tr("On")
        else -> tr("Starting\u2026")
    }

    companion object {
        fun from(o: JSONObject?) = PartStatus(o?.optBoolean("on") == true, o?.optBoolean("running") == true, o?.optString("error") ?: "")
    }
}

/** What GET /v1/server answers: the setup and how each part goes. */
data class ServerView(
    /** null: nothing was ever set up. */
    val config: ServerConfig? = null,
    val status: PartStatus = PartStatus(),
    /** The line that sets a device up; "": inviteError says why there is none. */
    val invite: String = "",
    val inviteError: String = "",
    /** false: a helper from before Krait. */
    val hasKrait: Boolean = false,
    /** The server's room at the meeting point, which its owner may have to allow. Kept private: who knows it can see whether the server is on. */
    val kraitRoom: String = "",
    /** The server is at the meeting point: devices can find it. */
    val kraitOnline: Boolean = false,
    /** The connected devices' names, with the protocol each uses. */
    val sessions: Map<String, String> = emptyMap(),
    val gateway: PartStatus = PartStatus(),
    /** What devices of gateway mode set as their router and DNS server. */
    val gatewayAddress: String = "",
    val gatewayDns: String = "",
    val openVpn: PartStatus = PartStatus(),
    val openVpnConnected: Set<String> = emptySet(),
    /** null: a helper from before there was a WireGuard server. */
    val wireGuard: PartStatus? = null,
    val wireGuardConnected: Set<String> = emptySet(),
    val awakeError: String = "",
    val firewallError: String = "",
    /** The setup's file is damaged; the helper refuses changes. */
    val fileError: String = "",
    /** Which setup config is: a change of it is saved with this. null: an older helper, which does not look at it. */
    val revision: String? = null,
) {
    companion object {
        fun parse(text: String): ServerView {
            val o = JSONObject(text)
            val s = o.optJSONObject("status") ?: JSONObject()
            val g = o.optJSONObject("gateway") ?: JSONObject()
            val v = o.optJSONObject("openvpn") ?: JSONObject()
            val w = o.optJSONObject("wireguard")
            val serving = o.optJSONObject("serving") ?: JSONObject()
            fun names(p: JSONObject?) = p?.objects("connected")?.map { it.optString("name") }?.toSet() ?: emptySet()
            return ServerView(
                config = o.optJSONObject("config")?.let(ServerConfig::from),
                status = PartStatus.from(s), invite = s.optString("invite"), inviteError = s.optString("invite_error"),
                hasKrait = s.has("krait"), kraitRoom = s.optString("krait_room"), kraitOnline = s.optBoolean("krait_online"),
                sessions = s.objects("sessions").associate { it.optString("device") to it.optString("transport") },
                gateway = PartStatus.from(g), gatewayAddress = g.optString("address"), gatewayDns = g.optString("dns"),
                openVpn = PartStatus.from(v), openVpnConnected = names(v),
                wireGuard = w?.let(PartStatus::from), wireGuardConnected = names(w),
                awakeError = serving.optString("awake_error"), firewallError = serving.optString("firewall_error"),
                fileError = o.optString("file_error"),
                revision = o.optString("revision").ifEmpty { null },
            )
        }
    }
}

/** The server waiting for one device to pair by icons (snake-core snakey/wait.go). An older helper only compares: enter stays empty. */
data class ServerPairing(
    val id: String,
    val state: String,
    val icons: List<PairJoin.Icon> = emptyList(),
    /** The name the device was added under. */
    val device: String = "",
    val error: String = "",
    val addresses: List<String> = emptyList(),
    val qr: String = "",
    /** Devices on this network can find the server by themselves. */
    val nearby: Boolean = false,
    /** The icons to enter on the device. */
    val enter: List<PairJoin.Icon> = emptyList(),
    /** A device that cannot take them waits: its icons can be compared instead. */
    val older: Older? = null,
    /** Such a device came, but this wait can no longer compare. */
    val olderRefused: Boolean = false,
    /** Such a device came, which asks for 7 icons: when it connects again, its icons can be compared. */
    val olderAgain: Boolean = false,
) {
    data class Older(val from: String, val icons: List<PairJoin.Icon>)

    /** The icons to compare now, if any. chosen: the person wants to compare an older device's. */
    fun compared(chosen: Boolean): List<PairJoin.Icon>? = when {
        state == ICONS || state == OTHER -> icons
        state == WAITING && chosen -> older?.icons
        else -> null
    }

    val isOver: Boolean get() = state != WAITING && state != ICONS && state != OTHER

    companion object {
        /** No device yet, or an older one waits; icons shown; matched here, the device has not answered; paired. Anything else ends the wait. */
        const val WAITING = "waiting"
        const val ICONS = "icons"
        const val OTHER = "other"
        const val DONE = "done"

        fun parse(text: String): ServerPairing {
            val o = JSONObject(text)
            return ServerPairing(
                o.optString("id"), o.optString("state"),
                icons(o, "icons"),
                o.optString("device"), o.optString("error"), o.strings("addresses"), o.optString("qr"), o.optBoolean("nearby"),
                icons(o, "enter"), o.optJSONObject("older")?.let { Older(it.optString("from"), icons(it, "icons")) }, o.optBoolean("older_refused"), o.optBoolean("older_again"),
            )
        }

        private fun icons(o: JSONObject, key: String) = o.objects(key).map { PairJoin.Icon.from(it) }
    }
}

/**
 * A new client's profile. It holds the client's private key, which the
 * computer does not keep, so it is handed out once.
 */
data class VpnProfile(val vpn: ServerVpn, val name: String, val profile: String) {
    /** The client's name without what a file name cannot hold. The WireGuard apps name the tunnel after the file and take 15 of these characters. */
    val fileName: String
        get() = if (vpn == ServerVpn.WIREGUARD) {
            name.map { if (it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it in "_=+.-") it else '-' }.joinToString("")
                .trimStart('.', '-').take(15).trim('.', '-').ifEmpty { "client" } + ".conf"
        } else {
            name.map { if (it in "/\\:*?\"<>|" || it.isISOControl()) '-' else it }.joinToString("").trim('.', ' ').ifEmpty { "client" } + ".ovpn"
        }

    /** Never in a log. */
    override fun toString() = "VpnProfile($vpn, $name)"
}

/**
 * The server's settings as a form edits them: numbers and lists are text
 * while they are typed. applyTo changes only what the form shows, so
 * devices added meanwhile stay.
 */
data class ServerSettings(
    val host: String,
    val mamba: Boolean,
    val mambaPort: String,
    val cobra: Boolean,
    val cobraPort: String,
    val krait: Boolean,
    /** The meeting point's address, https://... */
    val kraitMeet: String,
    /** STUN servers, as host:port (none: the default). */
    val kraitStun: String,
    val viper: Boolean,
    val boa: Boolean,
    val port: String,
    val passthrough: Boolean,
    val bbr: Boolean,
    val address: String,
    val routes: String,
    val mtu: String,
    val gatewayInterface: String,
    val openVpnPort: String,
    val openVpnTcp: Boolean,
    val openVpnNetwork: String,
    val wireGuardPort: String,
    val wireGuardNetwork: String,
    /** The servers that use their ports now: "snakey", "openvpn", "wireguard". */
    private val on: Set<String>,
) {
    constructor(c: ServerConfig) : this(
        host = c.host,
        // A server that was never switched on shows what it would start with.
        mamba = c.mambaPort != 0 || c.isNew,
        mambaPort = c.mambaPort.text(ServerConfig.MAMBA_PORT),
        cobra = c.cobraPort != 0,
        cobraPort = c.cobraPort.text(ServerConfig.COBRA_PORT),
        krait = c.krait,
        kraitMeet = c.kraitMeet,
        kraitStun = c.kraitStun.joinToString(", "),
        viper = !c.noViper,
        boa = c.ws,
        port = c.port.text(ServerConfig.PORT),
        passthrough = c.passthrough,
        bbr = c.congestion == "bbr",
        address = c.address,
        routes = c.routes.joinToString(", "),
        mtu = if (c.mtu == 0) "" else c.mtu.toString(),
        gatewayInterface = c.gatewayInterface,
        openVpnPort = c.openVpnPort.text(ServerConfig.OPENVPN_PORT),
        openVpnTcp = c.openVpnTcp,
        openVpnNetwork = c.openVpnNetwork,
        wireGuardPort = c.wireGuardPort.text(ServerConfig.WIREGUARD_PORT),
        wireGuardNetwork = c.wireGuardNetwork,
        on = buildSet {
            if (c.on) add(SNAKEY)
            ServerVpn.entries.forEach { if (c.isOn(it)) add(it.key) }
        },
    )

    fun applyTo(c: ServerConfig): ServerConfig {
        val ovpn = number(openVpnPort) ?: 0
        val wg = number(wireGuardPort) ?: 0
        return c.copy(
            host = host.trim(),
            mambaPort = if (mamba) number(mambaPort) ?: 0 else 0,
            cobraPort = if (cobra) number(cobraPort) ?: 0 else 0,
            krait = krait,
            kraitMeet = kraitMeet.trim(),
            kraitStun = list(kraitStun),
            noViper = !viper,
            ws = boa,
            port = number(port) ?: ServerConfig.PORT,
            passthrough = passthrough,
            congestion = if (bbr) "bbr" else if (c.congestion == "bbr") "" else c.congestion,
            address = address.trim(),
            routes = list(routes),
            mtu = number(mtu) ?: 0,
            gatewayInterface = gatewayInterface.trim(),
            openVpnPort = if (ovpn == ServerConfig.OPENVPN_PORT && c.openVpnPort == 0) 0 else ovpn,
            openVpnTcp = openVpnTcp,
            openVpnNetwork = openVpnNetwork.trim(),
            wireGuardPort = if (wg == ServerConfig.WIREGUARD_PORT && c.wireGuardPort == 0) 0 else wg,
            wireGuardNetwork = wireGuardNetwork.trim(),
        )
    }

    /** What is wrong with the form, or null. The helper checks the rest (addresses that overlap a network, for example). */
    val problem: String?
        get() {
            hostProblem(host)?.let { return it }
            if (!mamba && !krait && !cobra && !viper && !boa) return tr("Turn on at least one protocol.")
            if (krait) meetProblem(kraitMeet)?.let { return it }
            // Two programs cannot listen on one port of the same kind. A
            // server that is off does not hold its ports against another.
            val used = mutableListOf(Port(tr("Pairing"), SNAKEY, "TCP", ServerConfig.PAIR_PORT))
            fun take(name: String, text: String, kind: String, by: String = SNAKEY): String? {
                val n = number(text)?.takeIf { it in 1..65535 } ?: return tr("{0} needs a port from 1 to 65535.", name)
                used.firstOrNull { it.kind == kind && it.port == n && (it.by == by || (it.by in on && by in on)) }
                    ?.let { return tr("{0} already uses {1} port {2}. Give {3} another.", it.name, kind, n, name) }
                used += Port(name, by, kind, n)
                return null
            }
            if (mamba) take("Mamba", mambaPort, "UDP")?.let { return it }
            if (viper) take("Viper", port, "UDP")?.let { return it }
            if (boa) take("Boa", port, "TCP")?.let { return it }
            if (cobra) take("Cobra", cobraPort, "TCP")?.let { return it }
            take("OpenVPN", openVpnPort, if (openVpnTcp) "TCP" else "UDP", ServerVpn.OPENVPN.key)?.let { return it }
            take("WireGuard", wireGuardPort, "UDP", ServerVpn.WIREGUARD.key)?.let { return it }
            if (mtu.isNotBlank() && number(mtu)?.let { it in 576..1372 } != true) {
                return tr("The packet size (MTU) goes from 576 to 1372. Leave it empty for the default.")
            }
            return null
        }

    private class Port(val name: String, val by: String, val kind: String, val port: Int)

    companion object {
        private const val SNAKEY = "snakey"

        private fun Int.text(default: Int): String = (if (this == 0) default else this).toString()

        private fun list(text: String): List<String> = text.split(Regex("[,\\s]+")).filter { it.isNotEmpty() }

        /** The meeting point's address. The helper checks it further, and takes http:// for one on the home network. */
        private fun meetProblem(text: String): String? {
            val url = text.trim()
            if (url.isEmpty()) return tr("Krait needs a meeting point. Enter its address, such as https://meet.example.org.")
            // Not its host: URI gives none for a name with an underscore or
            // letters outside ASCII, which the helper takes.
            val whole = runCatching { java.net.URI(url) }.getOrNull()?.let { it.scheme?.lowercase() in listOf("https", "http") && !it.rawAuthority.isNullOrEmpty() } == true
            return if (whole) null else tr("Write the meeting point’s whole address, such as https://meet.example.org.")
        }

        /** Digits only: toInt reads "+5" and "-5" too. */
        private fun number(text: String): Int? = text.trim().takeIf { t -> t.isNotEmpty() && t.all { it in '0'..'9' } }?.toIntOrNull()

        /** A host as the helper takes it: a name or an address, no port. */
        fun hostProblem(text: String): String? {
            val h = text.trim()
            return if (h.any { it == '/' || it.isWhitespace() } || h.startsWith("[") || h.count { it == ':' } == 1) {
                tr("Write the address without https:// and without a port.")
            } else {
                null
            }
        }
    }
}

private const val DEVICE_PREFIX = "snakey-device:"

/**
 * The device in a pasted device code (snakey-protocol
 * cmd/snakey/devicecode.go) or in a pasted pin ("sha256:…"), named as the
 * code says; null when the text holds neither.
 */
fun serverDeviceIn(text: String): ServerDevice? {
    val t = text.trim()
    val at = t.indexOf(DEVICE_PREFIX)
    if (at < 0) return if (isPin(t)) ServerDevice("", t) else null
    return try {
        // Line breaks a mail program put in the middle are dropped.
        val body = t.substring(at + DEVICE_PREFIX.length).filterNot { it.isWhitespace() }.trimEnd('=')
        val o = JSONObject(String(java.util.Base64.getUrlDecoder().decode(body)))
        val pin = o.optString("pin")
        if (o.optInt("v") == 1 && isPin(pin)) ServerDevice(o.optString("name"), pin, o.optString("mamba_key")) else null
    } catch (e: Exception) {
        null
    }
}

/**
 * What this device hands to the server's owner: its name, its pin and its
 * Mamba key in one line, read back by [serverDeviceIn]. Public keys only.
 * "" when the tunnel is not snakey.
 */
val Tunnel.snakeyDeviceCode: String
    get() {
        val (name, pin) = snakeyDevice ?: return ""
        if (!isPin(pin)) return ""
        val o = JSONObject().put("v", 1).put("pin", pin)
        if (name.isNotEmpty()) o.put("name", name)
        if (snakeyMambaKey.isNotEmpty()) o.put("mamba_key", snakeyMambaKey)
        return DEVICE_PREFIX + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(o.toString().toByteArray())
    }

/** "sha256:" and 32 bytes as base64 without padding. */
private fun isPin(text: String): Boolean {
    val body = text.removePrefix("sha256:")
    return body.length == 43 && body != text && runCatching { java.util.Base64.getDecoder().decode("$body=").size == 32 }.getOrDefault(false)
}
