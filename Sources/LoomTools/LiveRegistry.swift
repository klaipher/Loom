#if DEBUG
import CoreGraphics
import LoomSupport
import CoreServices
public import Foundation
import os
public import LoomCore
public import LoomUI

@safe public final class LoomLiveRegistry {
    private static let published = loomLocked(Checkout?.none)
    @MainActor public static var shared: LoomLiveRegistry? {
        didSet { published.update { $0 = shared?.checkout } }
    }
    public static var currentCheckout: Checkout? { published.read { $0 } }

    fileprivate struct State: Sendable {
        var prelude: String
        var strings: [String: [String: String]] = [:]
        var appearance = Appearance()
        var registered: [String: URL] = [:]
        var paths: [String: URL] = [:]
    }

    public struct Checkout: Sendable {
        public let root: URL
        fileprivate let state: any LoomLockedState<State>

        public var prelude: String { state.read { $0.prelude } }

        public func sourceURL(for id: String) -> URL? {
            state.read { $0.paths[id] }
        }

        public func checkoutSource(for id: String) -> String? {
            sourceURL(for: id).flatMap(readSource).map { String(decoding: $0, as: UTF8.self) }
        }

        fileprivate func readSource(_ path: URL) -> Data? {
            let file = LoomLiveRegistry.canonicalURL(path)
            guard file.path.hasPrefix(root.path + "/"),
                  let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let bytes = info.fileSize, bytes <= 1_048_576,
                  let data = try? Data(contentsOf: file), data.count <= 1_048_576 else { return nil }
            return data
        }

        public func localizationKeys(language: String) -> [String] {
            state.read { $0.strings[language].map { Array($0.keys) } ?? [] }
        }

        public func localized(_ key: String, language: String) -> String? {
            state.read { $0.strings[language]?[key] }
        }

        public func liveAppearance(revisions: LoomLiveRevisions) -> LoomUIContext.LiveAppearance {
            .init(theme: theme, observe: { revisions.subscribe(id: appearanceId, $0) })
        }

        public func theme(_ base: LoomTheme) -> LoomTheme {
            let appearance = state.read { $0.appearance }
            var theme = base
            if let colors = appearance.colors {
                let overrides = colors.compactMapValues { value -> CGColor? in
                    let hex = value.dropFirst()
                    guard value.hasPrefix("#"), hex.count == 6 || hex.count == 8, let rgba = UInt32(hex, radix: 16) else { return nil }
                    return hex.count == 6 ? LoomTheme.rgb(rgba) : LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 255) / 255)
                }
                theme.colors.merge(overrides) { _, edited in edited }
            }
            if let fonts = appearance.fonts {
                theme.fontSizes.merge(fonts.mapValues { ($0.size, $0.weight) }) { _, edited in edited }
            }
            return theme
        }
    }

    private let checkout: Checkout

    public let revisions = LoomLiveRevisions()
    public var root: URL { checkout.root }
    private let bundledPrelude: String
    private let readPrelude: () -> String?
    private let readStrings: () -> [String: [String: String]]?
    private static let appearanceId = ".appearance"
    private let preludeId = ".prelude"
    private let sourcePrefix = ".source:"

    fileprivate struct Appearance: Decodable, Equatable, Sendable {
        var colors: [String: String]?
        var fonts: [String: Font]?

        struct Font: Decodable, Equatable, Sendable {
            let size: CGFloat
            let weight: String
        }
    }

    private let tooling: LoomHostTooling
    private var themeURL: URL? { tooling.themeOverridePath.map { root.appendingPathComponent($0) } }
    private let preludePath: String?
    private var preludeURL: URL? { preludePath.map { root.appendingPathComponent($0) } }

    public var prelude: String { checkout.prelude }
    private let libraries: LoomLibraries
    private let queue = DispatchQueue(label: "loom.checkout", qos: .userInitiated)
    private enum Request: Sendable {
        case initialize
        case register(String)
        case deliver([String], Bool)
    }
    private let requests = loomLocked([Request]())
    private let ready: any DispatchSourceUserDataAdd
    private var previousInputs: [String: Input] = [:]
    private var baselines: [String: Baseline] = [:]
    private var notifiedSources: [String: Data] = [:]
    private var stream: FSEventStreamRef?
    private var polling: any DispatchSourceTimer?
    private var polledFiles: [String: FileStamp] = [:]
    private let debounce: TimeInterval
    private let longestDelay: TimeInterval
    private var pendingPaths: Set<String> = []
    private var pendingRescan = false
    private var pendingSince: DispatchTime?
    private var pendingFlush: DispatchWorkItem?
    private var compileCounts: [String: Int] = [:]

    private struct FileStamp: Equatable {
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanoseconds: Int

        init?(_ path: String) {
            var info = stat()
            guard unsafe stat(path, &info) == 0 else { return nil }
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
    private let eventContext = EventContext()

    private final class EventContext {
        weak var registry: LoomLiveRegistry?
    }

    private struct Input {
        let source: Data
        let prelude: String
        let modules: [String: Data]
        let failed: Bool
    }

    private struct Baseline {
        let data: Data
        let document: Document
    }

    private final class ModuleRecorder {
        private let lock = OSAllocatedUnfairLock()
        private var loaded: [String: Data] = [:]

        func record(_ file: URL, _ bytes: Data) {
            lock.lock()
            loaded[file.path] = bytes
            lock.unlock()
        }

        var modules: [String: Data] {
            lock.lock()
            defer { lock.unlock() }
            return loaded
        }
    }

    public init(root: URL, prelude: String, preludePath: String? = nil, libraries: LoomLibraries, readPrelude: @escaping () -> String? = { nil },
                readStrings: @escaping () -> [String: [String: String]]? = { nil }, tooling: LoomHostTooling = LoomHostProfile.current.tooling,
                debounce: TimeInterval = 0.15, longestDelay: TimeInterval = 1) {
        self.ready = DispatchSource.makeUserDataAddSource(queue: queue)
        self.checkout = Checkout(root: Self.canonicalURL(root), state: loomLocked(State(prelude: prelude)))
        self.tooling = tooling
        self.debounce = debounce
        self.longestDelay = max(debounce, longestDelay)
        self.bundledPrelude = prelude
        self.readPrelude = readPrelude
        self.preludePath = preludePath
        self.readStrings = readStrings
        self.libraries = libraries

        eventContext.registry = self
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info = unsafe info, let paths = unsafe unsafeBitCast(paths, to: CFArray.self) as? [String] else { return }
            let rescan = unsafe UnsafeBufferPointer(start: flags, count: count).contains {
                $0 & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0
            }
            unsafe Unmanaged<EventContext>.fromOpaque(info).takeUnretainedValue().registry?.received(paths, rescan: rescan)
        }
        var context = unsafe FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(eventContext).toOpaque(),
                                          retain: { pointer in
                                              if let pointer = unsafe pointer { _ = unsafe Unmanaged<EventContext>.fromOpaque(pointer).retain() }
                                              return unsafe pointer
                                          }, release: { pointer in
                                              if let pointer = unsafe pointer { unsafe Unmanaged<EventContext>.fromOpaque(pointer).release() }
                                          }, copyDescription: nil)
        let directories = tooling.sourceDirectories.map { self.root.appendingPathComponent($0).path }
            .filter { FileManager.default.fileExists(atPath: $0) }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        if !directories.isEmpty,
           let stream = unsafe FSEventStreamCreate(nil, callback, &context, directories as CFArray, UInt64(truncatingIfNeeded: kFSEventStreamEventIdSinceNow), 0.04, FSEventStreamCreateFlags(clamping: flags)) {
            unsafe FSEventStreamSetDispatchQueue(stream, queue)
            if unsafe FSEventStreamStart(stream) {
                unsafe self.stream = unsafe stream
            } else {
                unsafe FSEventStreamInvalidate(stream)
                unsafe FSEventStreamRelease(stream)
            }
        }
        ready.setEventHandler { [weak self] in self?.drainRequests() }
        ready.activate()
        enqueue(.initialize)
    }

    // The source only signals availability. Even if libdispatch coalesces
    // notifications, every request runs in order on the checkout queue.
    private func enqueue(_ request: Request) {
        requests.update { $0.append(request) }
        ready.add(data: 1)
    }

    private func drainRequests() {
        let pending = requests.update { requests in
            let pending = requests
            requests = []
            return pending
        }
        for request in pending {
            switch request {
            case .initialize:
                indexSources()
                reloadPrelude()
                for id in revisions.observedIDs where id.hasPrefix(sourcePrefix) {
                    revisions.notify(id: id)
                }
                reloadAppearance()
                if unsafe stream == nil { startPolling() }
            case let .register(id):
                reload([id])
            case let .deliver(paths, rescan):
                received(paths, rescan: rescan)
            }
        }
    }

    deinit {
        ready.cancel()
        polling?.cancel()
        if let stream = unsafe stream {
            unsafe FSEventStreamStop(stream)
            unsafe FSEventStreamInvalidate(stream)
            unsafe FSEventStreamRelease(stream)
        }
    }

    public func sourceURL(for id: String) -> URL? {
        checkout.sourceURL(for: id)
    }

    public func checkoutSource(for id: String) -> String? {
        checkout.checkoutSource(for: id)
    }

    func observeCompilationInputs(sourceIDs: [String], _ handler: @escaping () -> Void) -> [LoomLiveRevisions.Subscription] {
        ([preludeId] + sourceIDs.map { sourcePrefix + $0 }).map { revisions.subscribe(id: $0, handler) }
    }

    public func register(id: String, bundledSource: URL) {
        let inserted = checkout.state.update { state in
            guard state.registered[id] == nil else { return false }
            state.registered[id] = bundledSource
            return true
        }
        if inserted { enqueue(.register(id)) }
    }

    public var liveAppearance: LoomUIContext.LiveAppearance {
        checkout.liveAppearance(revisions: revisions)
    }

    public func localizationKeys(language: String) -> [String] {
        checkout.localizationKeys(language: language)
    }

    public func localized(_ key: String, language: String) -> String? {
        checkout.localized(key, language: language)
    }

    public func theme(_ base: LoomTheme) -> LoomTheme {
        checkout.theme(base)
    }

    private func reloadAppearance() {
        let next: Appearance?
        if let themeURL, FileManager.default.fileExists(atPath: themeURL.path) {
            next = try? LoomToolJSON.decode(Appearance.self, file: themeURL)
        } else {
            next = Appearance()
        }
        let nextStrings = readStrings()
        let changed = checkout.state.update { state in
            let changed = (next.map { state.appearance != $0 } ?? false) || (nextStrings.map { state.strings != $0 } ?? false)
            if let next { state.appearance = next }
            if let nextStrings { state.strings = nextStrings }
            return changed
        }
        if changed { revisions.notify(id: Self.appearanceId) }
    }

    private static func canonicalURL(_ url: URL) -> URL {
        guard let path = unsafe realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { unsafe free(path) }
        return unsafe URL(fileURLWithPath: String(cString: path))
    }

    private func indexSources() {
        let manager = FileManager.default
        let packages = root.appendingPathComponent("packages")
        let entries = (try? manager.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var indexed: [String: URL] = [:]
        var ambiguous = Set<String>()
        for package in entries {
            let sources = package.appendingPathComponent("Sources")
            guard let files = manager.enumerator(at: sources, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in files where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") && !file.lastPathComponent.hasSuffix(".mock.loom") {
                let id = file.deletingPathExtension().lastPathComponent
                if indexed.updateValue(file, forKey: id) != nil { ambiguous.insert(id) }
            }
        }
        for id in ambiguous { indexed[id] = nil }
        checkout.state.update { $0.paths = indexed }
    }

    private func startPolling() {
        let directory = tooling.localizationDirectory.map { root.appendingPathComponent($0) }
        let localizations = directory.flatMap { folder -> [URL]? in
            guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
            return loomValue("list the localizations") { try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) }
        } ?? []
        let sharedPaths = (themeURL.map { [$0.path] } ?? []) + (preludeURL.map { [$0.path] } ?? []) + localizations.filter { $0.pathExtension == "lproj" }
            .map { $0.appendingPathComponent("Localizable.strings").path }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(80), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.poll(sharedPaths: sharedPaths) }
        polling = timer
        timer.activate()
    }

    private func poll(sharedPaths: [String]) {
        let watched = revisions.observedIDs.filter { $0.hasPrefix(sourcePrefix) }.map { String($0.dropFirst(sourcePrefix.count)) }
        let sources = checkout.state.read { state in
            Set(state.registered.keys).union(watched).compactMap { state.paths[$0] }
        }
        let sourcePaths = sources.flatMap { path -> [String] in
            let id = path.deletingPathExtension().lastPathComponent
            guard let input = previousInputs[id],
                  LoomCompilation.mayImportModules(String(decoding: input.source, as: UTF8.self)) else { return [path.path] }
            let directory = path.deletingLastPathComponent()
            let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            return files?.compactMap { ($0 as? URL).flatMap { $0.pathExtension == "loom" ? $0.path : nil } } ?? [path.path]
        }
        var next: [String: FileStamp] = [:]
        for path in sharedPaths + sourcePaths { next[path] = FileStamp(path) }
        let changes = Set(next.keys).union(polledFiles.keys).filter { next[$0] != polledFiles[$0] }
        polledFiles = next
        if !changes.isEmpty { received(Array(changes), rescan: false) }
    }

    package func compilations(of id: String) -> Int {
        queue.sync {
            drainRequests()
            return compileCounts[id, default: 0]
        }
    }

    package func deliver(_ changedPaths: [String], rescan: Bool) {
        enqueue(.deliver(changedPaths, rescan))
    }

    private func received(_ changedPaths: [String], rescan: Bool) {
        let themePath = themeURL?.path
        let preludeFile = preludeURL?.path
        let relevant = changedPaths.filter { Self.isWatched($0, themePath: themePath, preludePath: preludeFile) }
        guard rescan || !relevant.isEmpty else { return }
        pendingPaths.formUnion(relevant)
        pendingRescan = pendingRescan || rescan
        pendingFlush?.cancel()
        let now = DispatchTime.now()
        let first = pendingSince ?? now
        pendingSince = first
        let flush = DispatchWorkItem { [weak self] in self?.flushPending() }
        pendingFlush = flush
        queue.asyncAfter(deadline: min(now + debounce, first + longestDelay), execute: flush)
    }

    private func flushPending() {
        let paths = pendingPaths
        let rescan = pendingRescan
        pendingPaths = []
        pendingRescan = false
        pendingSince = nil
        pendingFlush = nil
        changed(Array(paths), rescan: rescan)
    }

    private static func isWatched(_ path: String, themePath: String?, preludePath: String?) -> Bool {
        if path == themePath || path == preludePath { return true }
        if hasSuffix(path, "/Localizable.strings") { return !containsBuildDirectory(path) }
        return isScreenSource(path) && !containsBuildDirectory(path)
    }

    private static func isScreenSource(_ path: String) -> Bool {
        hasSuffix(path, ".loom") && !hasSuffix(path, ".test.loom") && !hasSuffix(path, ".mock.loom")
    }

    private static func hasSuffix(_ path: String, _ suffix: String) -> Bool {
        let wanted = suffix.utf8
        let tail = path.utf8.suffix(wanted.count)
        return tail.count == wanted.count && tail.elementsEqual(wanted)
    }

    private static let buildDirectory = Array("/.build/".utf8)

    private static func containsBuildDirectory(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        let pattern = buildDirectory
        guard bytes.count >= pattern.count else { return false }
        var start = 0
        while start + pattern.count <= bytes.count {
            if bytes[start] == pattern[0], bytes[start..<(start + pattern.count)].elementsEqual(pattern) { return true }
            start += 1
        }
        return false
    }

    private func reloadPrelude() {
        let next = readPrelude() ?? bundledPrelude
        let changed = checkout.state.update { state in
            let changed = state.prelude != next
            state.prelude = next
            return changed
        }
        if changed { revisions.notify(id: preludeId) }
    }

    private func changed(_ changedPaths: [String], rescan: Bool) {
        let changes = Set(changedPaths)
        let sources = changes.filter(Self.isScreenSource)
        let themePath = themeURL?.path
        let preludeChanged = rescan || preludeURL.map { changes.contains($0.path) } == true
        let resourcesChanged = changes.contains { Self.hasSuffix($0, "/Localizable.strings") || $0 == themePath }
        if preludeChanged { reloadPrelude() }
        if rescan || resourcesChanged { reloadAppearance() }

        let (registeredIDs, indexed) = checkout.state.read { (Set($0.registered.keys), $0.paths) }
        let ids = registeredIDs.union(revisions.snapshotIDs)
        let indexedPaths = Set(indexed.values.map(\.path))
        if rescan || sources.contains(where: { !indexedPaths.contains($0) }) { indexSources() }
        let sourceIds = sources.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            .filter { id in
                guard let path = sourceURL(for: id) ?? indexed[id] else { return false }
                return sources.contains(path.path)
            }
        let dependents = ids.filter { id in
            guard let input = previousInputs[id], LoomCompilation.mayImportModules(String(decoding: input.source, as: UTF8.self)),
                  let source = sourceURL(for: id) ?? indexed[id] else { return false }
            let directory = source.deletingLastPathComponent().path + "/"
            return sources.contains { $0.hasPrefix(directory) }
        }
        for id in revisions.observedIDs where id.hasPrefix(sourcePrefix) {
            let sourceId = String(id.dropFirst(sourcePrefix.count))
            guard rescan || sourceIds.contains(sourceId) else { continue }
            let bytes = sourceURL(for: sourceId).flatMap(checkout.readSource)
            guard bytes == nil || notifiedSources[sourceId] != bytes else { continue }
            notifiedSources[sourceId] = bytes
            revisions.notify(id: id)
        }
        reload(preludeChanged ? ids.union(sourceIds) : Set(sourceIds).union(dependents), retryingFailures: rescan ? ids : Set(dependents))
    }

    private func reload(_ ids: Set<String>, retryingFailures: Set<String> = []) {
        guard !ids.isEmpty else { return }
        let prelude = self.prelude
        let observed = revisions.observedIDs
        for id in ids.intersection(observed).sorted() + ids.subtracting(observed).sorted() {
            let path = sourceURL(for: id)
            let bundled = checkout.state.read { $0.registered[id] }
            let hasSnapshot = revisions.snapshot(for: id)?.hasDocument == true
            guard let path, FileManager.default.fileExists(atPath: path.path) else {
                previousInputs[id] = nil
                if hasSnapshot { revisions.publish(id: id, document: nil) }
                continue
            }
            guard let data = checkout.readSource(path) else { continue }
            if let previous = previousInputs[id], previous.source == data, previous.prelude == prelude,
               !(previous.failed && retryingFailures.contains(id)), currentModules(previous.modules) == previous.modules {
                continue
            }
            let source = String(decoding: data, as: UTF8.self)
            let importsModules = LoomCompilation.mayImportModules(source)
            if !importsModules, prelude == bundledPrelude, let bundled, data == (try? Data(contentsOf: bundled)) {
                previousInputs[id] = Input(source: data, prelude: prelude, modules: [:], failed: false)
                if hasSnapshot { revisions.publish(id: id, document: nil) }
                continue
            }
            let recorder = ModuleRecorder()
            do {
                compileCounts[id, default: 0] += 1
                let document = try LoomCompilation.document(source, prelude: prelude, libraries: libraries, trust: .app,
                                                            modules: LoomModules.fileResolver(root: path.deletingLastPathComponent(), validate: recorder.record),
                                                            sourceID: Self.canonicalURL(path).path)
                if let bundled, let baseline = baseline(id: id, bundledSource: bundled) {
                    if let problem = LoomScreenResolver.contractViolation(document, against: baseline) { throw LoomOverrideError(problem) }
                    if baseline.meta["sensitive"]?.isTruthy == true, document.meta["sensitive"]?.isTruthy != true {
                        throw LoomOverrideError("the bundled document requires sensitive metadata")
                    }
                }
                previousInputs[id] = Input(source: data, prelude: prelude, modules: recorder.modules, failed: false)
                revisions.publish(id: id, compiled: document.encoded())
            } catch {
                NSLog("Loom checkout %@: %@", id, String(describing: error))
                if let failure = error as? LoomCompilation.Failure, failure.transient {
                    previousInputs[id] = nil
                } else {
                    previousInputs[id] = Input(source: data, prelude: prelude, modules: recorder.modules, failed: true)
                }
            }
        }
    }

    private func currentModules(_ recorded: [String: Data]) -> [String: Data] {
        var current: [String: Data] = [:]
        for path in recorded.keys {
            if let bytes = try? Data(contentsOf: URL(fileURLWithPath: path)) { current[path] = bytes }
        }
        return current
    }

    private func baseline(id: String, bundledSource: URL) -> Document? {
        guard let data = try? Data(contentsOf: bundledSource.deletingPathExtension().appendingPathExtension("loomb")) else {
            baselines[id] = nil
            return nil
        }
        if let cached = baselines[id], cached.data == data { return cached.document }
        guard let document = try? Document(data: data, limits: .bundled) else {
            baselines[id] = nil
            return nil
        }
        baselines[id] = Baseline(data: data, document: document)
        return document
    }
}
#endif
