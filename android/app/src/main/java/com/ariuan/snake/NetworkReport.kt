package com.ariuan.snake

/**
 * What the routing core hears about the real network under the VPN.
 * Android tells the app, not the core, when the network is gone or
 * back (ConnectivityManager.NetworkCallback), so the app passes it on:
 * with no network the tunnels stop trying to connect, and when one is
 * back they connect at once (snake-core mobile.Core.SetOnline).
 *
 * Call it from one thread at a time, in the order things happened.
 */
internal class NetworkReport(
    private val setOnline: (Boolean) -> Unit,
    private val networkChanged: () -> Unit,
) {
    private var toldOffline = false

    /**
     * The core was just started. A new core takes it that there is a
     * network. `atStart`: there was one when the core started; `online`:
     * there is one now.
     */
    fun started(atStart: Boolean, online: Boolean) {
        toldOffline = false
        if (!online) {
            lost()
        } else if (!atStart) {
            // The network came while the core started: tunnels that
            // could not open without it are opened now.
            back()
        }
    }

    /** The real network is gone and no other took its place. */
    fun lost() {
        if (toldOffline) return
        toldOffline = true
        setOnline(false)
    }

    /**
     * Another real network is there, and its gateway and resolvers are
     * known. After a time without any, "online" is enough: the core
     * then gives every tunnel a new session itself.
     */
    fun moved() {
        if (toldOffline) {
            toldOffline = false
            back()
        } else {
            networkChanged()
        }
    }

    /**
     * "Online" in a way the core cannot take for nothing new. The core
     * also clears "offline" by itself when the device wakes up; a plain
     * "online" then changes nothing for it, and the tunnels that failed
     * meanwhile would stay down. Told "offline" first, it renews every
     * tunnel and opens the missing ones either way.
     */
    private fun back() {
        setOnline(false)
        setOnline(true)
    }
}
