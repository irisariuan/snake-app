package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/** Sample computers this phone manages, with a sample server (as the Mac app's DemoHelper). */
internal class DemoComputers {
    private val list = mutableListOf(Computer("studio", "Studio", "192.168.50.12:7446"), Computer("nas", "Linux box", "192.168.50.20:7446"))
    private val policies = mutableListOf(
        PolicySwitch(1, "Browsers", true, text = "Connected to tunnel \u201cTokyo\u201d"),
        PolicySwitch(2, "Work", true, text = "Connected over Mamba \u00b7 Home VPS"),
        PolicySwitch(3, "Everything else", false, text = "Off"),
    )
    private var paused = false
    private var pairing: ServerPairing? = null
    private var looks = 0
    private var server = ServerConfig(
        on = true, host = "home.example.org", cert = "(sample)", port = ServerConfig.PORT, mambaPort = ServerConfig.MAMBA_PORT,
        devices = listOf(ServerDevice("Phone", "sha256:sample-phone", "(sample)", "10.98.0.2"), ServerDevice("Work Laptop", "sha256:sample-laptop", "(sample)", "10.98.0.3")),
        gatewayOn = true, gatewayDevices = listOf(GatewayDevice("Living Room TV", "192.168.50.31")),
        openVpnOn = true, openVpnClients = listOf(VpnClient(ServerVpn.OPENVPN, "c0123456789abcdef", "Old Tablet", "10.99.0.2")),
        wireGuardOn = true, wireGuardClients = listOf(VpnClient(ServerVpn.WIREGUARD, "(sample)", "E-Reader", "10.97.0.2")),
    )

    private val icons = JSONArray().also { a ->
        listOf(0 to "Fork", 9 to "Relay", 21 to "Globe", 28 to "Vault", 37 to "Tower", 48 to "Bolt", 62 to "Umbrella")
            .forEach { (n, name) -> a.put(JSONObject().put("n", n).put("name", name)) }
    }

    @Synchronized
    fun call(method: String, path: String, body: JSONObject): ApiResult {
        Thread.sleep(150)
        val parts = path.removePrefix("/v1/").split("/")
        return when {
            parts[0] == "remote" -> remote(method, parts.drop(2), body)
            parts.getOrNull(1) == "nearby" -> ok("""[{"name":"Studio","addr":"192.168.50.12:7447"}]""")
            parts.getOrNull(1) == "pair" && parts.size == 2 -> ok(JSONObject().put("id", "demo").put("icons", icons))
            parts.getOrNull(1) == "pair" -> if (body.optBoolean("match")) {
                val c = Computer("laptop", "Laptop", "192.168.50.23:7446")
                if (list.none { it.id == c.id }) list += c
                ok(json(c))
            } else {
                ok("""{"error":"the icons differ, so someone may be in between: stopped"}""")
            }
            method == "PUT" -> {
                val c = Computer(parts[1], body.optString("name"), body.optString("addr"))
                list.replaceAll { if (it.id == c.id) c else it }
                ok(json(c))
            }
            else -> {
                if (method == "DELETE") list.removeAll { it.id == parts[1] }
                ok(JSONArray(list.map(::json)).toString())
            }
        }
    }

    private fun json(c: Computer) = JSONObject().put("id", c.id).put("name", c.name).put("addr", c.addr)

    private fun ok(body: Any) = ApiResult(200, body.toString())

    private fun refused(why: String) = ApiResult(400, JSONObject().put("error", why).toString())

    private fun remote(method: String, parts: List<String>, body: JSONObject): ApiResult = when (parts[0]) {
        "policies" -> {
            parts.getOrNull(1)?.toIntOrNull()?.let { id ->
                val on = body.optBoolean("on")
                policies.replaceAll { if (it.id == id) it.copy(on = on, text = if (on) "Connected to tunnel \u201cTokyo\u201d" else "Off") else it }
            }
            ok(JSONArray(policies.map { JSONObject().put("id", it.id).put("name", it.name).put("on", it.on).put("text", it.text) }))
        }
        "server" -> server(method, parts.drop(1), body)
        "pause", "resume" -> {
            paused = parts[0] == "pause"
            ok(status())
        }
        else -> ok(status())
    }

    private fun status() = JSONObject().put("version", "demo").put("running", true)
        .also { if (paused) it.put("paused", JSONObject()) }
        .put(
            "tunnels",
            JSONArray()
                .put(JSONObject().put("id", "tokyo").put("name", "Tokyo").put("type", "wireguard").put("running", true).put("last_handshake", "2026-12-21T09:40:00Z").put("rx", 48_300_000).put("tx", 5_200_000))
                .put(JSONObject().put("id", "vps").put("name", "Home VPS").put("type", "snakey").put("running", true).put("protocol", "Mamba").put("last_handshake", "2026-12-21T09:40:00Z").put("rx", 96_600_000).put("tx", 10_400_000)),
        )

    private fun server(method: String, parts: List<String>, body: JSONObject): ApiResult {
        val vpn = ServerVpn.entries.firstOrNull { it.key == parts.getOrNull(0) }
        when {
            parts.getOrNull(0) == "pair" -> return pair(method, parts.drop(1), body)
            // As the helper does: a save never changes these clients.
            method == "PUT" -> server = ServerConfig.from(body).copy(openVpnClients = server.openVpnClients, wireGuardClients = server.wireGuardClients)
            method == "DELETE" && vpn != null -> server.clients(vpn).filter { it.name == parts[2] }.forEach { server = server.without(it) }
            method == "POST" && vpn != null -> {
                val name = body.optString("name")
                if (server.nameTaken(name)) return refused("a device is already called \"$name\"")
                val c = VpnClient(vpn, "sample-$name", name, if (vpn == ServerVpn.OPENVPN) "10.99.0.9" else "10.97.0.9")
                server = if (vpn == ServerVpn.OPENVPN) server.copy(openVpnClients = server.openVpnClients + c) else server.copy(wireGuardClients = server.wireGuardClients + c)
                val key = "A".repeat(43) + "="
                val host = body.optString("host")
                val text = if (vpn == ServerVpn.OPENVPN) {
                    "# Sample profile\nclient\nremote $host 1194 udp\n"
                } else {
                    "[Interface]\nPrivateKey = $key\nAddress = 10.97.0.9/32\nDNS = 198.18.0.2\n\n[Peer]\nPublicKey = $key\nAllowedIPs = 0.0.0.0/0, ::/0\nEndpoint = $host:51820\n"
                }
                return ok(JSONObject().put("name", name).put("profile", text))
            }
        }
        return ok(view())
    }

    private fun view(): JSONObject {
        fun part(on: Boolean) = JSONObject().put("on", on).put("running", on)
        val c = server
        return JSONObject().put("config", c.toJson())
            .put(
                "status",
                part(c.on).put("invite", if (c.on && c.host.isNotEmpty()) "snakey-invite:c2FtcGxlLWludml0ZQ" else "")
                    .put("sessions", JSONArray().also { a -> c.devices.firstOrNull()?.takeIf { c.on }?.let { a.put(JSONObject().put("device", it.name).put("transport", "mamba")) } }),
            )
            .put("gateway", part(c.gatewayOn).put("address", "192.168.50.12").put("dns", "198.18.0.2"))
            .put("openvpn", part(c.openVpnOn)).put("wireguard", part(c.wireGuardOn)).put("serving", JSONObject().put("awake", true))
    }

    /** The device comes at the tenth look and always agrees. */
    private fun pair(method: String, parts: List<String>, body: JSONObject): ApiResult {
        val p = pairing
        val next = when {
            method == "POST" && parts.isEmpty() -> {
                looks = 0
                ServerPairing("demo", ServerPairing.WAITING)
            }
            p == null -> return refused("no pairing in progress: start again")
            parts.getOrNull(1) == "answer" -> p.copy(state = if (body.optBoolean("match")) ServerPairing.OTHER else "failed")
            parts.getOrNull(1) == "cancel" -> p.copy(state = "canceled")
            p.state == ServerPairing.WAITING && ++looks >= 10 -> p.copy(state = ServerPairing.ICONS)
            p.state == ServerPairing.OTHER -> {
                server = server.copy(devices = server.devices + ServerDevice("Tablet", "sha256:sample-tablet", address = "10.98.0.4"))
                p.copy(state = ServerPairing.DONE, device = "Tablet")
            }
            else -> p
        }
        pairing = next
        return ok(
            JSONObject().put("id", next.id).put("state", next.state).put("device", next.device).put("nearby", true)
                .put("addresses", JSONArray().put("192.168.50.12:7445")).put("qr", "snakey-pair:192.168.50.12:7445")
                .also { if (next.state == ServerPairing.ICONS || next.state == ServerPairing.OTHER) it.put("icons", icons) },
        )
    }
}
