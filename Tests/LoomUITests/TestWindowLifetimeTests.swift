import AppKit
import XCTest

extension NSWindow {
    func prepareLoomTestWindow() {
        isReleasedWhenClosed = false
        // The system window transition can occupy an AppKit worker until the next
        // display refresh. The view and its display link still animate normally.
        animationBehavior = .none
    }
}

final class TestWindowLifetimeTests: XCTestCase {
    @MainActor
    func testOrderTransitionsAreIndependentOfTheContentClock() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.prepareLoomTestWindow()
        defer { window.close() }
        XCTAssertFalse(window.isReleasedWhenClosed)
        XCTAssertEqual(window.animationBehavior, .none)
    }
}
