public import CoreGraphics
public import CoreText
import Foundation

// `value as? CTFont` does not compile (Swift does not look at the type of a Core Foundation object), and `value as! CTFont` accepts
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
    /// The glyph runs of the line, in visual order. Core Text puts nothing else into this array, and a checked cast of each
    /// element costs several times the enumeration itself.
    public var loomGlyphRuns: [CTRun] {
        return CTLineGetGlyphRuns(self) as! [CTRun]
    }
}
