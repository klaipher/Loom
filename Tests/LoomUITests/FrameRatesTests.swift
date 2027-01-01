import XCTest
import AppKit
import LoomCore
@testable import LoomUI

final class FrameRatesTests: XCTestCase {
    func testGeometryMovesAtTheFastRateAndFadesKeepTheSystemRate() {
        let curve = LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0)
        let constrained = LoomFrameRates.constrained
        let moved = curve.animation(keyPath: "bounds.size.width", from: 1)
        XCTAssertEqual(moved.preferredFrameRateRange.preferred, constrained ? 60 : 120)
        let faded = curve.animation(keyPath: "opacity", from: 0)
        XCTAssertEqual(faded.preferredFrameRateRange.preferred, CAFrameRateRange.default.preferred)
    }

    func testAConstrainedSystemHalvesTheInteractiveRate() {
        XCTAssertEqual(LoomFrameRates.interactive(constrained: false).minimum, 80)
        XCTAssertEqual(LoomFrameRates.interactive(constrained: true).minimum, 30)
        XCTAssertEqual(LoomFrameRates.interactive(constrained: true).maximum, 60)
    }

    func testDelayedMotionCarriesTheRateOnItsGroup() {
        let curve = LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0.1)
        let delayed = curve.animation(keyPath: "position", from: NSValue(point: .zero))
        XCTAssertTrue(delayed is CAAnimationGroup)
        XCTAssertEqual(delayed.preferredFrameRateRange.preferred, LoomFrameRates.constrained ? 60 : 120)
    }
}
