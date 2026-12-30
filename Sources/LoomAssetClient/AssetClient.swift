public import Foundation
public import LoomAssetWire
import os
import Synchronization

/// Sendable: everything mutable is behind `state`.
public final class LoomAssetClient: @unchecked Sendable {
    public static let shared = LoomAssetClient {
        let services = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
        let url = services.appendingPathComponent(LoomAssetServiceInterface.bundleName, isDirectory: true)
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: bundleID)
    }

    public enum Failure: Error, Equatable {
        case malformed
        case invalidReply
        case unavailable
        case busy
    }

    private struct State {
        var connection: NSXPCConnection?
        var requests = 0
        var pendingBytes = 0
        var reconnectAfter = DispatchTime.now()
    }

    private let makeConnection: @Sendable () -> NSXPCConnection?
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    public init(makeConnection: @escaping @Sendable () -> NSXPCConnection?) {
        self.makeConnection = makeConnection
    }

    public func files(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws(Failure) -> [String: Data] {
        guard operation.valueLimits == nil else { throw Failure.malformed }
        guard case let .files(files) = try request(input, operation: operation) else { throw Failure.invalidReply }
        return files
    }

    public func value(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws(Failure) -> LoomAssetValue {
        guard let limits = operation.valueLimits else { throw Failure.malformed }
        guard case let .value(value) = try request(input, operation: operation, limits: limits) else { throw Failure.invalidReply }
        return value
    }

    private enum Payload {
        case value(LoomAssetValue)
        case files([String: Data])
    }

    private func request(_ input: Data, operation: LoomAssetServiceInterface.Operation,
                         limits: LoomAssetValuePayload.Limits? = nil) throws(Failure) -> Payload {
        guard !Thread.isMainThread else { throw Failure.unavailable }
        guard !input.isEmpty, input.count <= operation.maxInputBytes else { throw Failure.malformed }
        let maximumReply = operation.maxReplyBytes
        let deadline = DispatchTime.now() + operation.totalSeconds
        let reservedBytes = input.count + maximumReply
        let connection = try reserve(reservedBytes)
        defer { release(reservedBytes) }
        let result = Reply()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in result.resolve(.failure(.unavailable)) })
            as? (any LoomAssetServiceProtocol) else { throw Failure.unavailable }
        proxy.prepare(input, operation: operation.rawValue) { status, data, files in
            let reply: Result<Payload, Failure>
            do {
                switch (LoomAssetServiceInterface.Status(rawValue: status), data, files) {
                case let (.success?, data?, nil) where (1...maximumReply).contains(data.count):
                    guard let limits else { throw Failure.invalidReply }
                    reply = .success(.value(try LoomAssetValuePayload.decode(data, limits: limits)))
                case let (.success?, nil, records?) where limits == nil:
                    let files = try Self.files(records)
                    try LoomAssetArchivePayload.checkedSize(files)
                    reply = .success(.files(files))
                case (.malformed?, nil, nil):
                    reply = .failure(.malformed)
                case (.busy?, nil, nil):
                    reply = .failure(.busy)
                case (.unavailable?, nil, nil):
                    reply = .failure(.unavailable)
                default:
                    reply = .failure(.invalidReply)
                }
            } catch {
                reply = .failure(.invalidReply)
            }
            result.resolve(reply)
        }
        guard let outcome = result.wait(until: deadline) else {
            invalidate(connection, retryDelay: 2)
            throw Failure.unavailable
        }
        if case .failure(.invalidReply) = outcome {
            invalidate(connection, retryDelay: 2)
        }
        let payload = try outcome.get()
        guard state.withLockUnchecked({ $0.connection === connection }) else { throw Failure.unavailable }
        return payload
    }

    private static func files(_ records: NSDictionary) throws(Failure) -> [String: Data] {
        guard (1...LoomAssetArchivePayload.maximumFiles).contains(records.count) else { throw Failure.invalidReply }
        var files: [String: Data] = [:]
        files.reserveCapacity(records.count)
        for case let (name as String, file as Data) in records {
            files[name] = file
        }
        guard files.count == records.count else { throw Failure.invalidReply }
        return files
    }

    private func reserve(_ count: Int) throws(Failure) -> NSXPCConnection {
        try state.withLockUnchecked { state -> Result<NSXPCConnection, Failure> in
            guard state.requests < LoomAssetServiceInterface.maxRequests,
                  count <= LoomAssetServiceInterface.maxPendingBytes - state.pendingBytes else { return .failure(.busy) }
            guard DispatchTime.now() >= state.reconnectAfter else { return .failure(.unavailable) }
            let current: NSXPCConnection
            if let connection = state.connection {
                current = connection
            } else {
                guard let created = makeConnection() else { return .failure(.unavailable) }
                created.remoteObjectInterface = LoomAssetServiceInterface.make()
                created.invalidationHandler = { [weak self, weak created] in
                    if let created { self?.invalidate(created, retryDelay: 1) }
                }
                created.interruptionHandler = created.invalidationHandler
                created.resume()
                state.connection = created
                current = created
            }
            state.requests += 1
            state.pendingBytes += count
            return .success(current)
        }.get()
    }

    private func invalidate(_ disconnected: NSXPCConnection, retryDelay: TimeInterval) {
        let owned = state.withLockUnchecked { state in
            guard state.connection === disconnected else { return false }
            state.connection = nil
            state.reconnectAfter = .now() + retryDelay
            return true
        }
        if owned { disconnected.invalidate() }
    }

    private func release(_ count: Int) {
        state.withLockUnchecked { state in
            state.requests -= 1
            state.pendingBytes -= count
        }
    }

    private final class Reply: Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let result = Mutex<Result<Payload, Failure>?>(nil)

        func resolve(_ outcome: Result<Payload, Failure>) {
            let first = result.withLock { result in
                guard result == nil else { return false }
                result = outcome
                return true
            }
            if first { semaphore.signal() }
        }

        func wait(until deadline: DispatchTime) -> Result<Payload, Failure>? {
            guard semaphore.wait(timeout: deadline) == .success else { return nil }
            return result.withLock { $0 }
        }
    }
}
