import XCTest
@testable import LoomUI

// Stored formats: these strings are written to disk and compared with later.
final class FormatPinTests: XCTestCase {
    func testSourceHashIsLowercaseHexSHA256() {
        XCTAssertEqual(LoomOverrideRecord.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(LoomOverrideRecord.sha256(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testSignatureSidecarIsLowercaseHexAndANewline() {
        let signature = Data((0 ..< 32).map { UInt8(clamping: $0 * 8) })
        let text = "0008101820283038404850586068707880889098a0a8b0b8c0c8d0d8e0e8f0f8\n"
        XCTAssertEqual(LoomOverrideSigner.encode(signature), Data(text.utf8))
        XCTAssertEqual(LoomOverrideSigner.decode(Data(text.utf8)), signature)
    }
}
