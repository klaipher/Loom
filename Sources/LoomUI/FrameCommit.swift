import AppKit

enum LoomFrameCommit {
    private static let deliveriesState = LoomMainState<[() -> Void]>([])
    private static var deliveries: [() -> Void] {
        get { deliveriesState.value }
        _modify { yield &deliveriesState.value }
    }
    private static let hostWorkState = LoomMainState<[() -> Void]>([])
    private static var hostWork: [() -> Void] {
        get { hostWorkState.value }
        _modify { yield &hostWorkState.value }
    }
    private static let refreshesShadersState = LoomMainState<Bool>(false)
    private static var refreshesShaders: Bool {
        get { refreshesShadersState.value }
        _modify { yield &refreshesShadersState.value }
    }
    private static let frameWorkState = LoomMainState<[() -> Void]>([])
    private static var frameWork: [() -> Void] {
        get { frameWorkState.value }
        _modify { yield &frameWorkState.value }
    }
    private static let framesState = LoomMainState<Int>(0)
    private static var frames: Int {
        get { framesState.value }
        _modify { yield &framesState.value }
    }
    private static let drainScheduledState = LoomMainState<Bool>(false)
    private static var drainScheduled: Bool {
        get { drainScheduledState.value }
        _modify { yield &drainScheduledState.value }
    }
    private static let steppedSinceTickState = LoomMainState<Bool>(false)
    private static var steppedSinceTick: Bool {
        get { steppedSinceTickState.value }
        _modify { yield &steppedSinceTickState.value }
    }
    private static let depthState = LoomMainState<Int>(0)
    private static var depth: Int {
        get { depthState.value }
        _modify { yield &depthState.value }
    }

    static var defers: Bool { frames > 0 }
    static var hasPending: Bool { !deliveries.isEmpty || !frameWork.isEmpty || !hostWork.isEmpty }
    static var queuesHostWork: Bool { Thread.isMainThread && ((frames > 0 && depth == 0) || !hostWork.isEmpty) }

    static func beginFrames() {
        frames += 1
    }

    static func endFrames() {
        frames -= 1
        if frames == 0 { LoomRetiredContents.releaseLater() }
        guard frames == 0, hasPending, !drainScheduled else { return }
        drainScheduled = true
        DispatchQueue.main.async {
            drainScheduled = false
            guard frames == 0 else { return }
            drainOwnTransaction()
        }
    }

    static func deliver(refreshingShaders: Bool = false, _ action: @escaping () -> Void) {
        if frames > 0 {
            deliveries.append(action)
            if refreshingShaders { refreshesShaders = true }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        action()
        CATransaction.commit()
        if refreshingShaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }

    static func perform(_ action: @escaping () -> Void) {
        guard queuesHostWork else {
            action()
            return
        }
        hostWork.append(action)
    }

    static func deferWork(_ work: @escaping () -> Void) -> Bool {
        guard frames > 0 else { return false }
        frameWork.append(work)
        return true
    }

    static func frame(bracket: Bool = false, drains: Bool = true, _ step: () -> Void) {
        guard depth == 0, drains else {
            depth += 1
            step()
            depth -= 1
            return
        }
        LoomRetiredContents.release()
        steppedSinceTick = true
        depth += 1
        defer { depth -= 1 }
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
        defer { steppedSinceTick = false }
        if active || (!steppedSinceTick && hasPending) {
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
        if !frameWork.isEmpty {
            var work: [() -> Void] = []
            swap(&work, &frameWork)
            for w in work { w() }
        }
        if !hostWork.isEmpty {
            var work: [() -> Void] = []
            swap(&work, &hostWork)
            for w in work { w() }
        }
        guard !deliveries.isEmpty else { return }
        var taken: [() -> Void] = []
        swap(&taken, &deliveries)
        let shaders = refreshesShaders
        refreshesShaders = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for a in taken { a() }
        CATransaction.commit()
        if shaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }
}

enum LoomRetiredContents {
    private static let retiredState = LoomMainState<[Any]>([])
    private static var retired: [Any] {
        get { retiredState.value }
        _modify { yield &retiredState.value }
    }
    private static let hopScheduledState = LoomMainState<Bool>(false)
    private static var hopScheduled: Bool {
        get { hopScheduledState.value }
        _modify { yield &hopScheduledState.value }
    }
    private static let queue = DispatchQueue(label: "loom.retired-contents", qos: .userInteractive)

    static func retire(_ layer: CALayer) {
        guard LoomFrameCommit.defers, let old = layer.contents else { return }
        retired.append(old)
    }

    static func releaseLater() {
        guard !retired.isEmpty, !hopScheduled else { return }
        hopScheduled = true
        DispatchQueue.main.async {
            hopScheduled = false
            release()
        }
    }

    static func release() {
        guard !retired.isEmpty else { return }
        var taken: [Any] = []
        swap(&taken, &retired)
        let old = LoomHandover(taken)
        queue.async { withExtendedLifetime(old) {} }
    }
}

extension LoomView {
    public static func beginFrameBatching() { LoomFrameCommit.beginFrames() }

    public static func endFrameBatching() { LoomFrameCommit.endFrames() }

    public static func performOnScrollFrame(_ action: @escaping () -> Void) { LoomFrameCommit.perform(action) }
}
