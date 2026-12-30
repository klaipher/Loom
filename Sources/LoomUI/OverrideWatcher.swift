public import Foundation
public import LoomCore

public final class LoomOverrideCompileCache {
    private struct Entry {
        let source: Data
        let prelude: String?
        let trust: LoomTrust
        let refusesSensitive: Bool
        let result: Result<Document, any Error>
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var locks: [String: LoomLocked<Void>] = [:]
        var compileCount = 0
    }
    private let state = LoomLocked(State())

    public init() {}

    public var compiles: Int { state.withLock { $0.compileCount } }

    public func document(id: String, source: Data, prelude: String?, trust: LoomTrust, refusesSensitive: Bool = false, compile: () throws -> Document) throws -> Document {
        let idLock = state.withLock { state in
            let idLock = state.locks[id] ?? LoomLocked(())
            state.locks[id] = idLock
            return idLock
        }
        return try idLock.withLock { _ throws -> Document in
            let hit = state.withLock { $0.entries[id] }
            if let hit, hit.trust == trust, hit.refusesSensitive == refusesSensitive, hit.prelude == prelude, hit.source == source {
                return try hit.result.get()
            }
            let result = Result { try compile() }
            state.withLock { state in
                state.compileCount += 1
                if case .failure(let failure as LoomCompilation.Failure) = result, failure.transient {
                    state.entries[id] = nil
                } else {
                    state.entries[id] = Entry(source: source, prelude: prelude, trust: trust, refusesSensitive: refusesSensitive, result: result)
                }
            }
            return try result.get()
        }
    }
}

// Mutable state is behind `lock` or confined to `queue`.
public final class LoomOverrideWatcher: @unchecked Sendable {
    public final class Subscription {
        fileprivate weak var watcher: LoomOverrideWatcher?
        fileprivate let id: String
        fileprivate let handler: () -> Void

        fileprivate init(watcher: LoomOverrideWatcher, id: String, handler: @escaping () -> Void) {
            self.watcher = watcher
            self.id = id
            self.handler = handler
        }

        deinit { watcher?.remove(self) }
    }

    private static let registry = LoomLocked([String: LoomOverrideWatcher]())

    public static func shared(_ directory: URL) -> LoomOverrideWatcher {
        registry.withLock { registry in
            let key = directory.standardizedFileURL.path
            if let watcher = registry[key] { return watcher }
            let watcher = LoomOverrideWatcher(directory: directory)
            registry[key] = watcher
            return watcher
        }
    }

    public static func isTemplate(_ name: String) -> Bool {
        name.hasSuffix(".default.loom") || name.hasSuffix(".default.loom.sig")
    }

    public static func screenId(ofFile name: String) -> String? {
        guard !name.hasPrefix("."), !isTemplate(name) else { return nil }
        var base = name
        if base.hasSuffix(".sig") { base.removeLast(4) }
        let record = ".loom." + LoomOverrideRecord.fileExtension
        if base.hasSuffix(record) { base.removeLast(record.count - ".loom".count) }
        for ext in [".loom", ".loomb"] where base.hasSuffix(ext) {
            return String(base.dropLast(ext.count))
        }
        return nil
    }

    public let directory: URL
    public let cache = LoomOverrideCompileCache()
    public let userPrelude = LoomUserPrelude()
    public var coalescing: TimeInterval = 0.15

    private let queue = DispatchQueue(label: "loom.overrides", qos: .utility)
    private let subscriptions = LoomLocked([ObjectIdentifier: (id: String, handler: () -> Void)]())
    private let started = LoomLocked(false)
    private var source: any DispatchSourceFileSystemObject?
    private var fileSources: [String: (inode: UInt64, source: any DispatchSourceFileSystemObject)] = [:]
    private var pending: DispatchWorkItem?
    private var snapshot: [String: Data] = [:]
    private var warm: (@Sendable (String) -> Void)?
    private var scanCount = 0

    init(directory: URL) {
        self.directory = directory
        userPrelude.deliver = { [weak self] ids in self?.notify(ids) }
        userPrelude.subscribedIDs = { [weak self] in self?.subscribedIDs ?? [] }
    }

    public var scans: Int {
        queue.sync { scanCount }
    }

    public func start(warm: @escaping @Sendable (String) -> Void) {
        let first = started.withLock { started in
            defer { started = true }
            return !started
        }
        guard first else { return }
        queue.async { [self] in
            self.warm = warm
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fd = unsafe open(directory.path, O_EVTONLY)
            guard fd >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend, .attrib], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(fd) }
            self.source = source
            source.resume()
            let changed = scan()
            for id in changed where id != "components" { warm(id) }
            deliver(changed)
        }
    }

    func stop() {
        LoomOverrideWatcher.registry.withLock { $0[directory.standardizedFileURL.path] = nil }
        queue.sync {
            pending?.cancel()
            pending = nil
            source?.cancel()
            source = nil
            for (_, file) in fileSources { file.source.cancel() }
            fileSources = [:]
        }
    }

    public func subscribe(id: String, _ handler: @escaping () -> Void) -> Subscription {
        let subscription = Subscription(watcher: self, id: id, handler: handler)
        subscriptions.withLock { $0[ObjectIdentifier(subscription)] = (id, handler) }
        return subscription
    }

    public var subscriberCount: Int {
        subscriptions.withLock { $0.count }
    }

    public var subscribedIDs: Set<String> {
        subscriptions.withLock { Set($0.values.map { $0.id }) }
    }

    public func notify(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        queue.async { [self] in
            let subscribed = subscribedIDs
            let dependents = LoomScreenResolver.moduleDependents(ids, among: subscribed.subtracting(ids))
            let targets = subscriptions.withLock { $0.values.filter { ids.contains($0.id) || dependents.contains($0.id) } }
            for target in targets { target.handler() }
        }
    }

    fileprivate func remove(_ subscription: Subscription) {
        subscriptions.withLock { $0[ObjectIdentifier(subscription)] = nil }
    }

    public func flush() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            pending?.cancel()
            pending = nil
            deliver(scan())
            done.signal()
        }
        done.wait()
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.deliver(self.scan())
        }
        pending = work
        queue.asyncAfter(deadline: .now() + coalescing, execute: work)
    }

    private func scan() -> Set<String> {
        scanCount += 1
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var next: [String: Data] = [:]
        for name in names where LoomOverrideWatcher.screenId(ofFile: name) != nil {
            if let data = FileManager.default.contents(atPath: directory.appendingPathComponent(name).path) {
                next[name] = data
            }
        }
        var changed = Set<String>()
        for name in Set(next.keys).union(snapshot.keys) where next[name] != snapshot[name] {
            if let id = LoomOverrideWatcher.screenId(ofFile: name) { changed.insert(id) }
        }
        snapshot = next
        if source != nil { watchFiles(Set(next.keys)) }
        return changed
    }

    private func watchFiles(_ names: Set<String>) {
        for (name, file) in fileSources where !names.contains(name) {
            file.source.cancel()
            fileSources[name] = nil
        }
        for name in names {
            let path = directory.appendingPathComponent(name).path
            var info = stat()
            guard unsafe stat(path, &info) == 0 else { continue }
            let inode = UInt64(truncatingIfNeeded: info.st_ino)
            if let file = fileSources[name] {
                if file.inode == inode { continue }
                file.source.cancel()
                fileSources[name] = nil
            }
            let fd = unsafe open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(fd) }
            fileSources[name] = (inode, source)
            source.resume()
        }
    }

    private func deliver(_ changed: Set<String>) {
        guard !changed.isEmpty else { return }
        if changed.contains("components") { userPrelude.componentsChanged() }
        let subscribed = subscribedIDs
        let dependents = LoomScreenResolver.moduleDependents(changed, among: subscribed.subtracting(changed))
        let all = changed.contains("components")
        let targets = subscriptions.withLock { $0.values.filter { all || changed.contains($0.id) || dependents.contains($0.id) } }
        if let warm {
            let ids = Set(targets.map { $0.id })
            for id in ids { warm(id) }
        }
        for target in targets { target.handler() }
    }
}
