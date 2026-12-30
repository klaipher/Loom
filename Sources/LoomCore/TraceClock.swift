public import QuartzCore

public enum LoomTraceClock {
    public static let origin = CACurrentMediaTime()
    private static let flag = loomLocked(false)

    public static var glideActive: Bool {
        get { flag.read { $0 } }
        set { flag.update { $0 = newValue } }
    }
}
