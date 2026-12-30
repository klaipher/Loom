import Synchronization

/// State that only exists inside its Mutex: there is no way to reach it without holding the lock. The values need
/// not be Sendable (layouts, fonts, closures); they leave the lock as references the owner already shares.
// Sendable: `state` is reached only while `mutex` is held.
final class LoomLocked<State>: @unchecked Sendable {
    private let mutex = Mutex<Void>(())
    private var state: State

    init(_ state: State) { self.state = state }

    @inline(__always)
    func withLock<Result, Failure: Error>(_ body: (inout State) throws(Failure) -> Result) throws(Failure) -> Result {
        try mutex.withLock { (_) throws(Failure) -> LoomHandover<Result> in LoomHandover(try body(&state)) }.value
    }
}
