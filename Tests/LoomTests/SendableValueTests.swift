import XCTest
import LoomCore
import LoomCompiler

final class SendableValueTests: XCTestCase {
    private func requireSendable<T: Sendable>(_ value: T) -> T { value }

    func testLibraryDeclarations() {
        let library = LoomLibrary(name: "test", summary: "", functions: [
            LoomFunction("load", kind: .async, access: .user, summary: "")
        ])
        XCTAssertEqual(requireSendable(library).functions.first?.name, "test.load")
        XCTAssertEqual(requireSendable(LoomDocCatalog.cancelTimerEntry).name, "cancel")
    }

    func testRichValueCopy() {
        var run = LoomRun(location: 0, length: 3)
        run.link = "original"
        let spans = LoomParsedSpans(LoomRichText(string: "abc", runs: [run]))
        let value = requireSendable(Value.record(["text": .spans(spans)]))
        run.link = "changed"
        guard case let .record(fields) = value, case let .spans(stored)? = fields["text"] else {
            return XCTFail("Missing text")
        }
        XCTAssertEqual(stored.rich.runs.first?.link, "original")
    }
}
