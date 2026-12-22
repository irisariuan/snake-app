import Foundation
import Testing

@testable import SnakeKit

@Suite struct PastedTunnels {
    @Test func otherTextIsRefused() {
        #expect(TunnelProfile.looksRight("[Interface]\nPrivateKey = x"))
        #expect(TunnelProfile.looksRight("client\n  remote vpn.example.com 1194"))
        for other in ["hello world", "https://example.com/remote x", "remote", "# remote x"] { #expect(!TunnelProfile.looksRight(other)) }
    }

    @Test func theTextSaysTheKind() {
        var c = ClientConfig()
        let wg = c.addTunnel(name: " Tokyo ", text: "# mine\r\n [Interface] \r\nPrivateKey = x\r\n\r\n[Peer]\r\n")
        #expect(wg.name == "Tokyo" && wg.type == TunnelType.wireGuard)
        #expect(wg.conf == "# mine\n [Interface] \nPrivateKey = x\n\n[Peer]\n")
        // Neither a dot nor a slash in the name is part of a file name.
        let ovpn = c.addTunnel(name: "Work v2.1 a/b", text: "client\nremote vpn.example.com 1194\nauth-user-pass\n# not [Interface]")
        #expect(ovpn.name == "Work v2.1 a/b" && ovpn.type == TunnelType.openVPN && ovpn.missesSignIn)
        #expect(c.addTunnel(name: "tokyo", text: "[interface]").name == "tokyo 2")
        #expect(c.tunnels.count == 3 && Set(c.tunnels.map(\.id)).count == 3)
    }
}
