import AppKit

@MainActor
final class LoomMainCallback: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func run() {
        action()
    }

    @objc func invoke(_ sender: Any) {
        run()
    }

    static func after(_ interval: TimeInterval, action: @escaping @MainActor () -> Void) -> Timer {
        Timer.scheduledTimer(timeInterval: interval, target: LoomMainCallback(action), selector: #selector(invoke(_:)), userInfo: nil, repeats: false)
    }

    static func observing(_ name: Notification.Name, object: NSWindow?, action: @escaping @MainActor () -> Void) -> LoomMainCallback {
        let callback = LoomMainCallback(action)
        NotificationCenter.default.addObserver(callback, selector: #selector(invoke(_:)), name: name, object: object)
        return callback
    }
}
