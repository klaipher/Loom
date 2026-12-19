import Foundation
import LoomUI
import XCTest

final class OverrideReportDateTests: XCTestCase {
    func testReportsUseTheSameWholeSecondUTCFormat() {
        let created = Date(timeIntervalSince1970: 0)
        let updated = Date(timeIntervalSince1970: 86_401.25)
        let record = LoomOverrideRecord(id: "example", base: nil, baseSource: "", source: "", request: "", diff: "", created: created, updated: updated, state: .current)
        XCTAssertEqual(record.report["made"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(record.report["changed"] as? String, "1970-01-02T00:00:01Z")
        XCTAssertEqual(LoomOverrideHistory.reportDate(updated), ISO8601DateFormatter().string(from: updated))
    }
}
