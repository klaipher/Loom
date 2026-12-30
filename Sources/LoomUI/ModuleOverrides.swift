public import Foundation
public import LoomCore

public struct LoomServedSource: Equatable {
    public let id: String
    public let text: String
    public let url: URL

    public init(id: String, text: String, url: URL) {
        self.id = id
        self.text = text
        self.url = url
    }
}

public final class LoomSourceCatalog: Sendable {
    public typealias Validate = @Sendable (URL, Data) throws -> Void

    public static let maxImporters = 64
    static let maxDepth = 32

    private struct State: Sendable {
        var screens: [String: URL] = [:]
        var modules: [String: URL] = [:]
        var imports: [String: [String]] = [:]
        var reverse: [String: [String]]?
        var lockReasons: [String: String]?
        var check: Validate?
        var version = 0
    }

    private let state = loomLocked(State())

    public init() {}

    public var generation: Int {
        state.read { $0.version }
    }

    public func update(screens next: [String: URL], validate: Validate? = nil) {
        var found: [String: URL] = [:]
        var ambiguous: Set<String> = []
        let folders = Set(next.values.map { $0.deletingLastPathComponent().standardizedFileURL })
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasSuffix(".loom") && !name.hasPrefix(".") && !name.hasSuffix(".default.loom") && !name.hasSuffix(".test.loom") && !name.hasSuffix(".mock.loom") {
                let id = String(name.dropLast(".loom".count))
                guard next[id] == nil, LoomScreenResolver.isValidScreenId(id) else { continue }
                if found[id] != nil {
                    ambiguous.insert(id)
                }
                found[id] = folder.appendingPathComponent(name)
            }
        }
        for id in ambiguous {
            found[id] = nil
        }
        state.update { value in
            if value.screens != next || value.modules != found {
                value.screens = next
                value.modules = found
                value.imports = [:]
                value.reverse = nil
                value.lockReasons = nil
                value.version += 1
            }
            value.check = validate
        }
    }

    public var screenIDs: [String] {
        state.read { $0.screens.keys.sorted() }
    }

    public var moduleIDs: [String] {
        state.read { $0.modules.keys.sorted() }
    }

    public var hasModules: Bool {
        state.read { !$0.modules.isEmpty }
    }

    public func isModule(_ id: String) -> Bool {
        state.read { $0.modules[id] != nil }
    }

    public func url(of id: String) -> URL? {
        state.read { $0.screens[id] ?? $0.modules[id] }
    }

    public var validate: Validate? {
        state.read { $0.check }
    }

    public func source(of id: String) -> LoomServedSource? {
        let (url, validate) = state.read { ($0.screens[id] ?? $0.modules[id], $0.check) }
        guard let url else { return nil }
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size <= LoomRuntimeLimits.sourceBytes, let data = try? Data(contentsOf: file) else { return nil }
        if let validate {
            guard (try? validate(file, data)) != nil else { return nil }
        }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return LoomServedSource(id: id, text: text, url: file)
    }

    public static func localImports(in source: String) -> [String] {
        var found: [String] = []
        for line in source.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("import "), let open = trimmed.range(of: "\"./") else { continue }
            let rest = trimmed[open.upperBound...]
            guard let close = rest.firstIndex(of: "\"") else { continue }
            let path = rest[..<close]
            guard path.hasSuffix(".loom"), !path.contains("/") else { continue }
            let id = String(path.dropLast(".loom".count))
            if !found.contains(id) {
                found.append(id)
            }
        }
        return found
    }

    public func directImports(of id: String) -> [String] {
        let (version, cached) = state.read { ($0.version, $0.imports[id]) }
        if let cached { return cached }
        let found = source(of: id).map { LoomSourceCatalog.localImports(in: $0.text) } ?? []
        let known = found.filter { isModule($0) }
        state.update { value in
            if value.version == version { value.imports[id] = known }
        }
        return known
    }

    public func closure(of id: String) -> Set<String> {
        var seen: Set<String> = []
        var queue = directImports(of: id)
        var steps = 0
        while !queue.isEmpty, steps < LoomSourceCatalog.maxDepth * 8 {
            steps += 1
            let next = queue.removeFirst()
            guard seen.insert(next).inserted else { continue }
            queue.append(contentsOf: directImports(of: next))
        }
        return seen
    }

    public func importers() -> [String: [String]] {
        let (version, cached) = state.read { ($0.version, $0.reverse) }
        if let cached { return cached }
        let ids = screenIDs
        var built: [String: [String]] = [:]
        for screen in ids {
            for module in closure(of: screen) {
                built[module, default: []].append(screen)
            }
        }
        state.update { value in
            if value.version == version { value.reverse = built }
        }
        return built
    }

    public func importers(of module: String) -> [String] {
        importers()[module] ?? []
    }

    public func lockReason(of module: String) -> String? {
        let (version, cached) = state.read { ($0.version, $0.lockReasons) }
        if let cached { return cached[module] }
        var reasons: [String: String] = [:]
        var sensitive: [String: Bool] = [:]
        for (id, screens) in importers() {
            for screen in screens {
                if LoomScreenResolver.lockedScreen?(screen) == true {
                    reasons[id] = "\(id) is part of \(screen), a locked screen, and can't be changed"
                    break
                }
                let isSensitive = sensitive[screen] ?? (source(of: screen).map { LoomSourceCatalog.isSensitive($0.text) } ?? false)
                sensitive[screen] = isSensitive
                if isSensitive {
                    reasons[id] = "\(id) is part of \(screen), a sensitive screen, and can't be changed"
                    break
                }
            }
        }
        state.update { value in
            if value.version == version { value.lockReasons = reasons }
        }
        return reasons[module]
    }

    public static func isSensitive(_ source: String) -> Bool {
        source.split(separator: "\n").contains { line in
            let compact = line.replacingOccurrences(of: " ", with: "")
            return compact.hasPrefix("metasensitive=") && !compact.hasPrefix("metasensitive=false")
        }
    }
}

extension LoomScreenResolver {
    private static let sourceCatalog = loomLocked(Optional<LoomSourceCatalog>.none)
    public static var sources: LoomSourceCatalog? {
        get { sourceCatalog.read { $0 } }
        set { sourceCatalog.update { $0 = newValue } }
    }

    public func isModule(_ id: String) -> Bool {
        LoomScreenResolver.sources?.isModule(id) == true
    }

    public func moduleLock(_ id: String) -> String? {
        guard let catalog = LoomScreenResolver.sources, catalog.isModule(id) else { return nil }
        return catalog.lockReason(of: id)
    }

    private static let listings = loomLocked([String: (stamp: Date, generation: Int, ids: [String])]())

    func moduleOverrideIDs(in dir: URL, catalog: LoomSourceCatalog) -> [String] {
        let stamp = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let generation = catalog.generation
        let cached = LoomScreenResolver.listings.read { $0[dir.path] }
        if let cached, cached.stamp == stamp, cached.generation == generation, stamp != .distantPast {
            return cached.ids
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let ids = names.filter { $0.hasSuffix(".loom") && !LoomOverrideWatcher.isTemplate($0) && $0 != "components.loom" }
            .map { String($0.dropLast(".loom".count)) }
            .filter { catalog.isModule($0) }
            .sorted()
        LoomScreenResolver.listings.update { $0[dir.path] = (stamp, generation, ids) }
        return ids
    }

    public func activeModuleOverrides() -> [String: (url: URL, data: Data)] {
        guard let dir = directory, let catalog = LoomScreenResolver.sources, catalog.hasModules else { return [:] }
        var active: [String: (url: URL, data: Data)] = [:]
        for id in moduleOverrideIDs(in: dir, catalog: catalog) {
            let name = id + ".loom"
            guard !isLocked(id) else { continue }
            let url = dir.appendingPathComponent(name)
            guard let data = try? readSource(url), rejection(of: url, data: data) == nil, versionProblem(id: id, data: data) == nil else { continue }
            active[id] = (url, data)
        }
        return active
    }

    public func moduleResolver(folder: URL?, active: [String: (url: URL, data: Data)], substitute: (id: String, text: String)? = nil) -> LoomModuleResolver? {
        let overrideFiles = directory.map { dir in
            LoomModules.fileResolver(root: dir, validate: { url, data in
                if let problem = rejection(of: url, data: data) { throw LoomOverrideError(problem) }
            })
        }
        let bundledFiles = folder.map { LoomModules.fileResolver(root: $0, validate: LoomScreenResolver.sources?.validate) }
        guard overrideFiles != nil || bundledFiles != nil else { return nil }
        let substituteRoot = folder ?? directory
        return { path, importer in
            let relative = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
            guard relative.hasSuffix(".loom"), !relative.contains("/") else {
                if let bundledFiles { return try bundledFiles(path, nil) }
                guard let overrideFiles else { throw LoomOverrideError("no module folder") }
                return try overrideFiles(path, importer)
            }
            let id = String(relative.dropLast(".loom".count))
            if let substitute, substitute.id == id {
                let sourceID = substituteRoot.map { $0.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent(relative).path } ?? relative
                return LoomModuleSource(id: sourceID, text: substitute.text)
            }
            if active[id] != nil, let overrideFiles {
                return try overrideFiles(relative, nil)
            }
            if let bundledFiles {
                return try bundledFiles(relative, nil)
            }
            guard let overrideFiles else { throw LoomOverrideError("no module folder") }
            return try overrideFiles(relative, nil)
        }
    }

    public func screenModuleResolver(id: String, substitute: (id: String, text: String)? = nil) -> LoomModuleResolver? {
        let folder = LoomScreenResolver.sources?.url(of: id)?.deletingLastPathComponent()
        return moduleResolver(folder: folder, active: activeModuleOverrides(), substitute: substitute)
    }

    func moduleOverridden(id: String, bundled: Document) -> (Document, LoomScreenOrigin)? {
        guard !isLocked(id), let catalog = LoomScreenResolver.sources, catalog.hasModules else { return nil }
        let active = activeModuleOverrides()
        guard !active.isEmpty else { return nil }
        let used = catalog.closure(of: id).filter { active[$0] != nil }.sorted()
        guard let first = used.first, let url = active[first]?.url else { return nil }
        guard let served = catalog.source(of: id) else {
            return (bundled, .rejectedOverride(url, "the source of \(id) is not available yet"))
        }
        let folder = served.url.deletingLastPathComponent()
        let prelude = effectivePrelude
        let libraries = overrideLibraries
        let trust = documentTrust
        let modules = moduleResolver(folder: folder, active: active)
        var key = Data(served.text.utf8)
        for module in used {
            key.append(0)
            key.append(Data(module.utf8))
            key.append(0)
            key.append(active[module]?.data ?? Data())
        }
        let compile = {
            try LoomCompilation.document(served.text, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: served.url.path)
        }
        do {
            let candidate = try cache.map { try $0.document(id: "modules:" + id, source: key, prelude: prelude, trust: trust, refusesSensitive: refusesSensitive, compile: compile) } ?? compile()
            if let problem = libraries.violation(candidate, trust: trust) {
                return (bundled, .rejectedOverride(url, problem))
            }
            if let problem = LoomScreenResolver.contractViolation(candidate, against: bundled) {
                return (bundled, .rejectedOverride(url, problem))
            }
            return (candidate, .override(url))
        } catch {
            return (bundled, .rejectedOverride(url, "\(error)"))
        }
    }

    public func compileImporters(module id: String, source: String, limit: Int = 8) -> [(screen: String, result: Result<Document, any Error>)] {
        guard let catalog = LoomScreenResolver.sources else { return [] }
        let active = activeModuleOverrides()
        var out: [(screen: String, result: Result<Document, any Error>)] = []
        for screen in catalog.importers(of: id).prefix(limit) {
            guard let served = catalog.source(of: screen) else { continue }
            let own = activeOverrideSource(id: screen)
            let folder = served.url.deletingLastPathComponent()
            let modules = moduleResolver(folder: folder, active: active, substitute: (id, source))
            let sourceID = own == nil ? served.url.path : directory?.appendingPathComponent(screen + ".loom").standardizedFileURL.resolvingSymlinksInPath().path
            let result = Result {
                try LoomCompilation.document(own ?? served.text, prelude: effectivePrelude, libraries: overrideLibraries, trust: documentTrust, modules: modules, sourceID: sourceID)
            }
            out.append((screen, result))
        }
        return out
    }

    public func validateModule(id: String, source: String) -> String? {
        if let problem = moduleLock(id) { return problem }
        let compiled = compileImporters(module: id, source: source)
        guard !compiled.isEmpty else { return "no screen imports \(id)" }
        for entry in compiled {
            switch entry.result {
            case let .success(document):
                if let problem = overrideLibraries.violation(document, trust: documentTrust) { return "\(entry.screen): \(problem)" }
            case let .failure(error):
                return "\(entry.screen) does not compile with it: \(error)"
            }
        }
        return nil
    }

    public static func moduleDependents(_ ids: Set<String>, among screens: Set<String>) -> Set<String> {
        guard let catalog = LoomScreenResolver.sources else { return [] }
        let modules = ids.filter { catalog.isModule($0) }
        guard !modules.isEmpty else { return [] }
        return Set(screens.filter { !catalog.closure(of: $0).isDisjoint(with: modules) })
    }
}
