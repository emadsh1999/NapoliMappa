import XCTest
@testable import HowToGo

@MainActor
final class ConcurrencyTests: XCTestCase {
    func testOlderSearchCannotOverwriteANewerOne() async {
        let gate = LatestRequestGate()
        let older = gate.begin()
        let newer = gate.begin()
        var applied: String?

        await Task.yield()
        if gate.isCurrent(older) { applied = "older" }
        if gate.isCurrent(newer) { applied = "newer" }

        XCTAssertEqual(applied, "newer")
        XCTAssertFalse(gate.isCurrent(older))
    }

    func testCancellingAPollingTaskStopsFurtherWork() async throws {
        final class Counter: @unchecked Sendable {
            var value = 0
        }
        let counter = Counter()
        let task = Task {
            while !Task.isCancelled {
                counter.value += 1
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        try await Task.sleep(for: .milliseconds(40))
        task.cancel()
        let stoppedAt = counter.value
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(counter.value, stoppedAt)
    }
}
