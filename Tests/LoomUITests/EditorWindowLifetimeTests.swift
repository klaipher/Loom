import AppKit
@testable import LoomTools
import XCTest

final class EditorWindowLifetimeTests: XCTestCase {
    @MainActor
    func testCloseDetachesBrowserAndLeavesAnotherWindowOpen() throws {
        _ = NSApplication.shared
        let firstName = UUID().uuidString
        let secondName = UUID().uuidString
        let first = LoomEditorBrowserWindow.present(title: "First", items: [], autosaveName: firstName)
        let second = LoomEditorBrowserWindow.present(title: "Second", items: [], autosaveName: secondName)
        defer {
            first.close()
            second.close()
            NSWindow.removeFrame(usingName: firstName)
            NSWindow.removeFrame(usingName: secondName)
        }
        let browser = try XCTUnwrap(second.contentView as? LoomEditorBrowserView)
        XCTAssertTrue(first.contentView is LoomEditorBrowserView)
        first.performClose(nil)
        XCTAssertNil(first.contentView)
        XCTAssertTrue(second.contentView === browser)
    }

    @MainActor
    func testClosingAndReopeningReleasesTheOldWindowAndContent() {
        _ = NSApplication.shared
        let name = UUID().uuidString
        defer { NSWindow.removeFrame(usingName: name) }
        weak var oldWindow: NSWindow?
        weak var oldContent: NSView?
        autoreleasepool {
            let window = LoomEditorBrowserWindow.present(title: "First", items: [], autosaveName: name)
            window.animationBehavior = .none
            oldWindow = window
            oldContent = window.contentView
            window.close()
            XCTAssertNil(window.contentView)
        }
        let reopened = LoomEditorBrowserWindow.present(title: "Reopened", items: [], autosaveName: name)
        defer { reopened.close() }
        XCTAssertTrue(reopened.contentView is LoomEditorBrowserView)
        let deadline = Date().addingTimeInterval(3)
        while (oldWindow != nil || oldContent != nil) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(oldContent)
        XCTAssertNil(oldWindow)
    }

    @MainActor
    func testEditorStylePreservesAnExistingToolbar() throws {
        guard #available(macOS 11, *) else { throw XCTSkip("Unified toolbars require macOS 11") }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        LoomEditorWindowStyle.configure(window)
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(window.titlebarSeparatorStyle, .none)
        window.titlebarSeparatorStyle = .line
        LoomEditorWindowStyle.configure(window)
        XCTAssertTrue(window.toolbar === toolbar)
        XCTAssertEqual(window.titlebarSeparatorStyle, .line)
    }
}
