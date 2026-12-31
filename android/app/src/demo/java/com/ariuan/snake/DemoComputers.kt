package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject

/** Sample computers this phone manages, with a sample server (as the Mac app's DemoHelper). */
internal class DemoComputers {
    private val list = mutableListOf(Computer("studio", "Studio", "192.168.50.12:7446", "darwin", serverPin = "sha256:Hx2mKc0pV7rT9sW1yZ3bN5dF8gJ4lQ6eA0uI2oP7vXk"), Computer("nas", "Linux box", "192.168.50.20:7446", "linux"))
    private val policies = mutableListOf(
        PolicySwitch(1, "Browsers", true, text = "Connected to tunnel \u201cTokyo\u201d"),
        PolicySwitch(2, "Work", true, text = "Connected over Mamba \u00b7 Home VPS"),
        PolicySwitch(3, "Everything else", false, text = "Off"),
    )
    private var paused = false

    /** Studio's settings; the Linux box has an older Snake, which shows less. */
    private var config = """
        {"version":1,"mode":"connected",
         "tunnels":[
          {"id":"tokyo","name":"Tokyo","type":"wireguard","enabled":true,"conf":"[Interface]\nPrivateKey = (sample)\nAddress = 10.9.0.3/32\n[Peer]\nPublicKey = (sample)\nAllowedIPs = 0.0.0.0/0\nEndpoint = tokyo.example.net:51820\n"},
          {"id":"vps","name":"Home VPS","type":"snakey","enabled":true,"conf":"{}"}],
         "policies":[
          {"id":1,"name":"Browsers","enabled":true,"exit":"e1","apps":["/Applications/Safari.app"]},
          {"id":2,"name":"Work","enabled":true,"folder":"Office","exit":"e2","domains":["corp.example.com"]},
          {"id":3,"name":"Trackers","enabled":true,"exit":"block","domains":["ads.example.org"]},
          {"id":4,"name":"Everything else","enabled":false,"all_traffic":true,"exit":"e1"}],
         "use_exits":true,"exits":[
          {"id":"e1","name":"Tokyo","tunnels":["tokyo"],"kill_switch":true,"leak":{"block_dot":true}},
          {"id":"e2","name":"Home VPS","tunnels":["vps"]}],
         "rule_lists":${DemoLists.SAMPLES},"folders":[{"name":"Office"}],
         "profiles":[{"id":1,"name":"Home","policies":[1,2,3]},{"id":2,"name":"Travel","policies":[1,2,3,4]}],"default_profile":1,"profile_switches":true,
         "routers":[{"key":"O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=","name":"Flat","group":"Home","tunnel":"vps","offered":["Tokyo apps","Work"]}]}
    """.trimIndent()
    private var revision = 1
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

    // The same as on the Mac.
    private val toEnter = JSONArray().also { a ->
        listOf(Triple(28, 3, "Blue Vault"), Triple(3, 2, "Green Sidewinder"), Triple(14, 1, "Yellow Through"), Triple(40, 0, "Red Compass"), Triple(55, 4, "Purple Database"))
            .forEach { (n, color, name) -> a.put(JSONObject().put("n", n).put("color", color).put("name", name)) }
    }

    @Synchronized
    fun call(method: String, path: String, body: JSONObject): ApiResult {
        Thread.sleep(150)
        val parts = path.removePrefix("/v1/").split("/")
        return when {
            parts[0] == "remote" && parts[1] == "studio" -> all(method, parts.drop(2), body) ?: remote(method, parts.drop(2), body)
            parts[0] == "remote" -> remote(method, parts.drop(2), body)
            parts.getOrNull(1) == "nearby" -> ok("""[{"name":"Studio","addr":"192.168.50.12:7447"}]""")
            parts.getOrNull(1) == "pair" && parts.size == 2 -> ok(if (body.optString("where").contains("older")) JSONObject().put("id", "demo").put("icons", icons) else JSONObject().put("id", "demo").put("enter", true))
            parts.getOrNull(1) == "pair" -> if (body.optBoolean("match") || body.has("entered")) {
                val c = Computer("laptop", "Laptop", "192.168.50.23:7446")
                if (list.none { it.id == c.id }) list += c
                ok(json(c))
            } else {
                ok("""{"error":"the icons differ, so someone may be in between: stopped"}""")
            }
            method == "PUT" -> {
                val c = list.first { it.id == parts[1] }.copy(name = body.optString("name"), addr = body.optString("addr"))
                list.replaceAll { if (it.id == c.id) c else it }
                ok(json(c))
            }
            else -> {
                if (method == "DELETE") list.removeAll { it.id == parts[1] }
                ok(JSONArray(list.map(::json)).toString())
            }
        }
    }

    private fun json(c: Computer) = JSONObject().put("id", c.id).put("name", c.name).put("addr", c.addr).put("system", c.system).put("server_pin", c.serverPin)

    private fun ok(body: Any) = ApiResult(200, body.toString())

    private fun refused(why: String) = ApiResult(400, JSONObject().put("error", why).toString())

    /** What a computer that lets this phone do everything answers besides; null: nothing special. */
    private fun all(method: String, parts: List<String>, body: JSONObject): ApiResult? = when {
        parts[0].substringBefore('?') == "config" && method == "GET" -> ok(JSONObject(config).put("revision", "$revision"))
        parts[0].substringBefore('?') == "config" ->
            if (parts[0].substringAfter("revision=", "") != "$revision") {
                ApiResult(409, """{"error":"the settings changed meanwhile: read them again and redo the change"}""")
            } else {
                config = body.toString()
                revision++
                ok(fullStatus().put("revision", "$revision"))
            }
        parts[0] == "records" -> ok(records)
        parts[0].startsWith("path?") -> DemoPath.answer(parts[0].removePrefix("path?"), Config.parse(config), fullStatus().getJSONArray("policies"))
        parts[0].startsWith("logs") -> DemoDiagnostics.logs(parts[0])
        parts[0] == "lookup" -> DemoDiagnostics.lookup(body.toString())
        parts[0] == "lists" -> DemoLists.answer(parts.last(), body.toString())
        parts[0] == "rules" -> ok(DemoRules.check(body.toString()))
        parts[0] == "snakey" && parts.last() == "nearby" -> ok("""[{"name":"home-router","addr":"192.168.50.1:7445"}]""")
        parts[0] == "pause" || parts[0] == "resume" -> {
            paused = parts[0] == "pause"
            ok(fullStatus())
        }
        parts[0] == "test" -> ok("""{"action":"tunnel","policy":1,"policy_name":"Browsers","tunnels":["tokyo"],"kill_switch":true,"rule":"app","matched":true,"place":"away"}""")
        parts[0] == "status" || parts[0] == "tunnels" || parts[0] == "home" && method == "POST" && parts.last() == "check" -> ok(fullStatus())
        else -> null
    }

    private fun fullStatus(): JSONObject {
        val c = Config.parse(config)
        val running = c.profile(c.profilePick) ?: c.profile(c.defaultProfile)
        val ways = c.policies.map { p ->
            val (state, text) = when {
                !c.isOn(p, running?.id) -> "off" to "Off"
                p.effectiveAction == ACTION_BLOCK -> "block" to "Blocked"
                p.id == 2 -> "tunnel" to "Connected over Mamba \u00b7 Home VPS"
                else -> "tunnel" to "Connected to tunnel \u201cTokyo\u201d"
            }
            JSONObject().put("id", p.id).put("state", state).put("text", text)
        }
        return status().put("config_revision", "$revision").put("mode", c.mode).put("openvpn", true).put("snakey", true).put("policies", JSONArray(ways))
            .put("home", JSONObject().put("state", "away"))
            .also { o -> running?.let { o.put("profile", JSONObject().put("id", it.id).put("name", it.name).put("why", if (c.profilePick == it.id) PROFILE_PICKED else PROFILE_DEFAULT)) } }
    }

    private val records = """
        [{"time":"2026-12-22T09:40:08Z","network":"tcp","app":{"path":"/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking","owners":["/Applications/Safari.app/Contents/MacOS/Safari"]},"dst":"140.82.112.3:443","name":"github.com","verdict":{"action":"tunnel","policy":1,"policy_name":"Browsers","tunnels":["tokyo"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo","way":"Connected to tunnel \u201cTokyo\u201d"},
         {"time":"2026-12-22T09:40:06Z","network":"tcp","app":{"path":"/Applications/Mail.app/Contents/MacOS/Mail"},"dst":"10.20.3.4:993","name":"mail.corp.example.com","verdict":{"action":"tunnel","policy":2,"policy_name":"Work","tunnels":["vps"],"rule":"corp.example.com","matched":true},"via":"vps","way":"Connected over Mamba \u00b7 Home VPS"},
         {"time":"2026-12-22T09:40:05Z","network":"udp","app":{"path":"/usr/sbin/mDNSResponder"},"dst":"198.18.0.2:53","name":"example.net","verdict":{"action":"direct","matched":false},"via":"direct","lookup":true,"answers":["203.0.113.20"]},
         {"time":"2026-12-22T09:40:03Z","network":"tcp","app":{"path":"/Applications/News.app/Contents/MacOS/News"},"dst":"203.0.113.9:443","name":"ads.example.org","verdict":{"action":"block","policy":3,"policy_name":"Trackers","rule":"ads.example.org","matched":true},"via":"block","way":"Blocked"},
         {"time":"2026-12-22T09:40:01Z","network":"tcp","app":{"path":"/usr/bin/curl"},"dst":"198.51.100.20:443","name":"example.com","verdict":{"action":"direct","matched":false},"via":"direct","way":"Not tunnelled"}]
    """.trimIndent()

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
        .put("features", JSONArray(listOf("named_stars", "site_groups", "exits", "country", "selection", "selection_speed", "dns_protocol", "own_dns", "sniff_sni", "drop_mode", "webrtc", "mitm", "mitm_rules", "mitm_activity", "mitm_requests", "policy_mitm", "mitm_ech", "open_ech", "mitm_edit", "mitm_where", "mitm_rewrite", "mitm_rewrite_site", "keep_bodies", "all_private", "path", "policy_content")))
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

    /** The device comes at the tenth look and enters the right icons. */
    private fun pair(method: String, parts: List<String>, body: JSONObject): ApiResult {
        val p = pairing
        val next = when {
            method == "POST" && parts.isEmpty() -> {
                looks = 0
                ServerPairing("demo", ServerPairing.WAITING)
            }
            p == null -> return refused("no pairing in progress: start again")
            parts.getOrNull(1) == "cancel" -> p.copy(state = "canceled")
            p.state == ServerPairing.WAITING && ++looks >= 10 -> {
                server = server.copy(devices = server.devices + ServerDevice("Tablet", "sha256:sample-tablet", address = "10.98.0.4"))
                p.copy(state = ServerPairing.DONE, device = "Tablet")
            }
            else -> p
        }
        pairing = next
        return ok(
            JSONObject().put("id", next.id).put("state", next.state).put("device", next.device).put("nearby", true)
                .put("addresses", JSONArray().put("192.168.50.12:7445")).put("qr", "snakey-pair:192.168.50.12:7445")
                .also { if (next.state == ServerPairing.WAITING) it.put("enter", toEnter) },
        )
    }
}
