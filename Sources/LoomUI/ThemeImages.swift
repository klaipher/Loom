import AppKit
import LoomCore

// Mutable state is behind `stateLock`; the provider runs under `providerLock`.
@safe public final class LoomThemeImages: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "loom.themeImages", qos: .userInitiated)
    private static let imageKeys: Set<PropKey> = [.image, .checkmark, .cancelIcon]

    private let provider: (String) -> CGImage?
    private let providerLock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private let stateLock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var landed: [String: CGImage?] = [:]
    private var inFlight: [String: Bool] = [:]
    private var requested: Set<String> = []
    private let visibleGate = NSCondition()
    private var visibleWaiters = 0

    public init(_ provider: @escaping (String) -> CGImage?) {
        self.provider = provider
        unsafe providerLock.initialize(to: os_unfair_lock())
        unsafe stateLock.initialize(to: os_unfair_lock())
    }

    deinit {
        unsafe providerLock.deinitialize(count: 1)
        unsafe providerLock.deallocate()
        unsafe stateLock.deinitialize(count: 1)
        unsafe stateLock.deallocate()
    }

    public func image(_ name: String) -> CGImage? {
        unsafe os_unfair_lock_lock(stateLock)
        if let hit = landed[name] {
            unsafe os_unfair_lock_unlock(stateLock)
            return hit
        }
        let started = inFlight[name]
        if started == false {
            inFlight[name] = nil
        }
        unsafe os_unfair_lock_unlock(stateLock)
        switch started {
        case false?:
            lockProviderForVisible()
            return generateLocked(name, lands: true)
        case true?:
            lockProviderForVisible()
            unsafe os_unfair_lock_lock(stateLock)
            let hit = landed[name]
            unsafe os_unfair_lock_unlock(stateLock)
            if let hit {
                unsafe os_unfair_lock_unlock(providerLock)
                return hit
            }
            return generateLocked(name, lands: true)
        case nil:
            lockProviderForVisible()
            return generateLocked(name, lands: false)
        }
    }

    public func prefetch(_ names: [String]) {
        guard !names.isEmpty else { return }
        var claimed: [String] = []
        unsafe os_unfair_lock_lock(stateLock)
        for name in names where requested.insert(name).inserted {
            if claimed.isEmpty { landed.removeAll() }
            inFlight[name] = false
            claimed.append(name)
        }
        unsafe os_unfair_lock_unlock(stateLock)
        for name in claimed {
            LoomThemeImages.queue.async { [weak self] in self?.land(name) }
        }
    }

    var landedCount: Int {
        unsafe os_unfair_lock_lock(stateLock)
        defer { unsafe os_unfair_lock_unlock(stateLock) }
        return landed.count
    }

    private func land(_ name: String) {
        visibleGate.lock()
        while visibleWaiters > 0 { visibleGate.wait() }
        visibleGate.unlock()
        unsafe os_unfair_lock_lock(stateLock)
        guard inFlight[name] == false else {
            unsafe os_unfair_lock_unlock(stateLock)
            return
        }
        inFlight[name] = true
        unsafe os_unfair_lock_unlock(stateLock)
        unsafe os_unfair_lock_lock(providerLock)
        unsafe os_unfair_lock_lock(stateLock)
        let done = landed[name] != nil
        unsafe os_unfair_lock_unlock(stateLock)
        if done {
            unsafe os_unfair_lock_unlock(providerLock)
            return
        }
        _ = generateLocked(name, lands: true)
    }

    func waitForVisibleWaiter(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        visibleGate.lock()
        defer { visibleGate.unlock() }
        while visibleWaiters == 0 {
            if !visibleGate.wait(until: deadline) { return false }
        }
        return true
    }

    private func lockProviderForVisible() {
        visibleGate.lock()
        visibleWaiters += 1
        visibleGate.broadcast()
        visibleGate.unlock()
        unsafe os_unfair_lock_lock(providerLock)
        visibleGate.lock()
        visibleWaiters -= 1
        if visibleWaiters == 0 { visibleGate.broadcast() }
        visibleGate.unlock()
    }

    private func generateLocked(_ name: String, lands: Bool) -> CGImage? {
        let image = provider(name)
        if lands {
            unsafe os_unfair_lock_lock(stateLock)
            inFlight[name] = nil
            landed[name] = .some(image)
            unsafe os_unfair_lock_unlock(stateLock)
        }
        unsafe os_unfair_lock_unlock(providerLock)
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
