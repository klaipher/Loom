public import Foundation
import Security
public import LoomAssetWire
import LoomServiceSandbox
import os

/// Sendable: everything mutable is behind `state`.
public final class LoomCMSVerifier: NSObject, NSXPCListenerDelegate, LoomCMSVerifierProtocol, @unchecked Sendable {
    private struct State {
        var connections: [ObjectIdentifier: NSXPCConnection] = [:]
        var active = false
    }

    /// The reply block (callable from any thread) and the timeout, carried to the worker queue.
    // Sendable: an XPC reply block may be called from any thread, and DispatchWorkItem is thread-safe.
    private struct Pending: @unchecked Sendable {
        let reply: (Data?) -> Void
        let timeout: DispatchWorkItem
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let worker = DispatchQueue(label: "loom.cms-verifier")
    private let watchdog = DispatchQueue(label: "loom.cms-verifier.watchdog")

    public static func run() -> Never {
        let service = LoomCMSVerifier()
        let listener = NSXPCListener.service()
        listener.delegate = service
        listener.resume()
        exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard LoomServiceSandbox.isActive else { return false }
        let id = ObjectIdentifier(connection)
        let admitted = state.withLockUnchecked { state in
            guard state.connections.count < LoomCMSVerifierInterface.maxRequests else { return false }
            state.connections[id] = connection
            return true
        }
        guard admitted else { return false }
        connection.exportedInterface = LoomCMSVerifierInterface.make()
        connection.exportedObject = self
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.invalidationHandler = { [weak self] in self?.remove(id) }
        connection.resume()
        return true
    }

    private func remove(_ id: ObjectIdentifier) {
        state.withLockUnchecked { _ = $0.connections.removeValue(forKey: id) }
    }

    public func verify(_ signature: Data, digest: Data, certificate: Data, reply: @escaping (Data?) -> Void) {
        guard LoomServiceSandbox.isActive, LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) else {
            reply(nil)
            return
        }
        let started = state.withLockUnchecked { state in
            guard !state.active else { return false }
            state.active = true
            return true
        }
        guard started else { reply(nil); return }
        let timeout = DispatchWorkItem { exit(EXIT_FAILURE) }
        watchdog.asyncAfter(deadline: .now() + LoomCMSVerifierInterface.serviceTimeout, execute: timeout)
        let pending = Pending(reply: reply, timeout: timeout)
        worker.async {
            let record = Self.verifySignature(signature, digest: digest, certificate: certificate)
                ? LoomCMSSignerExtractor.record(signature)?.encoded : nil
            pending.timeout.cancel()
            self.state.withLockUnchecked { $0.active = false }
            pending.reply(record)
        }
    }

    public static func verifySignature(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        guard LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) else { return false }
        var decoder: CMSDecoder?
        guard unsafe CMSDecoderCreate(&decoder) == errSecSuccess, let decoder,
              unsafe signature.withUnsafeBytes({ bytes in
                  guard let address = bytes.baseAddress else { return errSecParam }
                  return unsafe CMSDecoderUpdateMessage(decoder, address, bytes.count)
              }) == errSecSuccess,
              CMSDecoderFinalizeMessage(decoder) == errSecSuccess else { return false }
        var count = 0
        var content: CFData?
        var signer: SecCertificate?
        var trust: SecTrust?
        var status = CMSSignerStatus.unsigned
        return unsafe CMSDecoderGetNumSigners(decoder, &count) == errSecSuccess && count == 1 &&
            CMSDecoderCopyContent(decoder, &content) == errSecSuccess && (content as Data?) == digest &&
            CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, &trust, nil) == errSecSuccess &&
            status == .valid &&
            CMSDecoderCopySignerCert(decoder, 0, &signer) == errSecSuccess &&
            signer.map { SecCertificateCopyData($0) as Data } == certificate
    }
}
