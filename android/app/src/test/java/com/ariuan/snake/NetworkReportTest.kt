package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Test

class NetworkReportTest {
    private val told = mutableListOf<String>()
    private val report = NetworkReport(
        setOnline = { told += if (it) "online" else "offline" },
        networkChanged = { told += "changed" },
    )

    @Test
    fun aLostNetworkIsToldOnce() {
        report.started(atStart = true, online = true)
        report.lost()
        report.lost()
        assertEquals(listOf("offline"), told)
    }

    // "Online" comes with an "offline" before it: the core may have
    // cleared "offline" by itself on waking up, and a plain "online"
    // would then reopen nothing.
    @Test
    fun aNetworkAfterNoneIsOnlineNotChanged() {
        report.started(atStart = true, online = true)
        report.lost()
        report.moved()
        assertEquals(listOf("offline", "offline", "online"), told)
    }

    @Test
    fun anotherNetworkWithoutAGapIsChanged() {
        report.started(atStart = true, online = true)
        report.moved()
        assertEquals(listOf("changed"), told)
    }

    @Test
    fun startedWithoutANetworkIsOffline() {
        report.started(atStart = false, online = false)
        report.moved()
        assertEquals(listOf("offline", "offline", "online"), told)
    }

    // The network came while the core was starting: its tunnels could
    // not open, and a plain "changed" would not open them again.
    @Test
    fun aNetworkThatCameDuringTheStartReopensTheTunnels() {
        report.started(atStart = false, online = true)
        assertEquals(listOf("offline", "online"), told)
        report.moved()
        assertEquals(listOf("offline", "online", "changed"), told)
    }

    // A core that was stopped and started again knows nothing of the
    // last one's network: it must hear "offline" again.
    @Test
    fun aNewCoreHearsOfflineAgain() {
        report.started(atStart = true, online = true)
        report.lost()
        report.started(atStart = false, online = false)
        assertEquals(listOf("offline", "offline"), told)
    }

    // The network went while the core was off and is there at the start:
    // nothing to tell, and the next move is a plain change.
    @Test
    fun whatWasToldBeforeTheStartDoesNotCount() {
        report.lost()
        told.clear()
        report.started(atStart = true, online = true)
        report.moved()
        assertEquals(listOf("changed"), told)
    }
}
