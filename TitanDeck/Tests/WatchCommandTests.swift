import XCTest
@testable import TitanDeck

final class WatchCommandTests: XCTestCase {
    func testRoundTrip() {
        let command = WatchCommand(kind: .release, playback: 12)
        XCTAssertEqual(WatchCommand(message: command.message), command)
        XCTAssertEqual(command.action, .playbackRelease(userNumber: 12))
    }

    func testRejectsBadMessages() {
        XCTAssertNil(WatchCommand(message: [:]))
        XCTAssertNil(WatchCommand(message: ["command": "explode", "playback": 1]))
        XCTAssertNil(WatchCommand(message: ["command": "go", "playback": 0]))
        XCTAssertNil(WatchCommand(message: ["command": "go", "playback": "3"]))
    }

    /// Woken in the background the app has no cues yet: the Watch must keep its list.
    func testWhatTheWatchIsToldLeavesOutWhatIsntKnown() {
        let early = WatchBridge.context(host: nil, cues: nil, holdToGo: true)
        XCTAssertNil(early[WatchCue.contextKey])
        XCTAssertNil(early[WatchReply.hostContextKey])
        XCTAssertEqual(early[WatchReply.holdContextKey] as? Bool, true)

        let cue = WatchCue(titanId: 7, title: "Night", onDeck: true)
        let full = WatchBridge.context(host: "10.0.0.5", cues: [cue], holdToGo: false)
        XCTAssertEqual(WatchCue.list(from: full[WatchCue.contextKey]), [cue])
        XCTAssertEqual(full[WatchReply.hostContextKey] as? String, "10.0.0.5")
        XCTAssertEqual(full[WatchReply.holdContextKey] as? Bool, false)
    }

    func testReplyRoundTrip() {
        let reply = WatchReply(ok: false, milliseconds: 501, error: "timed out")
        XCTAssertEqual(WatchReply(message: reply.message), reply)
        XCTAssertEqual(WatchReply(message: [:]), WatchReply(ok: false, milliseconds: 0, error: nil))
    }
}
