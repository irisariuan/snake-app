package com.ariuan.snake

// The rules of mac/Sources/SnakeKit/DeviceCards.swift: a change here goes there too.

/**
 * One other device, with everything it is to this one: a router whose
 * policies and tunnels exits use, a computer that is managed from here, and
 * a server that a tunnel leads to. Each was set up by itself, so the same
 * device can be all three.
 */
data class DeviceCard(
    val router: RouterLink? = null,
    val computer: Computer? = null,
    /** The tunnels of this device that lead to it. */
    val tunnels: List<Tunnel> = emptyList(),
) {
    /**
     * All that a page of it is found by. One of the two can go while the
     * page is open: the page keeps them, and finds it with [find].
     */
    val ids: List<String> get() = listOfNotNull(computer?.let { ofComputer(it.id) }, router?.let { ofRouter(it.key) })

    val isRouter: Boolean get() = router != null || computer?.router == true

    val name: String get() = router?.name?.ifEmpty { null } ?: computer?.name ?: router?.label.orEmpty()

    /** What kind of device it is. */
    val kind: String
        get() = when {
            isRouter -> tr("Router")
            computer?.system == "darwin" -> tr("Mac")
            computer?.system == "windows" -> tr("Windows PC")
            computer?.system == "linux" -> tr("Linux computer")
            else -> tr("Computer")
        }

    /** The router's group and tags; "": none. */
    val labels: String get() = (listOf(router?.group.orEmpty()) + router?.tags.orEmpty()).filter { it.isNotEmpty() }.joinToString(" · ")

    /** The router of this network. */
    fun isHere(status: Status): Boolean = router != null && status.home.key == router.key && status.home.state == "home"

    /** What it is to this device, in a line: "Router · here now · policies followed". */
    fun line(status: Status, config: Config): String = buildList {
        add(kind)
        if (isHere(status)) add(tr("here now"))
        if (router != null) {
            if (status.following(router.key) != null) add(tr("policies followed"))
            if (config.exits.any { it.kind == ExitKind.ROUTER && it.router == router.key }) add(tr("used by exits"))
        }
        if (tunnels.isNotEmpty()) add(tr("used as a tunnel"))
        if (computer != null) add(tr("you manage it"))
    }.joinToString(" · ")

    /** Whether the search field's text finds it. */
    fun matches(search: String): Boolean = router?.matches(search) == true ||
        RouterLink(key = "", name = name, tags = listOf(computer?.name.orEmpty()) + tunnels.map { it.label }).matches(search)

    companion object {
        fun ofComputer(id: String) = "computer:$id"
        fun ofRouter(key: String) = "router:$key"

        /**
         * The saved routers, then the computers that are none of them.
         * Tunnels to a server that is neither have no card: they are exits only.
         */
        fun all(config: Config, computers: List<Computer>): List<DeviceCard> {
            val rest = computers.toMutableList()
            val cards = config.routers.map { r ->
                val i = rest.indexOfFirst { it.routerKey == r.key }
                DeviceCard(router = r, computer = if (i < 0) null else rest.removeAt(i))
            } + rest.map { DeviceCard(computer = it) }
            val servers = config.tunnels.map { it to it.snakeyServerPin }
            return cards.map { c ->
                val own = c.router?.tunnel.orEmpty()
                val pin = c.computer?.serverPin.orEmpty()
                c.copy(tunnels = servers.filter { (t, p) -> t.id == own || pin.isNotEmpty() && p == pin }.map { it.first })
            }
        }
    }
}

/** The card with one of these ids, the first ones before the others. */
fun List<DeviceCard>.find(ids: List<String>): DeviceCard? = ids.firstNotNullOfOrNull { id -> firstOrNull { id in it.ids } }

/**
 * Saves the router that a managed computer turned out to be, with this
 * device's tunnel to its server. One that is saved stays as it is: a
 * computer may say what it likes.
 */
fun Config.usingRouter(c: Computer): Config {
    if (c.routerKey.isEmpty() || savedRouter(c.routerKey) != null) return this
    val tunnel = if (c.serverPin.isEmpty()) null else tunnels.firstOrNull { it.snakeyServerPin == c.serverPin }
    return copy(
        mode = MODE_CONNECTED,
        routers = routers + RouterLink(key = c.routerKey, name = c.name, group = routerGroups.firstOrNull() ?: OLD_ROUTER_GROUP, tunnel = tunnel?.id.orEmpty()),
    )
}

/** What forgetting a router does, for the question. */
fun Config.whatForgettingDoes(key: String, followed: Boolean): String {
    val via = exits.filter { it.kind == ExitKind.ROUTER && it.router == key }.joinToString(", ") { it.name }
    val own = if (useExits) "" else policies.filter { it.action == ACTION_VIA && it.via == key }.joinToString(", ") { it.name }
    return tr("Nothing goes through it any more, until you save it again.") +
        (if (via.isEmpty()) "" else tr(" These exits go through it: {0}. Each then uses its own tunnels. The policies of one without any go out directly, or are blocked if they may not leave without a tunnel.", via)) +
        (if (own.isEmpty()) "" else tr(" These policies go via it: {0}. Each changes to its own tunnels. One without any then goes out directly, or is blocked if it may not leave without a tunnel.", own)) +
        if (followed) tr(" The policies followed from it stay, as your own.") else ""
}

/** A device that connects with these keys, by a name that is free here. */
fun ServerConfig.newDevice(name: String, made: SnakeyImport): ServerDevice {
    var free = name
    var n = 2
    while (nameTaken(free)) free = "$name ${n++}"
    return ServerDevice(name = free, pin = made.pin, mambaKey = made.mambaKey)
}
