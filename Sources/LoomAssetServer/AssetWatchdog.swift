import Foundation
import Synchronization

final class LoomAssetWatchdog: Sendable {
    private struct State {
        var active: [Int: DispatchTime] = [:]
        var nextID = 0
        var armed: DispatchTime?
    }

    private let state = Mutex(State())
    private let timer: any DispatchSourceTimer
    private let terminate: @Sendable () -> Void

    init(queue: DispatchQueue, terminate: @escaping @Sendable () -> Void) {
        self.terminate = terminate
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.fire() }
        timer.resume()
    }

    deinit { timer.cancel() }

    var pending: Int { state.withLock { $0.active.count } }

    func begin(until deadline: DispatchTime) -> Int {
        state.withLock { state in
            let id = state.nextID
            state.nextID &+= 1
            state.active[id] = deadline
            if state.armed.map({ deadline < $0 }) ?? true {
                state.armed = deadline
                timer.schedule(deadline: deadline)
            }
            return id
        }
    }

    func end(_ id: Int) {
        state.withLock { _ = $0.active.removeValue(forKey: id) }
    }

    private func fire() {
        let expired = state.withLock { state in
            let now = DispatchTime.now()
            guard !state.active.values.contains(where: { $0 <= now }) else { return true }
            state.armed = state.active.values.min()
            if let armed = state.armed { timer.schedule(deadline: armed) }
            return false
        }
        if expired { terminate() }
    }
}
