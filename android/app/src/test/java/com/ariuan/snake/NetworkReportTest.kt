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
        report.started(online = true)
        report.lost()
        report.lost()
        assertEquals(listOf("offline"), told)
    }

    @Test
    fun aNetworkAfterNoneIsOnlineNotChanged() {
        report.started(online = true)
        report.lost()
        report.moved()
        assertEquals(listOf("offline", "online"), told)
    }

    @Test
    fun anotherNetworkWithoutAGapIsChanged() {
        report.started(online = true)
        report.moved()
        assertEquals(listOf("changed"), told)
    }

    @Test
    fun startedWithoutANetworkIsOffline() {
        report.started(online = false)
        report.moved()
        assertEquals(listOf("offline", "online"), told)
    }

    // A core that was stopped and started again knows nothing of the
    // last one's network: it must hear "offline" again.
    @Test
    fun aNewCoreHearsOfflineAgain() {
        report.started(online = true)
        report.lost()
        report.started(online = false)
        assertEquals(listOf("offline", "offline"), told)
    }

    // The network went while the core was off and is there at the start:
    // nothing to tell, and the next move is a plain change.
    @Test
    fun whatWasToldBeforeTheStartDoesNotCount() {
        report.lost()
        told.clear()
        report.started(online = true)
        report.moved()
        assertEquals(listOf("changed"), told)
    }
}
