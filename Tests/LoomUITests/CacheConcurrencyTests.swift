import CoreGraphics
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest

final class CacheConcurrencyTests: XCTestCase {
    func testIndependentPickedImageStoresIssueDistinctTokensConcurrently() throws {
        let bitmap = try unsafe XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(bitmap.makeImage())
        let tokens = loomLocked(Set<String>())
        DispatchQueue.concurrentPerform(iterations: 128) { _ in
            let name = LoomPickedImages().add(image)
            tokens.update { _ = $0.insert(name) }
        }
        XCTAssertEqual(tokens.read { $0.count }, 128)
    }

    func testNestedWarningCapturesPreserveEachThreadAndTheGlobalFallback() {
        let saved = LoomCompilation.lastWarnings
        defer { LoomCompilation.lastWarnings = saved }
        LoomCompilation.lastWarnings = [.init(message: "outside")]
        DispatchQueue.concurrentPerform(iterations: 32) { index in
            let (nested, outer) = LoomCompilation.capturingWarnings {
                LoomCompilation.lastWarnings = [.init(message: "outer-\(index)")]
                return LoomCompilation.capturingWarnings {
                    LoomCompilation.lastWarnings = [.init(message: "inner-\(index)")]
                }.1
            }
            XCTAssertEqual(nested.map(\.message), ["inner-\(index)"])
            XCTAssertEqual(outer.map(\.message), ["outer-\(index)"])
        }
        XCTAssertEqual(LoomCompilation.lastWarnings.map(\.message), ["outside"])
    }
}
