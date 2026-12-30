import AppKit
import os

/// Layers and the renderer only run on the main thread, but CALayer has no actor to say so. This is where such
/// code hands work to the main queue (or hands a value it owns to another queue).
// Sendable: the sender hands the value over and leaves it to the receiving queue.
struct LoomHandover<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// A weak reference carried through another queue and used again only on the main one.
// Sendable: the reference is only read on the main queue.
struct LoomWeakHandover<Value: AnyObject>: @unchecked Sendable {
    weak var value: Value?
    init(_ value: Value) { self.value = value }
}

/// Shared state of the layers and the renderer: main thread only, and debug builds check that at every use.
// Sendable: main thread only; debug builds check it at every use.
final class LoomMainState<Value>: @unchecked Sendable {
    private var stored: Value
    init(_ value: Value) { stored = value }

    var value: Value {
        @inline(__always) get {
            assert(Thread.isMainThread, "state of the layers used off the main thread")
            return stored
        }
        @inline(__always) _modify {
            assert(Thread.isMainThread, "state of the layers used off the main thread")
            yield &stored
        }
    }
}

@inline(__always)
func loomOnMainLater(_ body: @escaping () -> Void) {
    let body = LoomHandover(body)
    DispatchQueue.main.async { body.value() }
}

@inline(__always)
func loomOnMainLater(after delay: Double, _ body: @escaping () -> Void) {
    let body = LoomHandover(body)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { body.value() }
}

private let loomMainLog = Logger(subsystem: "Loom", category: "main thread")

/// `MainActor.assumeIsolated` that ends only a debug build: off the main thread a release build logs a fault and runs the
/// closure where it is, as this code did before it was annotated.
@inline(__always)
private func loomOnAssumedMain<T>(_ body: @escaping @MainActor () -> T) -> T {
    if !Thread.isMainThread { loomReportOffMain() }
    // The cast the standard library does: the isolation is not part of the calling convention.
    return unsafe unsafeBitCast(body, to: (() -> T).self)()
}

@inline(never)
private func loomReportOffMain() {
    assertionFailure("main-actor code ran off the main thread")
    loomMainLog.fault("main-actor code ran off the main thread")
}

/// For code that only runs on the main thread while its declaration cannot say so: AppKit's nonisolated
/// accessibility overrides, and layers that LoomView updates. Stops a debug build off the main thread.
@inline(__always)
func loomAssumeMain<T>(_ body: @MainActor () -> T) -> T {
    withoutActuallyEscaping(body) { loomOnAssumedMain($0) }
}

/// The same for a main-actor object's nonisolated entry point: the object is handed to the closure.
@inline(__always)
func loomAssumeMain<Owner: AnyObject, T>(_ owner: Owner, _ body: @MainActor (Owner) -> T) -> T {
    let owner = LoomHandover(owner)
    return withoutActuallyEscaping(body) { body in
        let body = LoomHandover(body)
        return loomOnAssumedMain { body.value(owner.value) }
    }
}

extension LoomView {
    /// What LoomView's layers report while it updates them (main thread).
    nonisolated func layerChangedRenderedText() { loomAssumeMain(self) { $0.invalidateRenderedText() } }
    nonisolated func layerChangedTextVisibility() { loomAssumeMain(self) { $0.textVisibilityGeneration &+= 1 } }
    nonisolated func layerRearmsImageRelease() { loomAssumeMain(self) { $0.rearmImageRelease() } }

    /// `loomFrames` for a layer that LoomView is updating (main thread).
    nonisolated func loomLayerFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let tick = LoomHandover(tick)
        return loomOnAssumedMain { self.loomFrames(maxFps: maxFps, tick.value) }
    }
}
