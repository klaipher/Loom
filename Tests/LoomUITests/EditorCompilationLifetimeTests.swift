import AppKit
import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class EditorCompilationLifetimeTests: XCTestCase {
    @MainActor
    func testReopeningWhileCompilationFinishesDoesNotRestoreClosedPreview() {
        _ = NSApplication.shared
        let name = UUID().uuidString
        defer { NSWindow.removeFrame(usingName: name) }
        let started = expectation(description: "First compilation started")
        let resume = DispatchSemaphore(value: 0)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        var config = LoomEditorConfiguration(title: "Editor", source: #"Text("First")"#, context: context)
        config.isolatedCompiler = { source in
            started.fulfill()
            guard resume.wait(timeout: .now() + 10) == .success else {
                throw LoomCompilation.Failure(message: "Timed out waiting for the first window to close")
            }
            return try LoomCompiler.compile(source)
        }
        let first = LoomEditorView(config)
        var staleCallbacks = 0
        first.onCompilation = { _ in staleCallbacks += 1 }
        let window = EditorDocumentWindow.present(first, title: config.title, minimum: .zero, autosaveName: name) {
            first.releasePreviewRuntime()
        }
        wait(for: [started], timeout: 5)
        window.close()
        resume.signal()

        config.source = #"Text("Second")"#
        config.isolatedCompiler = { try LoomCompiler.compile($0) }
        let applied = expectation(description: "Second compilation applied")
        let second = LoomEditorView(config)
        second.onCompilation = { _ in applied.fulfill() }
        let reopened = EditorDocumentWindow.present(second, title: config.title, minimum: .zero, autosaveName: name) {
            second.releasePreviewRuntime()
        }
        defer { reopened.close() }
        wait(for: [applied], timeout: 5)
        XCTAssertEqual(staleCallbacks, 0)
        XCTAssertNil(first.preview)
        XCTAssertNotNil(second.preview)
    }
}
