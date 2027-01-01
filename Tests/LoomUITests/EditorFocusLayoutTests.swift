import AppKit
import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

@MainActor
final class EditorFocusLayoutTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    func testEmptyHintStaysCenteredWhileItsPaneCollapses() throws {
        _ = NSApplication.shared
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 240))
        let hint = EmptyHintView(icon: "square.dashed", title: "No document", subtitle: "Pick an item.")
        hint.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(hint)
        let width = hint.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            hint.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            hint.topAnchor.constraint(equalTo: host.topAnchor),
            hint.heightAnchor.constraint(equalTo: host.heightAnchor),
            width
        ])
        let stack = try XCTUnwrap(hint.subviews.first { $0 is NSStackView })
        for size: CGFloat in [0, 20, 48, 320, 640, 0, 320] {
            width.constant = size
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(stack.frame.midX, hint.bounds.midX, accuracy: 0.5)
            if size >= 48 {
                XCTAssertGreaterThanOrEqual(stack.frame.minX, 23.5)
                XCTAssertLessThanOrEqual(stack.frame.maxX, size - 23.5)
            }
        }
    }

    func testClosingWhileFocusedKeepsTheNextWindowLayout() throws {
        _ = NSApplication.shared
        let store = try makeStore()
        let (browser, window) = makeBrowser(store)
        let first = try awaitEditor("First", in: browser)
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(first.isBottomPanelVisible)

        first.setFocusMode(true)
        XCTAssertFalse(browser.isSidebarVisible)
        XCTAssertFalse(first.isBottomPanelVisible)
        XCTAssertFalse(store.sidebarCollapsed)
        XCTAssertFalse(store.bottomPanelCollapsed)

        browser.closeActiveTab()
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(browser.openTabs.isEmpty)
        window.close()

        let (reopened, _) = makeBrowser(store)
        let nextEditor = try awaitEditor("First", in: reopened)
        XCTAssertTrue(reopened.isSidebarVisible)
        XCTAssertTrue(nextEditor.isBottomPanelVisible)
    }

    func testSidebarFollowsTheDisplayedTabsFocusMode() throws {
        _ = NSApplication.shared
        let store = try makeStore()
        let (browser, _) = makeBrowser(store)
        let first = try awaitEditor("First", in: browser)
        first.setFocusMode(true)
        XCTAssertFalse(browser.isSidebarVisible)

        browser.select(1)
        let second = try awaitEditor("Second", in: browser)
        XCTAssertFalse(second.isFocusMode)
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(second.isBottomPanelVisible)

        browser.select(0)
        XCTAssertTrue(browser.editor === first)
        XCTAssertTrue(first.isFocusMode)
        XCTAssertFalse(browser.isSidebarVisible)
        XCTAssertFalse(first.isBottomPanelVisible)

        first.setFocusMode(false)
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(first.isBottomPanelVisible)

        browser.setSidebarVisible(false)
        first.setBottomPanelVisible(false)
        XCTAssertTrue(store.sidebarCollapsed)
        XCTAssertTrue(store.bottomPanelCollapsed)
        first.setFocusMode(true)
        browser.setSidebarVisible(true)
        first.setBottomPanelVisible(true)
        XCTAssertTrue(store.sidebarCollapsed)
        XCTAssertTrue(store.bottomPanelCollapsed)
        first.setFocusMode(false)
        XCTAssertFalse(browser.isSidebarVisible)
        XCTAssertFalse(first.isBottomPanelVisible)
        XCTAssertTrue(store.sidebarCollapsed)
        XCTAssertTrue(store.bottomPanelCollapsed)
    }

    private func makeStore() throws -> LoomEditorLayoutStore {
        let suite = "loom-editor-focus-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return LoomEditorLayoutStore(defaults: defaults)
    }

    private func makeBrowser(_ store: LoomEditorLayoutStore) -> (LoomEditorBrowserView, NSWindow) {
        let items = ["First", "Second"].map { title in
            LoomEditorBrowserItem(title: title, section: "Demos") {
                LoomEditorConfiguration(title: title, source: #"Text("Ready")"#,
                                        context: LoomUIContext(theme: .light, localize: { $0 }))
            }
        }
        let browser = LoomEditorBrowserView(items: items, layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.prepareLoomTestWindow()
        window.contentView = browser
        addTeardownBlock {
            browser.releaseAllEditors()
            window.close()
        }
        return (browser, window)
    }

    private func awaitEditor(_ title: String, in browser: LoomEditorBrowserView) throws -> LoomEditorView {
        let ready = NSPredicate { _, _ in
            browser.editor?.title == title && browser.editor?.compiledCurrentSource == true
        }
        let opened = expectation(for: ready, evaluatedWith: nil)
        wait(for: [opened], timeout: 5)
        return try XCTUnwrap(browser.editor)
    }
}
