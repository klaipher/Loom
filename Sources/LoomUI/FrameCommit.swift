import AppKit

enum LoomFrameCommit {
    nonisolated(unsafe) private static var deliveries: [() -> Void] = []
    nonisolated(unsafe) private static var hostWork: [() -> Void] = []
    nonisolated(unsafe) private static var refreshesShaders = false
    nonisolated(unsafe) private static var frameWork: [() -> Void] = []
    nonisolated(unsafe) private static var frames = 0
    nonisolated(unsafe) private static var drainScheduled = false
    nonisolated(unsafe) private static var steppedSinceTick = false
    nonisolated(unsafe) private static var depth = 0

    static var defers: Bool { unsafe frames > 0 }
    static var hasPending: Bool { unsafe !deliveries.isEmpty || !frameWork.isEmpty || !hostWork.isEmpty }
    static var queuesHostWork: Bool { unsafe Thread.isMainThread && ((frames > 0 && depth == 0) || !hostWork.isEmpty) }

    static func beginFrames() {
        unsafe frames += 1
    }

    static func endFrames() {
        unsafe frames -= 1
        if unsafe frames == 0 { LoomRetiredContents.releaseLater() }
        guard unsafe frames == 0, hasPending, unsafe !drainScheduled else { return }
        unsafe drainScheduled = true
        DispatchQueue.main.async {
            unsafe drainScheduled = false
            guard unsafe frames == 0 else { return }
            drainOwnTransaction()
        }
    }

    static func deliver(refreshingShaders: Bool = false, _ action: @escaping () -> Void) {
        if unsafe frames > 0 {
            unsafe deliveries.append(action)
            if refreshingShaders { unsafe refreshesShaders = true }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        action()
        CATransaction.commit()
        if refreshingShaders, unsafe LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }

    static func perform(_ action: @escaping () -> Void) {
        guard queuesHostWork else {
            action()
            return
        }
        unsafe hostWork.append(action)
    }

    static func deferWork(_ work: @escaping () -> Void) -> Bool {
        guard unsafe frames > 0 else { return false }
        unsafe frameWork.append(work)
        return true
    }

    static func frame(bracket: Bool = false, drains: Bool = true, _ step: () -> Void) {
        guard unsafe depth == 0, drains else {
            unsafe depth += 1
            step()
            unsafe depth -= 1
            return
        }
        LoomRetiredContents.release()
        unsafe steppedSinceTick = true
        unsafe depth += 1
        defer { unsafe depth -= 1 }
        guard bracket || hasPending else {
            step()
            return
        }
        CATransaction.begin()
        drain()
        step()
        CATransaction.commit()
    }

    static func tick(active: Bool, _ step: () -> Void) {
        defer { unsafe steppedSinceTick = false }
        if unsafe active || (!steppedSinceTick && hasPending) {
            frame(bracket: true, step)
        } else {
            step()
        }
    }

    private static func drainOwnTransaction() {
        guard hasPending else { return }
        CATransaction.begin()
        drain()
        CATransaction.commit()
    }

    private static func drain() {
        if unsafe !frameWork.isEmpty {
            var work: [() -> Void] = []
            unsafe swap(&work, &frameWork)
            for w in work { w() }
        }
        if unsafe !hostWork.isEmpty {
            var work: [() -> Void] = []
            unsafe swap(&work, &hostWork)
            for w in work { w() }
        }
        guard unsafe !deliveries.isEmpty else { return }
        var taken: [() -> Void] = []
        unsafe swap(&taken, &deliveries)
        let shaders = unsafe refreshesShaders
        unsafe refreshesShaders = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for a in taken { a() }
        CATransaction.commit()
        if shaders, unsafe LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }
}

enum LoomRetiredContents {
    nonisolated(unsafe) private static var retired: [Any] = []
    nonisolated(unsafe) private static var hopScheduled = false
    private static let queue = DispatchQueue(label: "loom.retired-contents", qos: .userInteractive)

    static func retire(_ layer: CALayer) {
        guard LoomFrameCommit.defers, let old = layer.contents else { return }
        unsafe retired.append(old)
    }

    static func releaseLater() {
        guard unsafe !retired.isEmpty, unsafe !hopScheduled else { return }
        unsafe hopScheduled = true
        DispatchQueue.main.async {
            unsafe hopScheduled = false
            release()
        }
    }

    static func release() {
        guard unsafe !retired.isEmpty else { return }
        var taken: [Any] = []
        unsafe swap(&taken, &retired)
        let old = LoomHandover(taken)
        queue.async { withExtendedLifetime(old) {} }
    }
}

extension LoomView {
    public static func beginFrameBatching() { LoomFrameCommit.beginFrames() }

    public static func endFrameBatching() { LoomFrameCommit.endFrames() }

    public static func performOnScrollFrame(_ action: @escaping () -> Void) { LoomFrameCommit.perform(action) }
}
