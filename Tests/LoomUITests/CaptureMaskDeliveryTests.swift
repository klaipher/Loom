import AppKit
import XCTest
@testable import LoomUI

@MainActor
final class CaptureMaskDeliveryTests: XCTestCase {
    func testCompletedRequestReleasesItsCapturesWhileLaterRequestsRemain() {
        final class Token {}
        LoomCaptureMask.drainForTesting()
        weak var first: Token?
        do {
            let token = Token()
            first = token
            LoomCaptureMask.enqueueRequest { [token] in
                XCTAssertTrue(first === token)
            }
        }
        var indices: [Int] = []
        for index in 0 ..< 129 {
            LoomCaptureMask.enqueueRequest { indices.append(index) }
        }
        XCTAssertNotNil(first)
        LoomCaptureMask.drainBatch()
        XCTAssertNil(first)
        XCTAssertEqual(indices, [0])
        for _ in 0 ..< 32 { LoomCaptureMask.drainBatch() }
        XCTAssertEqual(indices, Array(0 ..< 65))
        LoomCaptureMask.drainForTesting()
        XCTAssertEqual(indices, Array(0 ..< 129))
    }

    func testLongQueueIsBoundedAndDrainForTestingFinishesTheRemainder() {
        LoomCaptureMask.drainForTesting()
        var order: [Int] = []
        for index in 0 ..< 12 {
            LoomCaptureMask.enqueueRequest { order.append(index) }
        }
        LoomCaptureMask.drainBatch()
        XCTAssertEqual(order, [0, 1])
        LoomCaptureMask.drainBatch()
        XCTAssertEqual(order, [0, 1, 2, 3])
        LoomCaptureMask.drainForTesting()
        XCTAssertEqual(order, Array(0 ..< 12))
    }

    func testDeliveryIsDeferredAndNewRequestsWaitForTheNextBatch() {
        var order: [Int] = []
        LoomCaptureMask.enqueueRequest {
            XCTAssertTrue(Thread.isMainThread)
            order.append(1)
            LoomCaptureMask.enqueueRequest { order.append(3) }
        }
        LoomCaptureMask.enqueueRequest { order.append(2) }
        XCTAssertTrue(order.isEmpty)
        LoomCaptureMask.drainForTesting()
        XCTAssertEqual(order, [1, 2])
        LoomCaptureMask.drainForTesting()
        XCTAssertEqual(order, [1, 2, 3])
        LoomCaptureMask.drainForTesting()
        XCTAssertEqual(order, [1, 2, 3])
    }
}
