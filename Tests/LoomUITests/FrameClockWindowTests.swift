import AppKit
@testable import LoomUI
import XCTest

@MainActor
final class FrameClockWindowTests: XCTestCase {
    func testReattachingObservesOnlyTheCurrentWindowAndCancellationReleasesClock() {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        let first = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let second = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false
        second.isReleasedWhenClosed = false
        defer {
            first.close()
            second.close()
        }
        let view = NSView(frame: frame)
        first.contentView = view
        weak var released: LoomFrameClock?
        autoreleasepool {
            let clock = LoomFrameClock(view: view)
            released = clock
            clock.visibilityOverride = false
            let cancel = clock.add(maxFps: 30) { _ in }
            XCTAssertFalse(clock.isRunning)
            first.contentView = nil
            second.contentView = view
            clock.reattach()
            clock.visibilityOverride = true
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: first)
            XCTAssertFalse(clock.isRunning)
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: second)
            XCTAssertTrue(clock.isRunning)
            cancel()
            XCTAssertFalse(clock.isRunning)
            XCTAssertEqual(clock.subscriberCount, 0)
        }
        XCTAssertNil(released)
    }
}
