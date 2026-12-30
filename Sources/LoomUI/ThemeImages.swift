public import AppKit
public import LoomCore

// Sendable: mutable state is behind `state`, `visibleWaiters` behind `visibleGate`; the provider runs under `providerLock`.
public final class LoomThemeImages: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "loom.themeImages", qos: .userInitiated)
    private static let imageKeys: Set<PropKey> = [.image, .checkmark, .cancelIcon]

    private struct State {
        var landed: [String: CGImage?] = [:]
        var inFlight: [String: Bool] = [:]
        var requested: Set<String> = []
    }

    private let provider: (String) -> CGImage?
    private let providerLock = LoomLocked(())
    private let state = LoomLocked(State())
    // A condition variable: `Mutex` has no way to wait for another thread.
    private let visibleGate = NSCondition()
    private var visibleWaiters = 0

    public init(_ provider: @escaping (String) -> CGImage?) {
        self.provider = provider
    }

    public func image(_ name: String) -> CGImage? {
        let (hit, started): (CGImage??, Bool?) = state.withLock { state in
            if let hit = state.landed[name] { return (hit, nil) }
            let started = state.inFlight[name]
            if started == false { state.inFlight[name] = nil }
            return (nil, started)
        }
        if let hit { return hit }
        return whileHoldingProviderForVisible {
            switch started {
            case false?:
                return generateHoldingProvider(name, lands: true)
            case true?:
                if let hit = state.withLock({ $0.landed[name] }) { return hit }
                return generateHoldingProvider(name, lands: true)
            case nil:
                return generateHoldingProvider(name, lands: false)
            }
        }
    }

    public func prefetch(_ names: [String]) {
        guard !names.isEmpty else { return }
        let claimed = state.withLock { state in
            var claimed: [String] = []
            for name in names where state.requested.insert(name).inserted {
                if claimed.isEmpty { state.landed.removeAll() }
                state.inFlight[name] = false
                claimed.append(name)
            }
            return claimed
        }
        for name in claimed {
            LoomThemeImages.queue.async { [weak self] in self?.land(name) }
        }
    }

    var landedCount: Int {
        state.withLock { $0.landed.count }
    }

    private func land(_ name: String) {
        visibleGate.lock()
        while visibleWaiters > 0 { visibleGate.wait() }
        visibleGate.unlock()
        let claimed = state.withLock { state in
            guard state.inFlight[name] == false else { return false }
            state.inFlight[name] = true
            return true
        }
        guard claimed else { return }
        providerLock.withLock { _ in
            guard state.withLock({ $0.landed[name] == nil }) else { return }
            _ = generateHoldingProvider(name, lands: true)
        }
    }

    func waitForVisibleWaiter(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        return visibleGate.withLock {
            while visibleWaiters == 0 {
                if !visibleGate.wait(until: deadline) { return false }
            }
            return true
        }
    }

    private func whileHoldingProviderForVisible<Result>(_ body: () -> Result) -> Result {
        visibleGate.withLock {
            visibleWaiters += 1
            visibleGate.broadcast()
        }
        return providerLock.withLock { _ in
            visibleGate.withLock {
                visibleWaiters -= 1
                if visibleWaiters == 0 { visibleGate.broadcast() }
            }
            return body()
        }
    }

    private func generateHoldingProvider(_ name: String, lands: Bool) -> CGImage? {
        let image = provider(name)
        if lands {
            state.withLock { state in
                state.inFlight[name] = nil
                state.landed[name] = .some(image)
            }
        }
        return image
    }

    public static func names(in document: Document) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for node in document.nodes {
            for prop in node.props where imageKeys.contains(prop.key) {
                guard case let .constant(.string(name)) = prop.value, !name.isEmpty, seen.insert(name).inserted else { continue }
                names.append(name)
            }
        }
        return names
    }
}
