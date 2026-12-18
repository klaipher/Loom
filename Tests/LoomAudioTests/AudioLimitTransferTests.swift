import LoomAudioPayload
import XCTest

final class AudioLimitTransferTests: XCTestCase {
    func testChangingAClipLimitDoesNotModifyThePreset() {
        func transfer<T: Sendable>(_ value: T) -> T { value }
        var limits = transfer(LoomAudioLimits.untrusted)
        let seconds = limits.maxSeconds
        limits.maxSeconds = 0
        XCTAssertGreaterThan(seconds, 0)
        XCTAssertEqual(LoomAudioLimits.untrusted.maxSeconds, seconds)
    }
}
