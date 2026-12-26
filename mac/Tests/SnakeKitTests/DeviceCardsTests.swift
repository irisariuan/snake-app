import Foundation
import Testing
@testable import SnakeKit

struct DeviceCardsTests {
    private func tunnel(_ id: String, server: String) -> Tunnel {
        Tunnel(id: id, name: id, type: TunnelType.snakey, conf: #"{"name":"Mac","pin":"sha256:mine","server_pin":"\#(server)"}"#)
    }

    /// A saved router, the tunnel to it and the managed router are one card.
    @Test func oneCardPerDevice() throws {
        var c = ClientConfig()
        c.routers = [RouterLink(key: "K1", name: "Flat"), RouterLink(key: "K2", name: "Office")]
        c.routers[1].tunnel = "office"
        c.tunnels = [tunnel("flat", server: "sha256:flat"), tunnel("office", server: "sha256:office"), tunnel("other", server: "sha256:x")]
        let list = try JSONDecoder().decode([Computer].self, from: Data("""
            [{"id":"a","name":"RT-BE88U","addr":"192.168.50.1:7446","system":"linux","router":true,"router_key":"K1","server_pin":"sha256:flat"},
             {"id":"b","name":"Studio","addr":"studio.local:7446","system":"darwin"}]
            """.utf8))
        let cards = DeviceCard.all(c, list)
        #expect(cards.map(\.name) == ["Flat", "Office", "Studio"])
        #expect(cards.map { $0.tunnels.map(\.id) } == [["flat"], ["office"], []])
        #expect(cards.map(\.kind) == ["Router", "Router", "Mac"])
        #expect(cards.map(\.id) == ["computer:a", "router:K2", "computer:b"])
        // The page that was open before the two were known to be one.
        #expect(cards.card(["router:K1"])?.computer?.id == "a")
        // Its page stays when one of the two goes.
        let seen = cards[0].ids
        #expect(DeviceCard.all(c, []).card(["computer:a"] + seen)?.router?.key == "K1")
        #expect(DeviceCard.all(ClientConfig(), list).card(["router:K1"] + seen)?.computer?.id == "a")
        #expect(cards.card(["computer:gone"]) == nil)
        #expect(cards[0].line(nil, c) == "Router · used as a tunnel · you manage it")
        #expect(cards.filter { $0.matches("be88") }.count == 1)
    }

    /// One router key is one card, whoever else says it has it.
    @Test func sameKeyTwice() {
        var c = ClientConfig()
        c.routers = [RouterLink(key: "K1", name: "Flat")]
        var a = Computer(id: "a", name: "A", addr: "a:1"), b = Computer(id: "b", name: "B", addr: "b:1")
        a.routerKey = "K1"; b.routerKey = "K1"
        #expect(DeviceCard.all(c, [a, b]).map(\.id) == ["computer:a", "computer:b"])
        #expect(DeviceCard.all(ClientConfig(), [a]).map(\.router) == [nil])
    }

    /// What a computer says does not change a router that is saved.
    @Test func usesTheRouterOfAComputer() {
        var c = ClientConfig(), a = Computer(id: "a", name: "A", addr: "a:1")
        c.tunnels = [tunnel("flat", server: "sha256:flat")]
        (a.routerKey, a.serverPin) = ("K1", "sha256:flat")
        c.use(router: "K1", of: a)
        #expect(c.routers.map(\.tunnel) == ["flat"] && c.mode == Mode.connected)
        a.name = "Other"
        c.use(router: "K1", of: a)
        #expect(c.routers.map(\.name) == ["A"])
    }

    @Test func visitors() {
        var s = ServerConfig(), v = ControlView()
        s.devices = [ServerDevice(name: "iPhone", pin: "p1"), ServerDevice(name: "Tablet", pin: "p2")]
        v.controllers = [.init(name: "iphone", pin: "q1"), .init(name: "Mac", pin: "q2")]
        let all = DeviceVisitor.all(s, v)
        #expect(all.map(\.name) == ["iPhone", "Tablet", "Mac"])
        #expect(all.map { $0.line(nil) } == ["May connect · may manage", "May connect", "May manage"])
    }
}
