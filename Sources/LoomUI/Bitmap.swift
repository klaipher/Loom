import CoreGraphics
import Foundation
import LoomCore

@safe final class LoomBitmap {
    static let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    static let ownedLimit = 32 << 10

    static func rowBytes(_ width: Int, bytesPerPixel: Int = 4) -> Int {
        (width * bytesPerPixel + 63) & ~63
    }

    #if DEBUG
    private static let liveCount = loomLocked(0)
    static var live: Int { liveCount.read { $0 } }
    #endif

    let context: CGContext
    let width: Int
    let height: Int
    let bytesPerRow: Int
    private let bitsPerComponent: Int
    private let bitmapInfo: UInt32
    private let space: CGColorSpace
    private let owned: Bool
    private var buffer: UnsafeMutableRawPointer?

    init?(width: Int, height: Int, space: CGColorSpace, bitsPerComponent: Int = 8, bitmapInfo: UInt32 = LoomBitmap.bgra) {
        let bytesPerPixel = bitsPerComponent == 16 ? 8 : 4
        guard width > 0, height > 0, width <= Int(Int32.max) / bytesPerPixel else { return nil }
        let row = LoomBitmap.rowBytes(width, bytesPerPixel: bytesPerPixel)
        let (total, overflow) = row.multipliedReportingOverflow(by: height)
        guard !overflow else { return nil }
        let buffer = unsafe total < LoomBitmap.ownedLimit ? calloc(total, 1) : nil
        guard let ctx = unsafe CGContext(data: buffer, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: row, space: space, bitmapInfo: bitmapInfo) else {
            unsafe free(buffer)
            return nil
        }
        self.context = ctx
        self.width = width
        self.height = height
        self.bytesPerRow = row
        self.bitsPerComponent = bitsPerComponent
        self.bitmapInfo = bitmapInfo
        self.space = space
        self.owned = unsafe buffer != nil
        unsafe self.buffer = unsafe buffer
        if unsafe buffer != nil { LoomBitmap.track(1) }
    }

    deinit {
        if let buffer = unsafe buffer { unsafe LoomBitmap.release(buffer) }
    }

    func makeImage() -> CGImage? {
        guard owned else { return context.makeImage() }
        guard let base = unsafe buffer else { return nil }
        unsafe buffer = nil
        guard let provider = unsafe CGDataProvider(dataInfo: nil, data: base, size: bytesPerRow * height, releaseData: { _, data, _ in
            unsafe LoomBitmap.release(UnsafeMutableRawPointer(mutating: data))
        }) else {
            unsafe LoomBitmap.release(base)
            return nil
        }
        return unsafe CGImage(width: width, height: height, bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerComponent == 16 ? 64 : 32, bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func release(_ base: UnsafeMutableRawPointer) {
        unsafe free(base)
        track(-1)
    }

    @inline(__always) private static func track(_ delta: Int) {
        #if DEBUG
        liveCount.update { $0 += delta }
        #endif
    }
}
