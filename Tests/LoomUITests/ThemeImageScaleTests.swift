import AppKit
import LoomSupport
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

@MainActor
final class ThemeImageScaleTests: XCTestCase {
    private func icon(pixels: Int) throws -> CGImage {
        let context = try unsafe XCTUnwrap(CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return try XCTUnwrap(context.makeImage())
    }

    private func theme(scale: CGFloat, image: CGImage) -> LoomTheme {
        var theme = LoomTheme.light
        theme.images = { $0 == "icon.archiveScaleProbe" ? image : nil }
        theme.imageScale = scale
        return theme
    }

    private func imageLayer(in view: LoomView) throws -> ImageLayer? {
        var found: ImageLayer?
        func walk(_ layer: CALayer) {
            if let image = layer as? ImageLayer, image.contents != nil { found = image }
            layer.sublayers?.forEach(walk)
        }
        walk(try XCTUnwrap(view.layer))
        return found
    }

    func testThemeRebuiltForANewScreenScaleReplacesTheCachedIcon() throws {
        let source = """
        VStack(spacing: 0) {
            Image("icon.archiveScaleProbe").contentMode("center").id("icon")
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let retina = try icon(pixels: 48)
        let view = LoomView(document: doc, context: LoomUIContext(theme: theme(scale: 2, image: retina), localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.wantsLayer = true
        view.setDeveloperRasterScale(2)
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "icon"))
        XCTAssertEqual(view.rect(of: element).size, CGSize(width: 24, height: 24))

        view.setDeveloperRasterScale(1)
        view.updateNow()
        XCTAssertEqual(view.rect(of: element).size, CGSize(width: 24, height: 24))

        let plain = try icon(pixels: 24)
        view.theme = theme(scale: 1, image: plain)
        view.updateNow()
        let shown = try XCTUnwrap(imageLayer(in: view)?.contents)
        XCTAssertEqual((try XCTUnwrap(cfCast(shown, to: CGImage.self))).width, 24)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "icon"))).size, CGSize(width: 24, height: 24))
    }
}
