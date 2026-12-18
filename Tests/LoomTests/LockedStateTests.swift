import XCTest
@testable import LoomCore

final class LockedStateTests: XCTestCase {
    private enum Failure: Error {
        case expected
    }

    private func exercise(_ state: any LoomLockedState<Int?>) {
        XCTAssertNil(state.read { $0 })
        XCTAssertThrowsError(try state.update { value -> Void in
            value = 1
            throw Failure.expected
        })
        XCTAssertEqual(state.read { $0 }, 1)
        DispatchQueue.concurrentPerform(iterations: 1_000) { _ in
            state.update { $0 = ($0 ?? 0) + 1 }
        }
        XCTAssertEqual(state.read { $0 }, 1_001)
        state.update { $0 = nil }
        XCTAssertNil(state.read { $0 })
    }

    func testLockedState() {
        exercise(loomLocked(Int?.none))
    }

    func testQueueState() {
        exercise(QueueState(Int?.none))
    }
}
