package com.ariuan.snake

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** A snakey tunnel's settings as the core makes them from an invite (sample keys). */
private fun sampleSnakey(device: String): JSONObject = JSONObject()
    .put("name", device)
    .put("pin", "sha256:q3Jt0b8Yc1W2u5Xn9kD7aLr4ZpVfE6sHmGiTyNoQ1cE")
    .put("cert", "-----BEGIN CERTIFICATE-----\n(sample)\n-----END CERTIFICATE-----\n")
    .put("key", "-----BEGIN PRIVATE KEY-----\n(sample)\n-----END PRIVATE KEY-----\n")
    .put("server_pin", "sha256:Hx2mKc0pV7rT9sW1yZ3bN5dF8gJ4lQ6eA0uI2oP7vXk")
    .put("mamba", JSONObject().put("addr", "vps.example.net:7443").put("server_key", "kX9uG2bP6tR1mW8yQ4zL7nV3cF5hJ0aE2sD9oI6pU1g=").put("key", "(sample)").put("pub", "Zt4qN8vB2xK6mR0wP3yH7cL1fJ5sG9dA4eU8iO2nT6k="))
    .put("quic", JSONObject().put("addr", "vps.example.net:443").put("knock_key", "(sample)"))
    .put("ws", JSONObject().put("url", "wss://cdn.example.net/snakey"))

/** Sample data in place of the core: to look at the app without it. */
object CoreFactory {
    fun create(dir: File, host: CoreHost): CoreApi = DemoCore()
}

private class DemoCore : CoreApi {
    override val demo: Boolean get() = true
    override val version: String get() = "demo"

    @Volatile
    private var on = false

    /** null: not paused; "": until resumed; else when it ends (RFC 3339). */
    @Volatile
    private var pausedUntil: String? = null

    @Volatile
    private var config: String = """
        {"version":1,"mode":"connected",
         "tunnels":[
          {"id":"tokyo","name":"Tokyo","type":"wireguard","enabled":true,"conf":"[Interface]\nPrivateKey = (sample)\nAddress = 10.9.0.2/32\n[Peer]\nPublicKey = (sample)\nAllowedIPs = 0.0.0.0/0\nEndpoint = tokyo.example.net:51820\n"},
          {"id":"office","name":"Office","type":"wireguard","enabled":true,"conf":"[Interface]\nPrivateKey = (sample)\nAddress = 10.20.0.7/32\n[Peer]\nPublicKey = (sample)\nAllowedIPs = 10.20.0.0/16\nEndpoint = vpn.example.com:51820\n"},
          {"id":"home-vps","name":"Home VPS","type":"snakey","enabled":true,"conf":"__SNAKEY__"}],
         "policies":[
          {"id":1,"name":"Browsers","enabled":true,"exit":"e1","apps":["id:com.android.chrome","id:org.mozilla.firefox"],"exclude_apps":["id:com.android.vending"],"domains":["example.jp","redirect:old.example.com;to:new.example.com"],"asns":[13335],"mitm":["example.com","!bank.example.com","news.example","drop:news.example/ads"],"mitm_lists":["No Ads in Pages"],"mitm_auto":true,"content":${DemoInterception.CONTENT}},
          {"id":2,"name":"Work","enabled":true,"exit":"e3","folder":"Office","domains":["corp.example.com","*.internal.example.com"],"cidrs":["10.20.0.0/16"],"mitm":["corp.example.com","!pay.corp.example.com","record:corp.example.com/reports"]},
          {"id":3,"name":"Work chat","enabled":true,"folder":"Chat","apps":["id:com.example.chat"],"exit":"e4"},
          {"id":4,"name":"Trackers","enabled":true,"exit":"block","domains":${DemoHiss.SAMPLE},"lists":["Trackers"]},
          {"id":5,"name":"Everything else","enabled":false,"all_traffic":true,"exit":"e1"}],
         "use_exits":true,"exits":[
          {"id":"e1","uid":"demo-e1","name":"Tokyo first","tunnels":["tokyo","office"],"kill_switch":true,"leak":{"block_dot":true,"block_quic":true,"ipv6":"block"}},
          {"id":"e2","name":"Flat: Tokyo apps","kind":"router","router":"O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=","router_policy":"Tokyo apps","tunnels":["tokyo"],"kill_switch":true,"leak":{"block_dot":true}},
          {"id":"e3","name":"Office","tunnels":["office"],"leak":{"dns_server":"10.20.0.53"}},
          {"id":"e4","name":"Flat","kind":"router","router":"O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=","fallback":"block","kill_switch":true}],
         "rule_lists":${DemoLists.SAMPLES},"mitm_lists":${DemoLists.MITM},"mitm":${DemoInterception.SAMPLE},"extensions":${DemoExtensions.SAMPLES},
         "other_dns":"tokyo",
         "folders":[{"name":"Office"},{"name":"Chat","parent":"Office"}],
         "profiles":[{"id":1,"name":"Home","routers":["O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik="],"policies":[1,4,5],"exits":{"1":"e2"}},{"id":2,"name":"Work","policies":[1,2,3,4]}],"default_profile":2,"profile_switches":true,
         "routers":[{"key":"O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=","name":"Flat","group":"Home","tags":["family","fibre"],"tunnel":"tokyo","offered":["Tokyo apps","Work"]},{"key":"q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=","name":"Office","group":"Work"}]}
    """.trimIndent()

    init {
        // The snakey tunnel's settings: JSON inside the JSON, made here so it needs no escaping by hand.
        config = JSONObject(config).also { c ->
            val t = c.getJSONArray("tunnels")
            for (i in 0 until t.length()) {
                val o = t.getJSONObject(i)
                if (o.optString("conf") == "__SNAKEY__") o.put("conf", sampleSnakey("Pixel").toString(2))
            }
        }.toString()
    }

    /** Set by the demo's `--es restart <id>` start argument. */
    var restartSlow = false

    private val computers = DemoComputers()
    private val interception = DemoInterception()
    private val extensions = DemoExtensions()

    private val follow = DemoFollow()
    private val sync = DemoSync()

    /** Counts the changes a followed router makes: the app then reads the settings again. */
    private var changes = 0

    /** The settings, once the sample router's owner decided. */
    @Synchronized
    private fun followed(): Config {
        val c = Config.parse(config)
        val now = follow.allowed(c)
        if (now != c) changed(now)
        return now
    }

    @Synchronized
    private fun changed(c: Config) {
        changes++
        config = c.toJson().put("revision", "demo-$changes").toString()
    }

    @Synchronized
    private fun editExits(edit: (JSONObject) -> Unit) {
        val c = JSONObject(config)
        val exits = c.getJSONArray("exits")
        for (i in 0 until exits.length()) edit(exits.getJSONObject(i))
        changed(Config.parse(c.toString()))
    }

    override fun call(method: String, path: String, body: String?): ApiResult = when {
        method == "POST" && path.startsWith("/demo/follow") -> {
            follow.sample("O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=", waiting = path.endsWith("waiting"))
            ApiResult(200, "{}")
        }
        method == "POST" && path.startsWith("/demo/sync/") -> {
            sync.sample(path.removePrefix("/demo/sync/"))
            // A tunnel of another device, to choose one for.
            editExits { e -> if (e.optString("id") == "e3") e.put("missing", JSONArray("""[{"kind":"tunnel","id":"berlin","name":"Berlin","type":"wireguard"}]""")) }
            ApiResult(200, "{}")
        }
        path == "/v1/sync/tunnels/use" -> {
            // The exits that lack it take the tunnel.
            val asked = JSONObject(body ?: "{}")
            editExits { e ->
                if (e.optJSONArray("missing")?.optJSONObject(0)?.optString("id") == asked.optString("missing")) {
                    e.remove("missing")
                    e.put("tunnels", JSONArray((e.strings("tunnels") + asked.optString("tunnel")).distinct()))
                }
            }
            sync.call("GET", "", asked)
        }
        path.startsWith("/v1/sync") -> sync.call(method, path.removePrefix("/v1/sync"), JSONObject(body ?: "{}"))
        path.startsWith("/v1/follow") -> follow.call(method, path.removePrefix("/v1/follow"), JSONObject(body ?: "{}"), followed(), ::changed, ::status)
        path.startsWith("/v1/computers") || path.startsWith("/v1/remote/") -> computers.call(method, path, JSONObject(body ?: "{}"))
        path.startsWith("/v1/extensions") -> extensions.call(method, path.removePrefix("/v1/extensions"), JSONObject(body ?: "{}"), Config.parse(config).extensions)
        path == "/v1/mitm/needs" -> interception.needs(Policy.from(JSONObject(body ?: "{}").optJSONObject("policy") ?: JSONObject()), Config.parse(config))
        path.startsWith("/v1/mitm") -> interception.call(method, path.removePrefix("/v1/mitm"), JSONObject(body ?: "{}"), Config.parse(config).intercepts)
        method == "GET" && path == "/v1/config" -> ApiResult(200, config)
        method == "POST" && path == "/v1/pause" -> {
            val minutes = JSONObject(body ?: "{}").optInt("minutes")
            pausedUntil = if (minutes == 0) "" else java.time.OffsetDateTime.now().plusMinutes(minutes.toLong()).withNano(0).toString()
            ApiResult(200, status())
        }
        method == "POST" && path == "/v1/resume" -> {
            pausedUntil = null
            ApiResult(200, status())
        }
        method == "POST" && path == "/demo/slow-restart" -> {
            restartSlow = true
            ApiResult(200, "{}")
        }
        method == "POST" && path.startsWith("/v1/tunnels/") && path.endsWith("/restart") -> {
            // Slow on purpose, so the pictures catch "Restarting…".
            Thread.sleep(if (restartSlow) 60_000 else 1_500)
            ApiResult(200, status())
        }
        method == "POST" && path.startsWith("/v1/tunnels/") && path.endsWith("/check") -> {
            Thread.sleep(700)
            checked = checked + path.removePrefix("/v1/tunnels/").removeSuffix("/check")
            ApiResult(200, sampleHealth.toString())
        }
        method == "POST" && path == "/v1/test" -> ApiResult(200, """{"action":"tunnel","policy":2,"policy_name":"Work","tunnels":["office"],"kill_switch":true,"rule":"corp.example.com","matched":true,"place":"away"}""")
        method == "GET" && path.startsWith("/v1/path?") ->
            DemoPath.answer(path.removePrefix("/v1/path?"), Config.parse(config), JSONObject(status()).optJSONArray("policies") ?: JSONArray())
        method == "GET" && path.startsWith("/v1/logs") -> DemoDiagnostics.logs(path)
        method == "POST" && path == "/v1/lookup" -> DemoDiagnostics.lookup(body ?: "{}")
        path == "/v1/dns/lists" -> ApiResult(200, if (method == "POST") body ?: "{}" else DNS_LISTS)
        method == "POST" && path.startsWith("/v1/lists/") -> DemoLists.answer(path.removePrefix("/v1/lists/"), body ?: "{}")
        method == "POST" && path == "/v1/rules/check" -> ApiResult(200, DemoRules.check(body ?: "{}"))
        method == "POST" && path == "/v1/colours" -> ApiResult(200, DemoExtensions.colours(JSONObject(body ?: "{}")))
        method == "POST" && path == "/v1/rules/format" -> ApiResult(200, DemoHiss.format(body ?: "{}"))
        method == "POST" && path == "/v1/rules/upgrade" -> ApiResult(200, DemoHiss.upgrade(body ?: "{}"))
        method == "POST" && path == "/v1/rules/convert" -> ApiResult(200, DemoHiss.convert(body ?: "{}"))
        method == "POST" && path == "/v1/snakey/import" -> {
            val q = JSONObject(body ?: "{}")
            if (!q.optString("invite").startsWith("snakey-invite:")) {
                ApiResult(400, """{"error":"not a snakey invite"}""")
            } else {
                val conf = sampleSnakey(q.optString("name"))
                ApiResult(
                    200,
                    JSONObject().put("conf", conf.toString(2)).put("pin", conf.getString("pin"))
                        .put("mamba_key", conf.getJSONObject("mamba").getString("pub")).toString(),
                )
            }
        }
        method == "GET" && path == "/v1/snakey/pair/nearby" -> {
            Thread.sleep(600)
            ApiResult(200, """[{"name":"home-router","addr":"192.168.50.1:7445"},{"name":"lab","addr":"192.168.50.20:7445"}]""")
        }
        method == "POST" && path == "/v1/snakey/pair/join" -> {
            Thread.sleep(500)
            val where = JSONObject(body ?: "{}").optString("where")
            if (where.contains("unreachable")) {
                ApiResult(400, """{"error":"cannot reach the server (does it wait for a device?)"}""")
            } else if (!where.contains("older")) {
                ApiResult(200, """{"id":"demo","enter":true,"icons":[]}""")
            } else {
                // An older server compares. Always the same icons, so pictures match from run to run (as on the Mac).
                val picks = listOf(0 to "Fork", 9 to "Relay", 21 to "Globe", 28 to "Vault", 37 to "Tower", 48 to "Bolt", 62 to "Umbrella")
                val icons = JSONArray()
                picks.forEach { (n, name) -> icons.put(JSONObject().put("n", n).put("name", name)) }
                ApiResult(200, JSONObject().put("id", "demo").put("icons", icons).toString())
            }
        }
        method == "POST" && path.startsWith("/v1/snakey/pair/join/") && path.endsWith("/answer") -> {
            Thread.sleep(800)
            // Any five icons are right.
            val answer = JSONObject(body ?: "{}")
            if (!answer.optBoolean("match") && !answer.has("entered")) {
                ApiResult(200, """{"error":"the icons differ, so someone may be in between: stopped"}""")
            } else {
                val conf = sampleSnakey("Pixel")
                ApiResult(
                    200,
                    JSONObject().put("conf", conf.toString(2)).put("pin", conf.getString("pin"))
                        .put("mamba_key", conf.getJSONObject("mamba").getString("pub")).put("listed", "Pixel").toString(),
                )
            }
        }
        method == "PUT" && path == "/v1/config" -> {
            body?.let { changed(Config.parse(it)) }
            ApiResult(200, status())
        }
        method == "GET" && path == "/v1/records" -> ApiResult(200, if (on) records else "[]")
        path == "/v1/status" || path == "/v1/home/check" -> ApiResult(200, status())
        method == "GET" && path == "/v1/home/copies?icons=1" -> ApiResult(200, """{"router":"Flat","enter":4,"policies":[]}""")
        // Any four icons are the right ones, but not four times the first.
        method == "POST" && path == "/v1/home/copies/icons" -> {
            val icons = JSONObject(body ?: "{}").optJSONArray("icons") ?: JSONArray()
            if (icons.length() != 4 || (0 until 4).all { icons.optInt(it) == 0 }) {
                ApiResult(200, """{"router":"Flat","enter":4,"policies":[],"problem":"those are not the icons the router shows: check them and their order, and enter them again"}""")
            } else {
                ApiResult(200, """{"router":"Flat","id":"demo","policies":[{"name":"Tokyo apps"},{"name":"Work"}]}""")
            }
        }
        method == "POST" && path == "/v1/home/copies" -> {
            val next = Config.parse(config).policies.maxOfOrNull { it.id } ?: 0
            val names = JSONObject(body ?: "{}").optJSONArray("names") ?: JSONArray()
            val made = JSONArray()
            for (i in 0 until names.length()) {
                made.put(
                    JSONObject().put("id", next + 1 + i).put("name", names.optString(i)).put("enabled", true).put("folder", "Flat")
                        .put("domains", JSONArray().put("example.net")),
                )
            }
            ApiResult(200, JSONObject().put("policies", made).toString())
        }
        else -> ApiResult(404, """{"error":"not in the demo"}""")
    }

    /** Sample live ways in the core's phrases (snake-core daemon/way.go). */
    private fun demoWays(c: Config, running: Int?, atHome: Boolean): JSONArray {
        val out = JSONArray()
        val key = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik="
        for (policy in c.policies) {
            val p = c.effective(policy, running)
            val (state, text) = when {
                !c.folderOn(p) || !c.switchOn(p.id, running) -> "off" to "Off"
                p.effectiveAction == ACTION_BLOCK -> "block" to "Blocked"
                p.effectiveAction == ACTION_DIRECT -> "direct" to "Not tunnelled"
                p.effectiveAction == ACTION_VIA || atHome && p.atRouters[key]?.action == PLACE_ROUTER_POLICY -> {
                    val there = p.atRouters[key]?.routerPolicy.orEmpty()
                    if (there.isEmpty()) "router" to "Connected through router \u201c${c.savedRouter(p.via)?.name ?: "Router"}\u201d"
                    else "server" to "Connected straight to the server of \u201c$there\u201d"
                }
                else -> p.tunnels.firstOrNull()?.let { "tunnel" to "Connected to tunnel \u201c${c.tunnel(it)?.name ?: it}\u201d" }
                    ?: ("block" to "Blocked: no tunnel is chosen")
            }
            out.put(JSONObject().put("id", p.id).put("state", state).put("text", text))
        }
        return out
    }

    /** The tunnels asked about so far. */
    @Volatile
    private var checked = setOf("tokyo")

    private val sampleHealth get() = JSONObject().put("checked", "2026-12-12T09:41:00Z").put("ok", true).put("rtt_ms", 23).put("exit_ip", "203.0.113.9").put("country", "JP")

    private fun status(): String {
        followed()
        val cfg = JSONObject(config)
        val tunnels = JSONArray()
        val all = cfg.optJSONArray("tunnels") ?: JSONArray()
        for (i in 0 until all.length()) {
            val t = all.getJSONObject(i)
            val o = JSONObject()
                .put("id", t.optString("id")).put("name", t.optString("name")).put("type", t.optString("type"))
                .put("running", on && t.optBoolean("enabled"))
            if (on && t.optBoolean("enabled")) {
                if (t.optString("type") == "snakey") o.put("protocol", "Mamba")
                if (t.optString("id") in checked) o.put("health", sampleHealth)
                o.put("last_handshake", "2026-12-12T09:40:00Z").put("rx", 48_300_000L * (i + 1)).put("tx", 5_200_000L * (i + 1))
            }
            tunnels.put(o)
        }
        val connected = cfg.optString("mode") == MODE_CONNECTED
        val home = JSONObject().put("state", if (!connected) "off" else if (on) "home" else "away").put("policies", JSONArray())
        if (connected && on) {
            home.put("router", "192.168.50.1").put("name", "Flat").put("group", "Home")
                .put("key", "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=")
                .put("fingerprint", "3b6a 27bc ceb6 a42d")
                .put("version", "v2.0.0")
                .put("marking", "tag")
                .put(
                    "policies",
                    JSONArray()
                        .put(JSONObject().put("id", 4).put("name", "Tokyo apps").put("tag", 27).put("tunnels", JSONArray().put("wgc1").put("wgc3")).put("restricted", false)
                            .put("choices", JSONArray().put(JSONObject().put("id", 9).put("tunnel", "wgc3").put("name", "Osaka").put("active", "wgc3"))))
                        .put(JSONObject().put("id", 6).put("name", "Work").put("tag", 5).put("tunnels", JSONArray().put("wgx2")).put("restricted", true)),
                )
        }
        // The running profile, as the core picks it (config.ProfileAt).
        val parsed = Config.parse(config)
        val pick = parsed.profile(parsed.profilePick)
        val atRouter = if (connected && on) parsed.profileLinkedTo("O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=") else null
        val running = pick?.let { it to PROFILE_PICKED } ?: atRouter?.let { it to PROFILE_BY_ROUTER }
            ?: parsed.profile(parsed.defaultProfile)?.let { it to PROFILE_DEFAULT }
        return JSONObject()
            .also { o -> pausedUntil?.takeIf { on }?.let { u -> o.put("paused", if (u.isEmpty()) JSONObject() else JSONObject().put("until", u)) } }
            .also { o -> running?.let { (p, why) -> o.put("profile", JSONObject().put("id", p.id).put("name", p.name).put("why", why)) } }
            .also { o -> if (changes > 0) o.put("config_revision", "demo-$changes") }
            .put("follows", follow.status())
            .put("version", "demo").put("running", on).put("mode", cfg.optString("mode")).put("interface", if (on) "tun0" else "")
            .put("features", JSONArray(listOf("named_stars", "site_groups", "mitm_accept", "exits", "country", "selection", "selection_speed", "dns_protocol", "own_dns", "dns_lists", "sniff_sni", "drop_mode", "webrtc", "mitm", "mitm_rules", "mitm_activity", "mitm_requests", "policy_mitm", "mitm_ech", "open_ech", "fake", "mitm_edit", "mitm_where", "mitm_rewrite", "mitm_rewrite_site", "keep_bodies", "all_private", "path", "extensions", "extensions_watch", "extensions_timer", "extensions_websocket", "policy_content", "mitm_lists", "mitm_try", "mitm_auto", "hiss", "hiss_mitm", "hiss_extensions")))
            .put("tunnels", tunnels).put("home", home).put("openvpn", false).put("snakey", true)
            .put("policies", demoWays(parsed, running?.first?.id, connected && on))
            .put(
                "stats",
                if (on) JSONObject().put("Direct", 1284).put("Tunnel", 412).put("Blocked", 37).put("Failed", 3).put("DNS", 2210)
                else JSONObject().put("Direct", 0).put("Tunnel", 0).put("Blocked", 0).put("Failed", 0).put("DNS", 0),
            )
            .toString()
    }

    private val records = """
        [{"time":"2026-12-12T09:40:08Z","network":"udp","app":{"id":"com.android.chrome"},"dst":"198.18.0.2:53","name":"github.com","verdict":{"action":"tunnel","policy":1,"policy_name":"Browsers","tunnels":["tokyo"],"rule":"app","matched":true},"via":"tokyo","took_ms":41,"lookup":true,"answers":["140.82.112.3"]},
         {"time":"2026-12-12T09:40:07Z","network":"udp","app":{"id":"com.android.chrome"},"dst":"192.168.50.1:53","name":"github.com","verdict":{"action":"router","policy":1,"policy_name":"Browsers","router_policy":"Tokyo apps","place":"Flat","rule":"app","matched":true},"via":"direct","lookup":true,"answers":["140.82.112.3"]},
         {"time":"2026-12-12T09:40:06Z","network":"udp","app":{"id":"org.mozilla.firefox"},"dst":"198.18.0.2:53","name":"use-application-dns.net","verdict":{"action":"block","rule":"canary","matched":true,"policy_name":"Encrypted DNS (all apps)"},"via":"block","lookup":true},
         {"time":"2026-12-12T09:40:07Z","network":"tcp","app":{"id":"com.android.chrome"},"dst":"140.82.112.3:443","name":"github.com","verdict":{"action":"tunnel","policy":1,"policy_name":"Browsers","tunnels":["tokyo"],"kill_switch":true,"rule":"app","matched":true},"via":"router: Tokyo apps","straight":true,"way":"Connected straight to the server of \u201cTokyo apps\u201d","intercepted":true},
         {"time":"2026-12-12T09:40:06Z","network":"tcp","app":{"id":"com.android.chrome"},"dst":"203.0.113.40:443","name":"news.example","verdict":{"action":"tunnel","policy":1,"policy_name":"Browsers","tunnels":["tokyo"],"kill_switch":true,"rule":"app","matched":true},"via":"tokyo","took_ms":95,"way":"Connected to tunnel \u201cTokyo\u201d","intercepted":true,"conn":1},
         {"time":"2026-12-12T09:40:05Z","network":"tcp","app":{"id":"com.android.vending"},"dst":"142.250.196.110:443","name":"play.googleapis.com","verdict":{"action":"direct","matched":false},"via":"direct","took_ms":1240,"way":"Not tunnelled"},
         {"time":"2026-12-12T09:40:04Z","network":"tcp","app":{"id":"com.example.news"},"dst":"203.0.113.9:443","name":"ads.example.org","verdict":{"action":"block","policy":4,"policy_name":"Trackers","rule":"ads.example.org","matched":true},"via":"block","way":"Blocked"},
         {"time":"2026-12-12T09:40:02Z","network":"tcp","app":{"id":"com.example.mail"},"dst":"10.20.3.4:993","name":"mail.corp.example.com","verdict":{"action":"tunnel","policy":2,"policy_name":"Work","tunnels":["office"],"kill_switch":true,"rule":"corp.example.com","matched":true},"via":"office","way":"Connected to tunnel \u201cOffice\u201d"},
         {"time":"2026-12-12T09:40:01Z","network":"udp","app":{},"dst":"198.51.100.20:443","verdict":{"action":"tunnel","policy":2,"policy_name":"Work","tunnels":["office"],"kill_switch":true,"matched":true},"via":"block","error":"office is not connected and the kill switch is on"}]
    """.trimIndent()

    override fun tunSetup(): String = "{}"
    override fun start(tunFd: Int) {
        on = true
    }

    override fun stop() {
        on = false
    }

    override val running: Boolean get() = on
    override fun networkChanged() {}
    override fun setNetworks(networks: String) {}
    override fun setOnline(online: Boolean) {}
    override fun setMetered(metered: Boolean) {}
    override fun setZone(name: String, ahead: Int) {}
}

/** Sample lists of encrypted DNS servers. */
private const val DNS_LISTS =
    """{"doh_domains":["# Google","dns.google","# Cloudflare","cloudflare-dns.com","one.one.one.one"],"doh_addresses":["8.8.8.8","8.8.4.4","1.1.1.1","1.0.0.1"],"canary_domains":["use-application-dns.net","mask.icloud.com","mask-h2.icloud.com","mask-api.icloud.com"]}"""
