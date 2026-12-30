import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class FakeImageSource: LoomImageSource {
    struct Load {
        let name: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
    }

    var synchronous = true
    var keepsShown = false
    var shown: [CGImage?] = []
    var loads: [Load] = []
    var cancelled: [String] = []
    var live = 0

    func handles(_ name: String) -> Bool { name.hasPrefix("peer:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loads.append(Load(name: name, size: size, scale: scale, update: update))
        live += 1
        shown.append(LoomImageLoad.shownImage)
        if synchronous {
            do { update(try FakeImageSource.image(name), false) } catch { XCTFail("\(error)") }
        } else if keepsShown, let image = LoomImageLoad.shownImage {
            update(image, false)
        }
        return LoomImageRequest { [weak self] in
            self?.cancelled.append(name)
            self?.live -= 1
        }
    }

    private static let images = loomLocked([String: CGImage]())

    static func image(_ name: String) throws -> CGImage {
        if let image = images.read({ $0[name] }) { return image }
        let ctx = try unsafe XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        ctx.setFillColor(CGColor(srgbRed: CGFloat(name.count % 7) / 7, green: 0.5, blue: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let image = try XCTUnwrap(ctx.makeImage())
        return images.update { cache in
            if let cached = cache[name] { return cached }
            cache[name] = image
            return image
        }
    }
}
