import AppKit
import XCTest
@testable import LoomUI

final class ThemeRasterProgressTests: XCTestCase {
    @MainActor
    func testThemeCommitMakesProgressWithNoAvailableAsyncWorker() {
        let queue = DispatchQueue(label: "theme.raster.busy", attributes: .initiallyInactive)
        let raster = FlatRasterizer(queue: queue)
        let layers = (0..<12).map { _ in FlatLayer() }
        let rect = CGRect(x: 0, y: 0, width: 2, height: 2)
        let fill = DrawOp.fill(rect, CGColor(gray: 0.5, alpha: 1), 0, ellipse: false)
        raster.beginSync()
        for layer in layers {
            raster.render(layer, ops: [fill], size: rect.size, scale: 1, async: false)
        }
        let complete = DispatchSemaphore(value: 0)
        let resumed = expectation(description: "Worker queue resumed")
        Thread.detachNewThread {
            let result = complete.wait(timeout: .now() + 2)
            queue.activate()
            XCTAssertEqual(result, .success)
            resumed.fulfill()
        }
        raster.endThemeSync()
        complete.signal()
        wait(for: [resumed], timeout: 3)
        XCTAssertTrue(layers.allSatisfy { $0.displayedGeneration == $0.generation && $0.contents != nil })
    }

    func testRasterBatchPreservesHolesAndOrder() {
        let expected: [Int?] = (0..<128).map { $0.isMultiple(of: 7) ? nil : $0 }
        XCTAssertEqual(LoomParallel.map(expected.count) { expected[$0] }, expected)
        XCTAssertEqual(LoomParallel.map(1) { $0 + 1 }, [1])
        XCTAssertEqual(LoomParallel.map(0) { _ in 1 }, [])
    }
}
