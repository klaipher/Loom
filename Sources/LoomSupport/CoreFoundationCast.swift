public import CoreGraphics
public import CoreText
import Foundation

// `value as? CTRun` does not compile (Swift does not look at the type of a Core Foundation object), and `value as! CTRun` accepts
// any object or ends the process. These functions compare the type identifier and give nil for another type; after that check
// the cast through a generic parameter succeeds.

private func cast<T: AnyObject>(_ value: Any?, _ id: CFTypeID, _ type: T.Type) -> T? {
    guard let value else {
        return nil
    }
    let object = value as AnyObject
    guard CFGetTypeID(object) == id else {
        return nil
    }
    return object as? T
}

public func cfCast(_ value: Any?, to type: CTRun.Type) -> CTRun? {
    return cast(value, CTRunGetTypeID(), type)
}

public func cfCast(_ value: Any?, to type: CTFont.Type) -> CTFont? {
    return cast(value, CTFontGetTypeID(), type)
}

public func cfCast(_ value: Any?, to type: CGImage.Type) -> CGImage? {
    return cast(value, CGImage.typeID, type)
}

public func cfCast(_ value: Any?, to type: CGColor.Type) -> CGColor? {
    return cast(value, CGColor.typeID, type)
}

public func cfCast(_ value: Any?, to type: CGPath.Type) -> CGPath? {
    return cast(value, CGPath.typeID, type)
}

extension CTLine {
    /// The glyph runs of the line, in visual order.
    public var loomGlyphRuns: [CTRun] {
        return (CTLineGetGlyphRuns(self) as [AnyObject]).compactMap { cfCast($0, to: CTRun.self) }
    }
}
