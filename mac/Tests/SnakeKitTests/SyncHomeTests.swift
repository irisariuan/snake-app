import Foundation
import Testing
@testable import SnakeKit

/// This Mac as the home device (SyncHome.swift).
struct SyncHomeTests {
    private func read(_ json: String) throws -> SyncHomeView { try GoTime.decoder().decode(SyncHomeView.self, from: Data(json.utf8)) }

    @Test func readsWhatTheHelperSays() throws {
        let v = try read("""
        {"on":true,"port":7447,"devices":[{"name":"Pixel","pin":"sha256:a","added":"2026-12-29T07:00:00Z"}],"status":{"on":true,"running":true},
         "doc":{"tag":"t2","line":"l","at":"2026-12-29T08:00:00.5Z","by":"Pixel","size":9},"copies":[{"tag":"t1","at":"2026-12-28T08:00:00Z","size":8}],"link":"Studio"}
        """)
        #expect(v.pairs && v.damaged == nil && v.trouble == nil && v.fileError == nil)
        #expect(v.devices.map(\.name) == ["Pixel"])
        #expect(v.doc.tag == "t2" && v.doc.by == "Pixel" && v.doc.at != nil)
        #expect(v.copies.map(\.tag) == ["t1"])
    }

    @Test func neverSwitchedOn() throws {
        let v = try read(#"{"on":false,"port":7447,"devices":null,"status":{"on":false,"running":false},"doc":{"tag":"","at":"0001-01-01T00:00:00Z","size":0},"copies":[]}"#)
        #expect(!v.pairs && v.devices.isEmpty && v.doc.tag.isEmpty)
    }

    @Test func damaged() throws {
        let v = try read(#"{"on":true,"port":7447,"devices":[],"status":{"on":true,"running":true},"doc":{"tag":"","at":"0001-01-01T00:00:00Z","size":0},"copies":[],"damaged":true,"trouble":"what is kept here is damaged"}"#)
        #expect(v.damaged == true && v.trouble == "what is kept here is damaged")
    }
}
