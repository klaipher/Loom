import XCTest
import LoomAudioPayload
@testable import LoomAudio

final class AudioCacheOwnershipTests: XCTestCase {
    func testClipsRemainIndependentAcrossScopes() {
        func transferred<T: Sendable>(_ value: T) -> T { value }
        let clip = LoomAudioClip.mono(name: "pulse", samples: [0.5, -0.5])
        XCTAssertTrue(transferred(clip) === clip)
        let scopes = (0..<32).map { _ in UUID().uuidString }
        DispatchQueue.concurrentPerform(iterations: scopes.count) { index in
            let scope = scopes[index]
            LoomAudioLibrary.hold(scope: scope)
            LoomAudioLibrary.hold(scope: scope)
            LoomAudioLibrary.build(scope: scope, name: clip.name, make: { clip }, async: false) { result in
                XCTAssertTrue(result === clip)
                XCTAssertTrue(LoomAudioLibrary.cached(scope: scope, name: clip.name) === clip)
            }
            LoomAudioLibrary.release(scope: scope)
            XCTAssertTrue(LoomAudioLibrary.cached(scope: scope, name: clip.name) === clip)
            LoomAudioLibrary.release(scope: scope)
            XCTAssertNil(LoomAudioLibrary.cached(scope: scope, name: clip.name))
        }
    }

    func testReplacingPayloadDuringDecodePreservesBothReads() throws {
        let name = UUID().uuidString
        defer { LoomAudioLibrary.unregister(name: name) }
        func payload(_ sample: Float) -> Data {
            LoomAudioPayload(sampleRate: 48_000, channels: 1, frames: 1, samples: [sample]).encoded()
        }
        LoomAudioLibrary.registerPayload(name: name, data: payload(0.25))
        let initial = LoomAudioLibrary.registeredClip(name) { data in
            LoomAudioLibrary.registerPayload(name: name, data: payload(0.75))
            return try? LoomAudioClip(name: name, data: data, limits: .standard)
        }
        XCTAssertEqual(try XCTUnwrap(initial).samples(channel: 0), [0.25])
        let current = try XCTUnwrap(LoomAudioLibrary.registeredClip(name))
        XCTAssertEqual(current.samples(channel: 0), [0.75])
        XCTAssertTrue(LoomAudioLibrary.registeredClip(name) === current)
    }

    func testUnregisterDuringDecodeDiscardsResult() {
        let name = UUID().uuidString
        let data = LoomAudioPayload(sampleRate: 48_000, channels: 1, frames: 1, samples: [0.25]).encoded()
        LoomAudioLibrary.registerPayload(name: name, data: data)
        let result = LoomAudioLibrary.registeredClip(name) { data in
            LoomAudioLibrary.unregister(name: name)
            return try? LoomAudioClip(name: name, data: data, limits: .standard)
        }
        XCTAssertNil(result)
        XCTAssertFalse(LoomAudioLibrary.hasRegistered(name))
    }

    func testReplacingARegisteredClipAndUnregistering() {
        let name = UUID().uuidString
        let clip = LoomAudioClip.mono(name: name, samples: [1])
        LoomAudioLibrary.registerPayload(name: name, data: Data())
        LoomAudioLibrary.register(name: name, clip: clip)
        XCTAssertTrue(LoomAudioLibrary.registeredClip(name) === clip)
        LoomAudioLibrary.unregister(name: name)
        XCTAssertNil(LoomAudioLibrary.registeredClip(name))
        XCTAssertFalse(LoomAudioLibrary.hasRegistered(name))
    }
}
