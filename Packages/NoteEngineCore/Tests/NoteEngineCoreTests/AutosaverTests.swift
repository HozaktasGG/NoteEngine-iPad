import XCTest
@testable import NoteEngineCore

@MainActor
final class AutosaverTests: XCTestCase {
    private struct DiskFull: LocalizedError { var errorDescription: String? { "disk full" } }

    private func wait(upTo seconds: Double = 3, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testBurstOfChangesIsSavedOnce() async throws {
        var saves = 0
        let saver = Autosaver(pause: .milliseconds(150), maximumDelay: .seconds(10)) { saves += 1 }
        for _ in 0..<10 { saver.markChanged() }
        XCTAssertEqual(saver.state, .pending)
        XCTAssertEqual(saves, 0)
        try await wait { saver.state == .saved }
        XCTAssertEqual(saves, 1)
        XCTAssertFalse(saver.hasUnsavedChanges)
    }

    func testContinuousWritingStillSaves() async throws {
        var saves = 0
        let saver = Autosaver(pause: .seconds(60), maximumDelay: .milliseconds(100)) { saves += 1 }
        let start = Date()
        while saves == 0, Date().timeIntervalSince(start) < 3 {
            saver.markChanged()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(saves, 1)
    }

    func testChangeDuringSaveIsSavedToo() async throws {
        var value = 0, stored = 0
        var saver: Autosaver!
        saver = Autosaver(pause: .milliseconds(10)) {
            let snapshot = value
            try await Task.sleep(for: .milliseconds(80))
            stored = snapshot
        }
        value = 1
        saver.markChanged()
        try await wait { saver.state == .saving }
        value = 2
        saver.markChanged()
        try await wait { saver.state == .saved }
        XCTAssertEqual(stored, 2)
    }

    func testFlushSavesImmediatelyAndWaitsForRunningSave() async throws {
        var value = 0, stored = 0
        let saver = Autosaver(pause: .seconds(60)) {
            let snapshot = value
            try await Task.sleep(for: .milliseconds(30))
            stored = snapshot
        }
        value = 1
        saver.markChanged()
        async let first: Void = saver.flush()
        try await wait { saver.state == .saving }
        value = 2
        saver.markChanged()
        await saver.flush()
        await first
        XCTAssertEqual(stored, 2)
        XCTAssertFalse(saver.hasUnsavedChanges)
    }

    func testFailureIsReportedAndRetried() async throws {
        var attempts = 0
        var states: [SaveState] = []
        let saver = Autosaver(pause: .milliseconds(5), retryDelay: .milliseconds(20)) {
            attempts += 1
            if attempts < 3 { throw DiskFull() }
        }
        saver.onStateChange = { states.append($0) }
        saver.markChanged()
        try await wait { saver.state == .saved }
        XCTAssertEqual(attempts, 3)
        XCTAssertTrue(states.contains(.failed("disk full")))
        XCTAssertFalse(saver.hasUnsavedChanges)
    }
}
