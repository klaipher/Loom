import LoomGLTF
import LoomModelPayload
import XCTest

final class ModelLimitsTransferTests: XCTestCase {
    func testImportSettingsKeepTheirOwnResolverAndBudget() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        var first = GLTFImportOptions.untrusted
        let initial = transfer(first.limits)
        first.limits.maxMeshes = 1
        first.resolveURI = { _ in Data([1]) }
        let next = GLTFImportOptions.untrusted
        XCTAssertEqual(next.limits, initial)
        XCTAssertNil(next.resolveURI)
        XCTAssertEqual(first.resolveURI?("asset"), Data([1]))
    }
}
