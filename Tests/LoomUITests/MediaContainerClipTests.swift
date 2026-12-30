import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor
private final class ClipRow: @MainActor LoomNativeControl {
    let view = NSView()

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@MainActor
final class MediaContainerClipTests: XCTestCase {
    private func makeView() throws -> LoomView {
        let doc = try LoomCompiler.compile(#"""
        HStack(spacing: 0, alignment: .top) {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(spacing: 0) { Media("shown").frame(height: 50).fillWidth().id("shown") }
            }.frame(width: 300, height: 400).id("shownScroll")
            ScrollView {
                VStack(spacing: 0) { Media("hidden").frame(height: 50).fillWidth().id("hidden") }
            }.frame(width: 300, height: 400).offset(x: 260).id("hiddenScroll")
        }.frame(width: 300, height: 400).clip()
            Spacer()
        }.fillWidth()
        """#)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.mediaFollowsScroll = true
        view.media = { _, _ in ClipRow() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.prepareLoomTestWindow()
        window.contentView = view
        addTeardownBlock { window.close() }
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func visibleRect(of id: String, in view: LoomView) throws -> CGRect {
        let element = try XCTUnwrap(view.element(id: id))
        let media = try XCTUnwrap(view.nativeView(for: element))
        let container = try unsafe XCTUnwrap(media.superview?.superview as? LoomMediaScrollContainer)
        let layer = try XCTUnwrap(container.layer)
        var visible = layer.bounds
        if let mask = layer.mask { visible = visible.intersection(mask.frame) }
        let inView = container.convert(visible, to: view)
        return inView.intersection(media.convert(media.bounds, to: view))
    }

    func testMediaInAScrollOutsideAClippingAncestorStaysClipped() throws {
        let view = try makeView()
        XCTAssertEqual(try visibleRect(of: "shown", in: view).width, 300, accuracy: 0.5)
        XCTAssertEqual(try visibleRect(of: "hidden", in: view).width, 40, accuracy: 0.5)
    }
}
