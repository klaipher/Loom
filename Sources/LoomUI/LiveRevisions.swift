#if DEBUG
public import Foundation
import LoomSupport
public import LoomCore

// Sendable: every mutable property is behind `lock`.
public final class LoomLiveRevisions: @unchecked Sendable {
    public struct Snapshot {
        fileprivate let compiled: Data?
        fileprivate let retained: Document?
        public let revision: UInt64

        public var document: Document? {
            retained ?? compiled.flatMap { data in loomValue("decode a live revision") { try Document(data: data, limits: .bundled) } }
        }

        public var encodedByteCount: Int? { compiled?.count }
        package var hasDocument: Bool { compiled != nil || retained != nil }
    }

    public final class Subscription {
        private let cancel: () -> Void

        fileprivate init(_ cancel: @escaping () -> Void) {
            self.cancel = cancel
        }

        deinit { cancel() }
    }

    private struct State {
        var snapshots: [String: Snapshot] = [:]
        var subscribers: [String: [UUID: () -> Void]] = [:]
        var revision: UInt64 = 0
    }
    private let state = LoomLocked(State())

    public init() {}

    public func snapshot(for id: String) -> Snapshot? {
        state.withLock { $0.snapshots[id] }
    }

    package var snapshotIDs: Set<String> {
        state.withLock { Set($0.snapshots.keys) }
    }

    package var observedIDs: Set<String> {
        state.withLock { Set($0.subscribers.keys) }
    }

    public func subscribe(id: String, _ handler: @escaping () -> Void) -> Subscription {
        let token = UUID()
        state.withLock { $0.subscribers[id, default: [:]][token] = handler }
        return Subscription { [weak self] in
            guard let self else { return }
            self.state.withLock { state in
                state.subscribers[id]?[token] = nil
                if state.subscribers[id]?.isEmpty == true { state.subscribers[id] = nil }
            }
        }
    }

    public func publish(id: String, document: Document?) {
        publish(id: id, compiled: nil, retained: document)
    }

    @discardableResult
    package func publish(id: String, compiled: Data) -> Bool {
        publish(id: id, compiled: compiled, retained: nil)
    }

    @discardableResult
    private func publish(id: String, compiled: Data?, retained: Document?) -> Bool {
        let published: Bool = state.withLock { state in
            if let compiled, let current = state.snapshots[id], current.retained == nil, current.compiled == compiled { return false }
            state.revision &+= 1
            state.snapshots[id] = Snapshot(compiled: compiled, retained: retained, revision: state.revision)
            return true
        }
        guard published else { return false }
        notify(id: id)
        return true
    }

    package func notify(id: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let callbacks = self.state.withLock { $0.subscribers[id].map { Array($0.values) } ?? [] }
            for callback in callbacks { callback() }
        }
    }
}
#endif
