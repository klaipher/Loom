import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor
final class ImageNamesTests: XCTestCase {
    private var published: [String: CGImage] = [:]
    private var watched: [String] = []

    private func prepareImages() {
        addTeardownBlock { [self] in
            watched.forEach { LoomImageNames.unwatch($0) }
            watched = []
            published = [:]
        }
    }

    private func image(_ gray: CGFloat) throws -> CGImage {
        let ctx = try unsafe XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func watch(_ name: String) {
        LoomImageNames.watch(name)
        watched.append(name)
    }

    private func makeView(_ source: String) throws -> LoomView {
        var theme = LoomTheme.light
        theme.images = { [weak self] in self?.published[$0] }
        let view = LoomView(document: try LoomCompiler.compile(source), theme: theme, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.updateNow()
        return view
    }

    private func imageLayer(_ view: LoomView, _ id: String) throws -> ImageLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? ImageLayer)
    }

    func testArrivalRepaintsOnlyTheLayersShowingTheName() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).thumb"
        watch(name)
        let view = try makeView("""
        VStack {
            Image("\(name)").frame(width: 40, height: 40).id("a")
            Image("\(name)").frame(width: 20, height: 20).id("b")
            Rect().frame(width: 10, height: 10).background(.accent).id("c")
        }
        """)
        let a = try imageLayer(view, "a")
        let b = try imageLayer(view, "b")
        XCTAssertNil(a.contents)
        let passes = view.renderPasses
        let arrived = try image(0.2)
        published[name] = arrived
        LoomImageNames.invalidate([name])
        XCTAssertTrue((a.contents as AnyObject?) === arrived)
        XCTAssertTrue((b.contents as AnyObject?) === arrived)
        XCTAssertTrue(try imageLayer(view, "a") === a, "the layer is updated in place")
        XCTAssertEqual(view.renderPasses, passes, "no render pass")
    }

    func testAFullImageReplacesTheThumbnailWithoutABlankFrame() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).photo"
        watch(name)
        let thumb = try image(0.3)
        published[name] = thumb
        let view = try makeView("VStack { Image(\"\(name)\").frame(width: 40, height: 40).id(\"a\") }")
        let a = try imageLayer(view, "a")
        XCTAssertTrue((a.contents as AnyObject?) === thumb)
        let full = try image(0.7)
        published[name] = full
        LoomImageNames.invalidate([name])
        XCTAssertTrue((a.contents as AnyObject?) === full)
        XCTAssertNil(a.animation(forKey: "contents"))
    }

    func testUnwatchedNamesAreNotTracked() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).plain"
        let view = try makeView("VStack { Image(\"\(name)\").frame(width: 40, height: 40).id(\"a\") }")
        XCTAssertNil(LoomImageNames.layers[name])
        let a = try imageLayer(view, "a")
        let shown = a.contents as AnyObject?
        let arrived = try image(0.5)
        published[name] = arrived
        LoomImageNames.invalidate([name])
        XCTAssertTrue((a.contents as AnyObject?) === shown, "only watched names repaint")
        XCTAssertFalse((a.contents as AnyObject?) === arrived)
    }

    func testForgetDropsTheRegistryCacheForTheName() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).cached"
        watch(name)
        published[name] = try image(0.4)
        _ = try makeView("VStack { Image(\"\(name)\").frame(width: 40, height: 40) }")
        XCTAssertTrue(ImageLayer.cache.keys.contains { $0.hasPrefix(name + "|") })
        LoomImageNames.forget([name])
        XCTAssertFalse(ImageLayer.cache.keys.contains { $0.hasPrefix(name + "|") })
    }

    func testWatchCountsAndUnwatchDropsTheLayers() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).counted"
        LoomImageNames.watch(name)
        LoomImageNames.watch(name)
        _ = try makeView("VStack { Image(\"\(name)\").frame(width: 40, height: 40) }")
        XCTAssertNotNil(LoomImageNames.layers[name])
        LoomImageNames.unwatch(name)
        XCTAssertTrue(LoomImageNames.isWatched(name))
        LoomImageNames.unwatch(name)
        XCTAssertFalse(LoomImageNames.isWatched(name))
        XCTAssertNil(LoomImageNames.layers[name])
    }

    func testWatchedImagesKeepListRowsUnflattened() throws {
        prepareImages()
        let name = "dyn.\(UUID().uuidString).row"
        let view = try makeView("List { for r in [1] key r { HStack { Image(\"\(name)\").frame(width: 20, height: 20) }.background(.card) } }")
        var row: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .hstack { row = $0 } }
        let hstack = try XCTUnwrap(row)
        XCTAssertTrue(Flattener.isFlattenable(hstack))
        watch(name)
        XCTAssertFalse(Flattener.isFlattenable(hstack))
    }
}
