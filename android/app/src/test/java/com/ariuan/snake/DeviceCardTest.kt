package com.ariuan.snake

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** The cases of mac/Tests/SnakeKitTests/DeviceCardsTests.swift. */
class DeviceCardTest {
    private fun tunnel(id: String, server: String) =
        Tunnel(id = id, name = id, type = TYPE_SNAKEY, conf = """{"name":"Phone","pin":"sha256:mine","server_pin":"$server"}""")

    /** A saved router, the tunnel to it and the managed router are one card. */
    @Test
    fun oneCardPerDevice() {
        val c = Config(
            routers = listOf(RouterLink("K1", "Flat"), RouterLink("K2", "Office", tunnel = "office")),
            tunnels = listOf(tunnel("flat", "sha256:flat"), tunnel("office", "sha256:office"), tunnel("other", "sha256:x")),
        )
        val list = Computer.list(
            """
            [{"id":"a","name":"RT-BE88U","addr":"192.168.50.1:7446","system":"linux","router":true,"router_key":"K1","server_pin":"sha256:flat"},
             {"id":"b","name":"Studio","addr":"studio.local:7446","system":"darwin"}]
            """,
        )
        val cards = DeviceCard.all(c, list)
        assertEquals(listOf("Flat", "Office", "Studio"), cards.map { it.name })
        assertEquals(listOf(listOf("flat"), listOf("office"), emptyList()), cards.map { d -> d.tunnels.map { it.id } })
        assertEquals(listOf("Router", "Router", "Mac"), cards.map { it.kind })
        assertEquals("a", cards.find(listOf("router:K1"))?.computer?.id)
        // Its page stays when one of the two goes.
        assertEquals("K1", DeviceCard.all(c, emptyList()).find(cards[0].ids)?.router?.key)
        assertEquals("a", DeviceCard.all(Config(), list).find(listOf("router:K1") + cards[0].ids)?.computer?.id)
        assertNull(cards.find(listOf("computer:gone")))
        assertEquals("Router · used as a tunnel · you manage it", cards[0].line(Status(), c))
        assertEquals(1, cards.count { it.matches("be88") })
        assertEquals(3, cards.count { it.matches("") })
    }

    /** One router key is one card, whoever else says it has it. */
    @Test
    fun sameKeyTwice() {
        val both = listOf(Computer("a", "A", "a:1", routerKey = "K1"), Computer("b", "B", "b:1", routerKey = "K1"))
        assertEquals(listOf("computer:a", "computer:b"), DeviceCard.all(Config(routers = listOf(RouterLink("K1", "Flat"))), both).map { it.ids.first() })
    }

    /** What a computer says does not change a router that is saved. */
    @Test
    fun usesTheRouterOfAComputer() {
        val a = Computer("a", "A", "a:1", routerKey = "K1", serverPin = "sha256:flat")
        val c = Config(tunnels = listOf(tunnel("flat", "sha256:flat"))).usingRouter(a)
        assertEquals(listOf("flat"), c.routers.map { it.tunnel })
        assertEquals(MODE_CONNECTED, c.mode)
        assertSame(c, c.usingRouter(a.copy(name = "Other")))
        assertEquals(Config(), Config().usingRouter(a.copy(routerKey = "")))
    }

    @Test
    fun aFreeName() {
        val s = ServerConfig(devices = listOf(ServerDevice("Phone", "p1"), ServerDevice("phone 2", "p2")))
        assertEquals(ServerDevice("Phone 3", "p3", "m"), s.newDevice("Phone", SnakeyImport("", "p3", "m")))
    }
}
