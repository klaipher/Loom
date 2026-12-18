import Dispatch
import Synchronization

package protocol LoomLockedState<State>: Sendable {
    associatedtype State: Sendable

    func read<Result: Sendable>(_ body: (State) -> Result) -> Result
    func update<Result: Sendable>(_ body: (inout State) throws -> Result) rethrows -> Result
}

package func loomLocked<State: Sendable>(_ initial: State) -> any LoomLockedState<State> {
    if #available(macOS 15, *) {
        return MutexState(initial)
    }
    return QueueState(initial)
}

@available(macOS 15, *)
private final class MutexState<State: Sendable>: LoomLockedState {
    private let mutex: Mutex<State>

    init(_ initial: State) {
        mutex = Mutex(initial)
    }

    func read<Result: Sendable>(_ body: (State) -> Result) -> Result {
        mutex.withLock { body($0) }
    }

    func update<Result: Sendable>(_ body: (inout State) throws -> Result) rethrows -> Result {
        try mutex.withLock { try body(&$0) }
    }
}

final class QueueState<State: Sendable>: LoomLockedState {
    private let queue = DispatchQueue(label: "loom.state")
    private let key = DispatchSpecificKey<State>()

    init(_ initial: State) {
        queue.setSpecific(key: key, value: initial)
    }

    private var state: State {
        guard let value = queue.getSpecific(key: key) else { preconditionFailure() }
        return value
    }

    func read<Result: Sendable>(_ body: (State) -> Result) -> Result {
        queue.sync { body(state) }
    }

    func update<Result: Sendable>(_ body: (inout State) throws -> Result) rethrows -> Result {
        try queue.sync {
            var value = state
            defer { queue.setSpecific(key: key, value: value) }
            return try body(&value)
        }
    }
}
