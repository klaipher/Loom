import AppKit
import XCTest
@testable import LoomUI

final class BitmapTests: XCTestCase {
    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        let w = image.width, h = image.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        try out.withUnsafeMutableBytes { buf in
            let ctx = try unsafe XCTUnwrap(CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    private static func paint(_ ctx: CGContext, _ w: Int, _ h: Int) throws {
        unsafe ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [0.2, 0.5, 0.9, 0.8])))
        ctx.fillEllipse(in: CGRect(x: 1, y: 1, width: w - 2, height: h - 2))
        unsafe ctx.setStrokeColor(try XCTUnwrap(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [0.9, 0.1, 0.1, 1])))
        ctx.stroke(CGRect(x: 3.5, y: 2.5, width: Double(w) / 2, height: Double(h) / 3))
    }

    func testMatchesBitmapContextImage() throws {
        for (w, h) in [(1, 1), (7, 3), (48, 48), (130, 64), (600, 40), (803, 88)] {
            let reference = try XCTUnwrap(LoomRasterSpace.context(width: w, height: h, space: LoomRasterSpace.sRGB))
            try BitmapTests.paint(reference, w, h)
            let expected = try XCTUnwrap(reference.makeImage())
            let bitmap = try XCTUnwrap(LoomBitmap(width: w, height: h, space: LoomRasterSpace.sRGB))
            try BitmapTests.paint(bitmap.context, w, h)
            let image = try XCTUnwrap(bitmap.makeImage())
            XCTAssertEqual(image.width, w)
            XCTAssertEqual(image.height, h)
            XCTAssertEqual(image.bitmapInfo, expected.bitmapInfo)
            XCTAssertEqual(image.alphaInfo, expected.alphaInfo)
            XCTAssertEqual(image.bytesPerRow, expected.bytesPerRow)
            XCTAssertEqual(try BitmapTests.pixels(image), try BitmapTests.pixels(expected), "\(w)x\(h)")
        }
    }

    func testRowsAreAlignedSoCoreAnimationUsesTheImageWithoutACopy() throws {
        for w in [1, 7, 13, 17, 48, 130, 601, 803] {
            let small = try XCTUnwrap(LoomBitmap(width: w, height: 3, space: LoomRasterSpace.sRGB))
            XCTAssertEqual(try XCTUnwrap(small.makeImage()).bytesPerRow % 64, 0, "\(w)x3")
            let large = try XCTUnwrap(LoomBitmap(width: w, height: 400, space: LoomRasterSpace.sRGB))
            XCTAssertEqual(try XCTUnwrap(large.makeImage()).bytesPerRow % 64, 0, "\(w)x400")
            let context = try XCTUnwrap(LoomRasterSpace.context(width: w, height: 3, space: LoomRasterSpace.sRGB))
            XCTAssertEqual(try XCTUnwrap(context.makeImage()).bytesPerRow % 64, 0, "context \(w)x3")
            XCTAssertLessThan(small.bytesPerRow - w * 4, 64)
        }
    }

    func testSixteenBitMatches() throws {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let reference = try unsafe XCTUnwrap(CGContext(data: nil, width: 90, height: 50, bitsPerComponent: 16, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: info))
        try BitmapTests.paint(reference, 90, 50)
        let bitmap = try XCTUnwrap(LoomBitmap(width: 90, height: 50, space: LoomRasterSpace.sRGB, bitsPerComponent: 16, bitmapInfo: info))
        try BitmapTests.paint(bitmap.context, 90, 50)
        let image = try XCTUnwrap(bitmap.makeImage())
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertEqual(image.bitsPerPixel, 64)
        XCTAssertEqual(try BitmapTests.pixels(image), try BitmapTests.pixels(try XCTUnwrap(reference.makeImage())))
    }

    func testBuffersAreFreedWithTheirImages() throws {
        let before = LoomBitmap.live
        try autoreleasepool {
            var images: [CGImage] = []
            for side in [4, 20, 40, 80] {
                let bitmap = try XCTUnwrap(LoomBitmap(width: side, height: side, space: LoomRasterSpace.sRGB))
                try BitmapTests.paint(bitmap.context, side, side)
                images.append(try XCTUnwrap(bitmap.makeImage()))
                XCTAssertNil(bitmap.makeImage())
            }
            _ = LoomBitmap(width: 30, height: 30, space: LoomRasterSpace.sRGB)
            let large = try XCTUnwrap(LoomBitmap(width: 300, height: 300, space: LoomRasterSpace.sRGB))
            XCTAssertNotNil(large.makeImage())
            XCTAssertEqual(LoomBitmap.live, before + 4)
            let layer = CALayer()
            layer.contents = images[3]
            CATransaction.flush()
            layer.contents = nil
            images.removeAll()
        }
        CATransaction.flush()
        XCTAssertEqual(LoomBitmap.live, before)
    }

    func testImageOutlivesItsBitmap() throws {
        var image: CGImage?
        try autoreleasepool {
            let bitmap = try XCTUnwrap(LoomBitmap(width: 60, height: 40, space: LoomRasterSpace.sRGB))
            unsafe bitmap.context.setFillColor(try XCTUnwrap(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [1, 0, 0, 1])))
            bitmap.context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
            image = bitmap.makeImage()
        }
        let px = try BitmapTests.pixels(try XCTUnwrap(image))
        XCTAssertEqual(Array(px[0..<4]), [255, 0, 0, 255])
        XCTAssertEqual(Array(px[(px.count - 4)...]), [255, 0, 0, 255])
    }

    func testRejectsEmptyAndOverflowingSizes() {
        XCTAssertNil(LoomBitmap(width: 0, height: 10, space: LoomRasterSpace.sRGB))
        XCTAssertNil(LoomBitmap(width: 10, height: 0, space: LoomRasterSpace.sRGB))
        XCTAssertNil(LoomBitmap(width: Int.max / 2, height: Int.max / 2, space: LoomRasterSpace.sRGB))
    }
}
