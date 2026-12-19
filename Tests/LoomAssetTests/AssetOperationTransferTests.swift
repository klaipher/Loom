import XCTest
import LoomAssetWire

final class AssetOperationTransferTests: XCTestCase {
    func testWireIdentifiersAreUnchangedAcrossTransfers() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        XCTAssertEqual(transfer(LoomAssetServiceInterface.Operation.archive).rawValue, 1)
        XCTAssertEqual(transfer(LoomAssetServiceInterface.Operation.json).rawValue, 3)
        XCTAssertEqual(transfer(LoomAssetServiceInterface.Status.success).rawValue, 0)
        XCTAssertEqual(transfer(LoomAssetServiceInterface.Status.busy).rawValue, 3)
    }
}
