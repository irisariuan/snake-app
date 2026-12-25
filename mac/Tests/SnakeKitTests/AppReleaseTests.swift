import Foundation
import Testing
@testable import SnakeKit

@Suite struct AppReleaseTests {
    @Test func onlyABuildNumber() {
        for bad in [nil, "", "1", "0.1.0", "20261225", "20261225.113", "20261225.11300", "2026122.51130", "20261225.1130/",
                    "+0261225.1130", "20261225.-130", "２０２６１２２５.1130"] {
            #expect(AppRelease.Number(bad) == nil)
        }
        let a = AppRelease.Number("20261225.0930")!, b = AppRelease.Number("20261225.1130")!, c = AppRelease.Number("20270101.0000")!
        #expect(a < b && b < c && a.description == "20261225.0930")
        #expect(AppRelease(number: a).download.absoluteString
            == "https://github.com/irisariuan/snake-app/releases/download/mac-20261225.0930/Snake.dmg")
    }

    @Test func theNewestOfTheMacsReleases() throws {
        func entry(_ tag: String, _ more: String = #""draft":false,"prerelease":false"#, file: String = "Snake.dmg", state: String = "uploaded") -> String {
            #"{"tag_name":"\#(tag)",\#(more),"assets":[{"name":"\#(file)","state":"\#(state)","size":1}]}"#
        }
        func read(_ entries: String..., status: Int = 200) throws -> String? {
            try AppRelease.read(Data("[\(entries.joined(separator: ","))]".utf8), status: status)?.number.description
        }
        #expect(try read() == nil)
        #expect(try read(entry("mac-20261225.1130"), entry("mac-20261226.0800"), entry("mac-20261226.0700")) == "20261226.0800")
        #expect(try read(entry("mac-20261225.1130"),
                         entry("mac-20261226.0800", #""draft":true,"prerelease":false"#),
                         entry("mac-20261226.0800", #""draft":false,"prerelease":true"#),
                         entry("mac-20261226.0800", file: "Other.zip"),
                         entry("mac-20261226.0800", state: "starter"),
                         entry("windows-20261226.0800"), entry("20261226.0800"), entry("mac-9.9")) == "20261225.1130")
        #expect(throws: AppUpdate.Problem.self) { try read(status: 403) }
        #expect(throws: AppUpdate.Problem.self) { try AppRelease.read(Data("{}".utf8), status: 200) }
    }
}
