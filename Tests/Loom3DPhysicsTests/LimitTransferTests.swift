import Loom3DPhysics
import XCTest

final class LimitTransferTests: XCTestCase {
    func testChangingWorkerLimitsPreservesDefaults() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        var local = transfer(P3Limits.untrusted)
        let original = local.maxBodies
        local.maxBodies = 0
        XCTAssertEqual(P3Limits.untrusted.maxBodies, original)
        XCTAssertNotEqual(local, P3Limits.untrusted)
    }
}
