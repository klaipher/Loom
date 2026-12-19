import Foundation
import XCTest
@testable import LoomCore

final class ShapeInterningTests: XCTestCase {
    func testConcurrentLookupPreservesKeysAndFieldIndices() {
        let names = (0..<64).map { ["field-\($0)", "id", "value"] }
        DispatchQueue.concurrentPerform(iterations: 4096) { iteration in
            let keys = names[iteration % names.count]
            let shape = LoomShape.of(sorted: keys)
            XCTAssertEqual(shape.keys, keys)
            XCTAssertEqual(shape.index(of: "id"), 1)
            XCTAssertEqual(shape.index(of: keys[0]), 0)
            XCTAssertNil(shape.index(of: "absent"))
        }
        XCTAssertTrue(LoomShape.of(sorted: []) === LoomShape.empty)
    }
}
