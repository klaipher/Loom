public import AVFoundation
public import LoomAudioPayload
public import LoomCore
import LoomSupport

public final class LoomAudioClip: Sendable {
    enum Storage: Sendable {
        case floats([Float])
        case pcm(LoomAudioPCM)
    }

    public let name: String
    public let channels: Int
    public let sourceFrames: Int
    public let sourceRate: Int
    let storage: Storage

    public var frames: Int { Int(saturating: (Double(sourceFrames) * LoomAudioEngine.sampleRate / Double(sourceRate)).rounded()) }
    public var duration: Double { Double(sourceFrames) / Double(sourceRate) }

    public var byteCost: Int {
        switch storage {
        case let .floats(samples): return samples.count * 4
        case let .pcm(pcm): return pcm.byteCount
        }
    }

    public var ownedByteCost: Int {
        if case let .floats(samples) = storage { return samples.count * 4 }
        return 0
    }

    public var referencedByteCost: Int { byteCost - ownedByteCost }

    init(name: String, samples: [Float], channels: Int, sourceRate: Int) {
        self.name = name
        self.channels = channels
        self.sourceFrames = samples.count / channels
        self.sourceRate = sourceRate
        self.storage = .floats(samples)
    }

    init(name: String, pcm: LoomAudioPCM) {
        self.name = name
        self.channels = pcm.channels
        self.sourceFrames = pcm.frames
        self.sourceRate = pcm.sampleRate
        self.storage = .pcm(pcm)
    }

    public convenience init(name: String, payload: LoomAudioPayload) throws(LoomAudioPayloadError) {
        let (sampleCount, overflow) = payload.frames.multipliedReportingOverflow(by: payload.channels)
        guard (1...2).contains(payload.channels), payload.frames > 0, payload.frames <= Int(AVAudioFrameCount.max), payload.sampleRate > 0,
              !overflow, payload.samples.count == sampleCount,
              Double(payload.frames) * LoomAudioEngine.sampleRate / Double(payload.sampleRate) <= Double(AVAudioFrameCount.max - 4096) else {
            throw LoomAudioPayloadError.badFormat
        }
        self.init(name: name, samples: payload.samples, channels: payload.channels, sourceRate: payload.sampleRate)
    }

    public convenience init(name: String, data: Data, limits: LoomAudioLimits) throws(LoomAudioPayloadError) {
        let pcm = try LoomAudioPayload.pcm(data, limits: limits)
        guard (1...2).contains(pcm.channels) else { throw LoomAudioPayloadError.badFormat }
        self.init(name: name, pcm: pcm)
    }

    public static func mono(name: String, samples: [Float]) -> LoomAudioClip {
        LoomAudioClip(name: name, samples: samples.isEmpty ? [0] : samples, channels: 1, sourceRate: Int(saturating: LoomAudioEngine.sampleRate))
    }

    public static func stereo(name: String, left: [Float], right: [Float]) -> LoomAudioClip {
        let count = min(left.count, right.count)
        guard count > 0 else { return LoomAudioClip(name: name, samples: [0, 0], channels: 2, sourceRate: Int(saturating: LoomAudioEngine.sampleRate)) }
        return LoomAudioClip(name: name, samples: Array(left.prefix(count)) + Array(right.prefix(count)), channels: 2, sourceRate: Int(saturating: LoomAudioEngine.sampleRate))
    }

    func read(channel: Int, from frame: Int, count: Int, into output: inout [Float], at offset: Int) {
        switch storage {
        case let .floats(samples):
            guard channel >= 0, channel < channels, frame >= 0, count > 0, frame <= sourceFrames - count,
                  offset >= 0, offset <= output.count - count else { return }
            let base = channel * sourceFrames + frame
            for index in 0..<count { output[offset + index] = samples[base + index] }
        case let .pcm(pcm):
            pcm.read(channel: channel, from: frame, count: count, into: &output, at: offset)
        }
    }

    public func samples(channel: Int) -> [Float] {
        var out = [Float](repeating: 0, count: sourceFrames)
        read(channel: channel, from: 0, count: sourceFrames, into: &out, at: 0)
        return out
    }

    public func peak() -> Float {
        var p: Float = 0
        let step = 4096
        var scratch = [Float](repeating: 0, count: step)
        for c in 0..<channels {
            var frame = 0
            while frame < sourceFrames {
                let n = min(step, sourceFrames - frame)
                read(channel: c, from: frame, count: n, into: &scratch, at: 0)
                for i in 0..<n { p = max(p, abs(scratch[i])) }
                frame += n
            }
        }
        return p
    }
}

public enum LoomAudioLibrary {
    struct Key: Hashable, Sendable {
        let scope: String
        let name: String
    }

    private final class Payload: Sendable {
        let data: Data

        init(_ data: Data) {
            self.data = data
        }
    }

    private struct Registry: Sendable {
        var clips: [String: LoomAudioClip] = [:]
        var payloads: [String: Payload] = [:]
    }

    private struct Cache: Sendable {
        var cache: [Key: LoomAudioClip] = [:]
        var order: [Key] = []
        var cachedBytes = 0
        var referencedBytes = 0
        var scopeHolds: [String: Int] = [:]

        mutating func evict(scope: String) {
            guard cache.keys.contains(where: { $0.scope == scope }) else { return }
            order.removeAll { $0.scope == scope }
            for key in Array(cache.keys) where key.scope == scope {
                if let removed = cache.removeValue(forKey: key) { forget(removed) }
            }
        }

        private mutating func forget(_ clip: LoomAudioClip) {
            cachedBytes = max(0, cachedBytes - clip.ownedByteCost)
            referencedBytes = max(0, referencedBytes - clip.referencedByteCost)
        }

        mutating func store(_ key: Key, _ clip: LoomAudioClip) {
            guard persistentScopes.contains(key.scope) || scopeHolds[key.scope] != nil else { return }
            let owned = clip.ownedByteCost, referenced = clip.referencedByteCost
            guard owned <= maxCachedBytes, referenced <= maxReferencedBytes else { return }
            while cachedBytes + owned > maxCachedBytes || referencedBytes + referenced > maxReferencedBytes, !order.isEmpty {
                let old = order.removeFirst()
                if let removed = cache.removeValue(forKey: old) { forget(removed) }
            }
            if let replaced = cache[key] {
                forget(replaced)
                order.removeAll { $0 == key }
            }
            cache[key] = clip
            order.append(key)
            cachedBytes += owned
            referencedBytes += referenced
        }
    }

    private static let registry = loomLocked(Registry())
    private static let clips = loomLocked(Cache())
    static let maxCachedBytes = 24 << 20
    static let maxReferencedBytes = 128 << 20
    static let syncBuildBytes = 384 << 10
    static let persistentScopes: Set<String> = ["builtin", "app"]
    @MainActor private static var pending: [Key: [(LoomAudioClip?) -> Void]] = [:]
    static let buildQueue = DispatchQueue(label: "loom.audio.build", qos: .userInitiated)

    public static func limits(for trust: LoomTrust) -> LoomAudioLimits {
        switch trust {
        case .untrusted: return .untrusted
        case .user: return .plugin
        case .app: return .standard
        }
    }

    public static func register(name: String, clip: LoomAudioClip) {
        registry.update {
            $0.clips[name] = clip
            $0.payloads[name] = nil
        }
    }

    public static func registerPayload(name: String, data: Data) {
        registry.update {
            $0.payloads[name] = Payload(data)
            $0.clips[name] = nil
        }
    }

    public static func unregister(name: String) {
        registry.update {
            $0.clips[name] = nil
            $0.payloads[name] = nil
        }
    }

    public static func registeredClip(_ name: String) -> LoomAudioClip? {
        registeredClip(name) { data in
            loomValue("decode a sound") { try LoomAudioClip(name: name, data: data, limits: .standard) }
        }
    }

    static func registeredClip(_ name: String, decode: (Data) -> LoomAudioClip?) -> LoomAudioClip? {
        let (clip, payload) = registry.read { ($0.clips[name], $0.payloads[name]) }
        if let clip { return clip }
        guard let payload, let decoded = decode(payload.data) else { return nil }
        return registry.update { state in
            if let current = state.clips[name] { return current }
            guard let active = state.payloads[name] else { return nil }
            if active === payload { state.clips[name] = decoded }
            return decoded
        }
    }

    public static func hasRegistered(_ name: String) -> Bool {
        registry.read { $0.clips[name] != nil || $0.payloads[name] != nil }
    }

    public static var cachedByteCount: Int { clips.read { $0.cachedBytes } }

    public static var cachedReferencedByteCount: Int { clips.read { $0.referencedBytes } }

    public static var cachedClipCount: Int { clips.read { $0.cache.count } }

    public static func clearCache() {
        clips.update { state in
            state.cache.removeAll()
            state.order.removeAll()
            state.cachedBytes = 0
            state.referencedBytes = 0
        }
    }

    public static func hold(scope: String) {
        clips.update { $0.scopeHolds[scope, default: 0] += 1 }
    }

    public static func release(scope: String) {
        clips.update { state in
            guard let count = state.scopeHolds[scope] else { return }
            if count > 1 {
                state.scopeHolds[scope] = count - 1
                return
            }
            state.scopeHolds[scope] = nil
            state.evict(scope: scope)
        }
    }

    public static func evict(scope: String) {
        clips.update { $0.evict(scope: scope) }
    }

    static func cached(scope: String, name: String) -> LoomAudioClip? {
        clips.read { $0.cache[Key(scope: scope, name: name)] }
    }

    @MainActor
    static func load(scope: String, name: String, data: Data, limits: LoomAudioLimits, completion: @escaping (LoomAudioClip?) -> Void) {
        build(scope: scope, name: name, make: { loomValue("decode a sound") { try LoomAudioClip(name: name, data: data, limits: limits) } },
              async: data.count > syncBuildBytes, completion: completion)
    }

    static func buildSync(scope: String, name: String, make: () -> LoomAudioClip?) -> LoomAudioClip? {
        if let clip = cached(scope: scope, name: name) { return clip }
        let clip = make()
        if let clip { store(Key(scope: scope, name: name), clip) }
        return clip
    }

    @MainActor
    static func build(scope: String, name: String, make: @escaping @Sendable () -> LoomAudioClip?, async: Bool, completion: @escaping (LoomAudioClip?) -> Void) {
        if !async {
            completion(buildSync(scope: scope, name: name, make: make))
            return
        }
        let key = Key(scope: scope, name: name)
        if let c = cached(scope: scope, name: name) {
            completion(c)
            return
        }
        if pending[key] != nil {
            pending[key, default: []].append(completion)
            return
        }
        pending[key] = [completion]
        buildQueue.async {
            let clip = make()
            DispatchQueue.main.async {
                if let clip { store(key, clip) }
                let waiting = pending.removeValue(forKey: key) ?? []
                for w in waiting { w(clip) }
            }
        }
    }

    private static func store(_ key: Key, _ clip: LoomAudioClip) {
        _ = monitor
        clips.update { $0.store(key, clip) }
    }

    private static let monitor: Void = {
        DispatchQueue.main.async { _ = pressure }
    }()

    @MainActor private static let pressure: any DispatchSourceMemoryPressure = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { clearCache() }
        source.resume()
        return source
    }()
}
