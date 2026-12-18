import XCTest
import LoomUI

final class UIValueConcurrencyTests: XCTestCase {
    private func copy<T: Sendable>(_ value: T) -> T { value }

    func testBudgetsAreSendableValues() {
        var game = copy(LoomEffectBudget.pluginGame)
        game.continuous?.movingBodies = 0
        XCTAssertNotEqual(game.continuous, copy(LoomContinuousBudget.plugin))
        XCTAssertEqual(LoomEffectBudget.pluginGame.continuous, .plugin)
        XCTAssertEqual(copy(LoomHapticBudget.plugin), .plugin)
    }

    func testMenuAndModalStylesAreSendableValues() {
        var shadow = copy(LoomMenuPanel.Shadow.menu)
        shadow.radius += 1
        XCTAssertNotEqual(shadow, .menu)
        var options = copy(LoomModalView.Options.overlay)
        options.insert(.contentBelowBackground)
        XCTAssertTrue(options.contains(.overlay))
        XCTAssertFalse(LoomModalView.Options.overlay.contains(.contentBelowBackground))
    }
}
