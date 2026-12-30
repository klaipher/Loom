public import CoreFoundation

// `Int32(x)` ends the process when a floating-point x is NaN, infinite or does not fit. These conversions do not: NaN gives 0,
// a value outside the type gives the nearest one the type has. Inside the range the result is the same as `Int32(x)`.

extension Int {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p63 ? .max : value <= -0x1p63 ? .min : value.isNaN ? 0 : Int(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p63 ? .max : value <= -0x1p63 ? .min : value.isNaN ? 0 : Int(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension Int64 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p63 ? .max : value <= -0x1p63 ? .min : value.isNaN ? 0 : Int64(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p63 ? .max : value <= -0x1p63 ? .min : value.isNaN ? 0 : Int64(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension Int32 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p31 ? .max : value <= -0x1p31 ? .min : value.isNaN ? 0 : Int32(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p31 ? .max : value <= -0x1p31 ? .min : value.isNaN ? 0 : Int32(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension Int16 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p15 ? .max : value <= -0x1p15 ? .min : value.isNaN ? 0 : Int16(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p15 ? .max : value <= -0x1p15 ? .min : value.isNaN ? 0 : Int16(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension Int8 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p7 ? .max : value <= -0x1p7 ? .min : value.isNaN ? 0 : Int8(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p7 ? .max : value <= -0x1p7 ? .min : value.isNaN ? 0 : Int8(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension UInt64 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p64 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt64(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p64 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt64(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension UInt32 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p32 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt32(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p32 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt32(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension UInt16 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p16 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt16(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p16 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt16(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}

extension UInt8 {
    @inlinable
    public init(saturating value: Double) {
        self = value >= 0x1p8 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt8(value)
    }

    @inlinable
    public init(saturating value: Float) {
        self = value >= 0x1p8 ? .max : value <= 0.0 ? .min : value.isNaN ? 0 : UInt8(value)
    }

    @inlinable
    public init(saturating value: CGFloat) {
        self.init(saturating: Double(value))
    }
}
