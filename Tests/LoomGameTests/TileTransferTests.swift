import LoomGame
import XCTest

final class TileTransferTests: XCTestCase {
    func testCollisionValueTransferPreservesWireTag() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        for tag in UInt8(0)...5 {
            XCTAssertEqual(transfer(LoomTileCollision(rawValue: tag))?.rawValue, tag)
        }
    }
}
