import LoomAssetWire
import XCTest

final class AssetValueTransferTests: XCTestCase {
    func testValueAndReplyLimitRemainConsistent() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        let limit = transfer(LoomAssetValuePayload.Limits.json)
        let value = LoomAssetValue.list([.string("sample")])
        XCTAssertEqual(transfer(value), value)
        XCTAssertEqual(limit.replyBytes, LoomAssetValuePayload.Limits.json.replyBytes)
    }
}
