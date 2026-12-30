public import Foundation
public import LoomCore
import LoomSupport

// Mutable state is behind `lock`; the public settings are set by the owner before use.
// Sendable: mutable state is behind `lock`; the owner sets the public settings before use.
public final class LoomUserPrelude: @unchecked Sendable {
    // Its closures are called from the prelude queue and the compile workers.
    // Sendable: immutable; a host gives closures that are safe on the prelude queue and the compile workers.
    public struct Screen: @unchecked Sendable {
        public let id: String
        public let servedKey: String
        public let sourceID: String?
        public let modules: LoomModuleResolver?
        public let source: () -> Data?

        public init(id: String, servedKey: String = "", sourceID: String? = nil, modules: LoomModuleResolver? = nil, source: @escaping () -> Data?) {
            self.id = id
            self.servedKey = servedKey
            self.sourceID = sourceID
            self.modules = modules
            self.source = source
        }
    }

    public enum Status: Equatable {
        case inactive
        case waiting(String)
        case applied
        case fallback(String)
    }

    public struct Summary: Equatable {
        public let screens: Int
        public let compiled: Int
        public let cached: Int
        public let failed: Int
        public let skipped: Int
        public let seconds: Double
    }

    public static let waitingReason = "the user prelude hasn't compiled this screen yet"
    public static let changedReason = "the screen changed, so it is compiling again with the user prelude"
    public static let sourcesUnavailableReason = "the screen sources aren't available yet"
    public static let noSourceReason = "this screen has no source to compile"
    public static let missingReason = "the compiled copy is missing or was changed, so it is compiling again"
    public static let cacheExtension = "loomc"
    static let cacheVersion = 1
    static let maxCacheBytes = 16 << 20
    static let maxRetries = 3
    static let decodedCount = 4
    static let decodedBytes = 1 << 20
    static let workerStackSize = 16 << 20

    private enum Compiled: Equatable {
        case memory(Data)
        case file(URL)
        case failure(String)
    }

    private struct Entry: Equatable {
        let servedKey: String
        let key: String
        let compiled: Compiled
    }

    // Sendable: the closures are the host's, called from the prelude queue and the compile workers.
    private struct Host: @unchecked Sendable {
        let resolver: LoomScreenResolver
        let abi: () -> String
        let cacheDirectory: () -> URL?
        let servedKey: (String) -> String
        let screens: (@escaping ([Screen]?) -> Void) -> Void
    }

    private enum Outcome {
        case compiled
        case cached
        case failed
        case skipped
        case transient(String)
        case stale
    }

    private final class Decoded {
        let document: Document
        init(_ document: Document) { self.document = document }
    }

    private final class ModuleRecorder {
        private let hashes = LoomLocked([String: String]())

        func wrap(_ base: LoomModuleResolver?) -> LoomModuleResolver? {
            guard let base else { return nil }
            return { path, importer in
                let module = try base(path, importer)
                self.record(module)
                return module
            }
        }

        private func record(_ module: LoomModuleSource) {
            let hash = LoomOverrideRecord.sha256(module.text)
            hashes.withLock { $0[module.id] = hash }
        }

        var recorded: [String: String] { hashes.withLock { $0 } }
    }

    private final class WorkList: Sendable {
        private let rest: LoomLocked<(screens: [Screen], index: Int)>

        init(_ screens: [Screen]) {
            rest = LoomLocked((screens, 0))
        }

        func next() -> Screen? {
            rest.withLock { rest in
                guard rest.index < rest.screens.count else { return nil }
                rest.index += 1
                return rest.screens[rest.index - 1]
            }
        }
    }

    private final class Tally: Sendable {
        struct Counts {
            var compiled = 0
            var cached = 0
            var failed = 0
            var skipped = 0
            var transient: Set<String> = []
        }

        private let counts = LoomLocked(Counts())
        var total: Counts { counts.withLock { $0 } }

        func add(_ outcome: Outcome) {
            counts.withLock { counts in
                switch outcome {
                case .compiled: counts.compiled += 1
                case .cached: counts.cached += 1
                case .failed: counts.failed += 1
                case .skipped: counts.skipped += 1
                case let .transient(id): counts.transient.insert(id)
                case .stale: break
                }
            }
        }
    }

    public var maxConcurrent = 2
    public var retryDelay: TimeInterval = 10
    public var onWarm: ((Summary) -> Void)?
    var deliver: ((Set<String>) -> Void)?
    var subscribedIDs: (() -> Set<String>)?

    private struct State {
        var host: Host?
        var components: URL?
        var preludeKey: String?
        var sourcesUnavailable = false
        var generation = 0
        var entries: [String: Entry] = [:]
        var ineligible: Set<String> = []
        var rewarming: Set<String> = []
        var retries = 0
        var compileCount = 0
        var sourceRequestCount = 0
        var pending = 0
        var cacheSigner: LoomOverrideSigner?
        var environment: (abi: String, cacheDirectory: URL?)?
    }
    private let state = LoomLocked(State())
    private let queue = DispatchQueue(label: "loom.user-prelude", qos: .utility)
    private let decoded = NSCache<NSString, Decoded>()
    private let sessionSigner: LoomOverrideSigner

    public init() {
        decoded.countLimit = Self.decodedCount
        decoded.totalCostLimit = Self.decodedBytes
        let key = Data((0..<LoomOverrideSigner.keyLength).map { _ in UInt8.random(in: 0...255) })
        sessionSigner = LoomOverrideSigner { key }
    }

    private func locked<T>(_ body: (inout State) -> T) -> T {
        state.withLock(body)
    }

    public var compiles: Int { locked { state in state.compileCount } }

    public var sourceRequests: Int { locked { state in state.sourceRequestCount } }

    public var isActive: Bool { locked { state in state.components != nil } }

    public var isInstalled: Bool { locked { state in state.host != nil } }

    var retainedScreens: Int {
        locked { state in state.entries.count + state.ineligible.count + state.rewarming.count }
    }

    public func install(resolver: LoomScreenResolver, abi: @escaping @autoclosure () -> String, cacheDirectory: @escaping @autoclosure () -> URL?, servedKey: @escaping (String) -> String, screens: @escaping (@escaping ([Screen]?) -> Void) -> Void) {
        locked { state in
            state.host = Host(resolver: resolver, abi: abi, cacheDirectory: cacheDirectory, servedKey: servedKey, screens: screens)
            state.cacheSigner = nil
            state.environment = nil
        }
        refresh()
    }

    public func refresh(ids: Set<String>? = nil) {
        if let ids {
            guard !ids.isEmpty else { return }
            locked { state in state.pending += 1 }
            queue.async { [weak self] in self?.begin(ids, generation: nil) }
            return
        }
        let generation: Int = locked { state in
            state.pending += 1
            state.generation += 1
            return state.generation
        }
        queue.async { [weak self] in self?.begin(nil, generation: generation) }
    }

    public func waitUntilIdle(timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while locked({ state in state.pending }) > 0 {
            guard Date() < deadline else { return false }
            if Thread.isMainThread {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            } else {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        return true
    }

    private func finish() {
        locked { state in state.pending -= 1 }
    }

    public func status(id: String) -> Status {
        let known: (Host, Entry?, Bool)? = locked { state in
            guard state.components != nil, let host = state.host, !state.ineligible.contains(id) else { return nil }
            return (host, state.entries[id], state.sourcesUnavailable)
        }
        guard let (host, entry, unavailable) = known else { return .inactive }
        if host.resolver.isLocked(id) { return .inactive }
        guard let entry else { return .waiting(unavailable ? Self.sourcesUnavailableReason : Self.waitingReason) }
        guard entry.servedKey == host.servedKey(id) else { return .waiting(Self.changedReason) }
        if case let .failure(reason) = entry.compiled { return .fallback(reason) }
        return .applied
    }

    func lookup(id: String, bundled: Document, resolver: LoomScreenResolver) -> (Document, LoomScreenOrigin)? {
        let known: (URL, Host, Entry?, Bool)? = locked { state in
            guard let url = state.components, let host = state.host else { return nil }
            return (url, host, state.entries[id], state.sourcesUnavailable)
        }
        guard let (url, host, entry, unavailable) = known else { return nil }
        guard resolver.documentTrust == host.resolver.documentTrust, resolver.refusesSensitive == host.resolver.refusesSensitive else { return nil }
        guard resolver.changeRefusal(id: id, bundled: bundled) == nil else {
            if entry != nil { forget(id) }
            return nil
        }
        guard let entry else {
            return (bundled, .userPreludeFallback(url, unavailable ? Self.sourcesUnavailableReason : Self.waitingReason))
        }
        guard entry.servedKey == host.servedKey(id) else {
            rewarm(id)
            return (bundled, .userPreludeFallback(url, Self.changedReason))
        }
        if case let .failure(reason) = entry.compiled {
            return (bundled, .userPreludeFallback(url, reason))
        }
        guard let document = document(for: entry, id: id, host: host) else {
            rewarm(id)
            return (bundled, .userPreludeFallback(url, Self.missingReason))
        }
        if let problem = resolver.overrideLibraries.violation(document, trust: resolver.documentTrust) ?? LoomScreenResolver.contractViolation(document, against: bundled) {
            return (bundled, .userPreludeFallback(url, problem))
        }
        return (document, .userPrelude(url))
    }

    func componentsChanged() {
        let released: Bool? = locked { state in
            guard let host = state.host else { return nil }
            state.generation += 1
            state.entries = [:]
            state.ineligible = []
            state.rewarming = []
            state.retries = 0
            state.preludeKey = nil
            decoded.removeAllObjects()
            let wasActive = state.components != nil
            if let url = host.resolver.componentsURL, FileManager.default.fileExists(atPath: url.path) {
                state.components = url
            } else {
                state.components = nil
            }
            return wasActive && state.components == nil
        }
        guard let released else { return }
        if released { relieveAllocator() }
        refresh()
    }

    private func isCurrent(_ generation: Int) -> Bool {
        locked { state in state.generation == generation }
    }

    func refuse(_ id: String) {
        let known = locked { state in state.components != nil && state.entries[id] != nil }
        if known { forget(id) }
    }

    private func forget(_ id: String) {
        locked { state in
            state.entries[id] = nil
            state.rewarming.remove(id)
            state.ineligible.insert(id)
        }
    }

    private func rewarm(_ id: String) {
        let first: Bool = locked { state in state.rewarming.insert(id).inserted }
        if first { refresh(ids: [id]) }
    }

    private func begin(_ requested: Set<String>?, generation requestedGeneration: Int?) {
        guard let host = locked({ state in state.host }) else { return finish() }
        if let requestedGeneration, !isCurrent(requestedGeneration) { return finish() }
        guard let user = host.resolver.userComponents() else {
            deactivate()
            return finish()
        }
        let key = LoomOverrideRecord.sha256(user.prelude)
        var ids = requested
        let generation: Int = locked { state in
            if state.preludeKey != key || state.components != user.url {
                if requestedGeneration == nil { state.generation += 1 }
                state.entries = [:]
                state.ineligible = []
                state.rewarming = []
                state.retries = 0
                decoded.removeAllObjects()
                state.preludeKey = key
                state.components = user.url
                ids = nil
            }
            state.sourceRequestCount += 1
            return state.generation
        }
        let started = Date()
        let prelude = user.prelude
        let requestedIDs = ids
        host.screens { [weak self] list in
            guard let self else { return }
            self.queue.async {
                self.warm(list, ids: requestedIDs, prelude: prelude, preludeKey: key, generation: generation, host: host, started: started)
                self.finish()
            }
        }
    }

    private func deactivate() {
        let previous: Set<String> = locked { state in
            let wasActive = state.components != nil
            let ids = Set(state.entries.keys)
            state.components = nil
            state.preludeKey = nil
            state.entries = [:]
            state.ineligible = []
            state.rewarming = []
            state.retries = 0
            state.generation += 1
            decoded.removeAllObjects()
            return wasActive ? ids : []
        }
        if !previous.isEmpty {
            deliver?(previous)
            relieveAllocator()
        }
    }

    private func relieveAllocator() {
        DispatchQueue.main.async { LoomCaches.relieveAllocatorSoon(after: 1) }
    }

    private func warm(_ list: [Screen]?, ids: Set<String>?, prelude: String, preludeKey: String, generation: Int, host: Host, started: Date) {
        guard isCurrent(generation) else { return }
        guard let list else {
            locked { state in state.sourcesUnavailable = true }
            return
        }
        locked { state in state.sourcesUnavailable = false }
        let open = subscribedIDs?() ?? []
        let wanted = list.filter { ids?.contains($0.id) ?? true }
        let ordered = wanted.filter { open.contains($0.id) } + wanted.filter { !open.contains($0.id) }
        if let directory = resolved(host).cacheDirectory { FileManager.default.loomCreateFolder(at: directory) }
        let work = WorkList(ordered)
        let tally = Tally()
        let workers = DispatchGroup()
        for _ in 0..<max(1, min(maxConcurrent, ordered.count)) {
            workers.enter()
            let worker = Thread { [weak self] in
                defer { workers.leave() }
                while let screen = work.next() {
                    guard let self else { return }
                    autoreleasepool {
                        tally.add(self.process(screen, prelude: prelude, preludeKey: preludeKey, generation: generation, host: host))
                    }
                }
            }
            worker.name = "loom.user-prelude.compile"
            worker.stackSize = Self.workerStackSize
            worker.qualityOfService = .utility
            worker.start()
        }
        workers.wait()
        guard isCurrent(generation) else { return }
        let total = tally.total
        if ids == nil { prune(host) }
        if !total.transient.isEmpty {
            let again: Bool = locked { state in
                guard state.retries < Self.maxRetries else { return false }
                state.retries += 1
                return true
            }
            if again {
                let transient = total.transient
                locked { state in state.pending += 1 }
                queue.asyncAfter(deadline: .now() + retryDelay) { [weak self] in self?.begin(transient, generation: nil) }
            }
        }
        onWarm?(Summary(screens: ordered.count, compiled: total.compiled, cached: total.cached, failed: total.failed, skipped: total.skipped, seconds: Date().timeIntervalSince(started)))
        if total.compiled > 0 { relieveAllocator() }
    }

    private func process(_ screen: Screen, prelude: String, preludeKey: String, generation: Int, host: Host) -> Outcome {
        guard isCurrent(generation) else { return .stale }
        let resolver = host.resolver
        guard LoomScreenResolver.isValidScreenId(screen.id), !resolver.isLocked(screen.id) else { return skip(screen.id, generation: generation) }
        guard let data = screen.source() else {
            record(screen, key: "", .failure(Self.noSourceReason), generation: generation)
            return .failed
        }
        let key = cacheKey(id: screen.id, source: data, preludeKey: preludeKey, host: host)
        if let cached = loadCached(key: key, id: screen.id, host: host) {
            record(screen, key: key, cached, generation: generation)
            return .cached
        }
        guard isCurrent(generation) else { return .stale }
        let recorder = ModuleRecorder()
        let compiled: Compiled
        do {
            let source = try LoomFile.source(data, fileName: screen.id + ".loom")
            let libraries = resolver.overrideLibraries
            let trust = resolver.documentTrust
            let bytes = try LoomCompilation.encoded(source, prelude: prelude, libraries: libraries, trust: trust, modules: recorder.wrap(screen.modules), sourceID: screen.sourceID)
            let summary = try Document.summary(of: bytes, limits: .bundled)
            if let problem = libraries.violation(functionNames: summary.functions, trust: trust) {
                compiled = .failure(problem)
            } else {
                compiled = .memory(bytes)
            }
        } catch let failure as LoomCompilation.Failure where failure.transient {
            locked { state in state.compileCount += 1 }
            return .transient(screen.id)
        } catch {
            compiled = .failure("\(error)")
        }
        locked { state in state.compileCount += 1 }
        let stored = store(compiled, key: key, id: screen.id, modules: recorder.recorded, host: host)
        record(screen, key: key, stored, generation: generation)
        if case .failure = stored { return .failed }
        return .compiled
    }

    private func skip(_ id: String, generation: Int) -> Outcome {
        let removed: Bool = locked { state in
            guard state.generation == generation else { return false }
            state.ineligible.insert(id)
            state.rewarming.remove(id)
            return state.entries.removeValue(forKey: id) != nil
        }
        if removed { deliver?([id]) }
        return .skipped
    }

    private func record(_ screen: Screen, key: String, _ compiled: Compiled, generation: Int) {
        let entry = Entry(servedKey: screen.servedKey, key: key, compiled: compiled)
        let changed: Bool = locked { state in
            guard state.generation == generation, state.components != nil else { return false }
            state.rewarming.remove(screen.id)
            state.ineligible.remove(screen.id)
            guard state.entries[screen.id] != entry else { return false }
            state.entries[screen.id] = entry
            return true
        }
        if changed { deliver?([screen.id]) }
    }

    private func cacheKey(id: String, source: Data, preludeKey: String, host: Host) -> String {
        let resolver = host.resolver
        let parts = ["loom-user-prelude-v\(Self.cacheVersion)", resolved(host).abi, "trust \(resolver.documentTrust.rawValue)", resolver.refusesSensitive ? "refuses sensitive" : "allows sensitive", id, preludeKey, LoomOverrideRecord.sha256(source)]
        return LoomOverrideRecord.sha256(parts.joined(separator: "\n"))
    }

    private func resolved(_ host: Host) -> (abi: String, cacheDirectory: URL?) {
        if let known = locked({ state in state.environment }) { return known }
        let made = (abi: host.abi(), cacheDirectory: host.cacheDirectory())
        locked { state in state.environment = made }
        return made
    }

    private func signer(_ host: Host) -> LoomOverrideSigner {
        if let chosen = locked({ state in state.cacheSigner }) { return chosen }
        let chosen = host.resolver.signer.flatMap { $0.signature(fileName: Self.cacheExtension, data: Data()) == nil ? nil : $0 } ?? sessionSigner
        locked { state in state.cacheSigner = chosen }
        return chosen
    }

    private func cacheURL(key: String, host: Host) -> URL? {
        resolved(host).cacheDirectory?.appendingPathComponent(key + "." + Self.cacheExtension)
    }

    private func store(_ compiled: Compiled, key: String, id: String, modules: [String: String], host: Host) -> Compiled {
        guard let url = cacheURL(key: key, host: host) else { return compiled }
        let signer = signer(host)
        var header: [String: Any] = ["v": Self.cacheVersion, "id": id, "key": key, "modules": modules]
        let body: Data
        switch compiled {
        case let .memory(data):
            body = data
        case let .failure(reason):
            header["failure"] = reason
            body = Data()
        case .file:
            return compiled
        }
        guard let json = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]) else { return compiled }
        var payload = Data(capacity: 4 + json.count + body.count)
        payload.append(Self.lengthPrefix(json.count))
        payload.append(json)
        payload.append(body)
        guard payload.count <= Self.maxCacheBytes, let signature = signer.signature(fileName: url.lastPathComponent, data: payload) else { return compiled }
        do {
            try payload.write(to: url, options: .atomic)
            try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(url), options: .atomic)
        } catch {
            return compiled
        }
        if case .memory = compiled { return .file(url) }
        return compiled
    }

    private func loadCached(key: String, id: String, host: Host) -> Compiled? {
        guard let url = cacheURL(key: key, host: host),
              let (header, _) = Self.readCache(url, signer: signer(host)),
              header["v"] as? Int == Self.cacheVersion, header["id"] as? String == id, header["key"] as? String == key else { return nil }
        let modules = header["modules"] as? [String: String] ?? [:]
        for (path, hash) in modules {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), LoomOverrideRecord.sha256(data) == hash else { return nil }
        }
        if let failure = header["failure"] as? String { return .failure(failure) }
        return .file(url)
    }

    private func document(for entry: Entry, id: String, host: Host) -> Document? {
        let name = "\(id)\n\(entry.key)" as NSString
        if let hit = decoded.object(forKey: name) { return hit.document }
        let data: Data
        switch entry.compiled {
        case let .memory(bytes):
            data = bytes
        case let .file(url):
            guard let (_, body) = Self.readCache(url, signer: signer(host)) else { return nil }
            data = body
        case .failure:
            return nil
        }
        guard let document = try? Document(data: data, limits: .bundled) else {
            if case let .file(url) = entry.compiled {
                FileManager.default.loomRemoveIfPresent(at: url)
                FileManager.default.loomRemoveIfPresent(at: LoomScreenResolver.signatureURL(url))
            }
            return nil
        }
        let cost = data.count * 16
        if cost <= Self.decodedBytes { decoded.setObject(Decoded(document), forKey: name, cost: cost) }
        return document
    }

    private func prune(_ host: Host) {
        guard let directory = resolved(host).cacheDirectory else { return }
        let keep: Set<String> = locked { state in Set(state.entries.values.map { $0.key }) }
        let suffix = "." + Self.cacheExtension
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] {
            let base = name.hasSuffix(".sig") ? String(name.dropLast(4)) : name
            guard base.hasSuffix(suffix) else { continue }
            if !keep.contains(String(base.dropLast(suffix.count))) {
                FileManager.default.loomRemoveIfPresent(at: directory.appendingPathComponent(name))
            }
        }
    }

    static func lengthPrefix(_ length: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: (length >> 24) & 0xff), UInt8(truncatingIfNeeded: (length >> 16) & 0xff), UInt8(truncatingIfNeeded: (length >> 8) & 0xff), UInt8(truncatingIfNeeded: length & 0xff)])
    }

    static func readCache(_ url: URL, signer: LoomOverrideSigner) -> (header: [String: Any], body: Data)? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size >= 4, size <= maxCacheBytes,
              let payload = try? Data(contentsOf: url), payload.count == size,
              let sidecar = try? Data(contentsOf: LoomScreenResolver.signatureURL(url)),
              signer.verify(fileName: url.lastPathComponent, data: payload, sidecar: sidecar) == .signed else { return nil }
        let bytes = Array(payload.prefix(4))
        let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard length <= payload.count - 4 else { return nil }
        let start = payload.startIndex + 4
        guard let header = try? JSONSerialization.jsonObject(with: payload.subdata(in: start..<(start + length))) as? [String: Any] else { return nil }
        return (header, payload.subdata(in: (start + length)..<payload.endIndex))
    }
}
