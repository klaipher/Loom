import AppKit
import LoomSupport
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor
final class WheelGuardTests: XCTestCase {
    private var window: NSWindow?
    private var ignoredOcclusion = false

    private func prepareWheelGuard() {
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
        addTeardownBlock { [self] in
            window?.contentView = nil
            window?.close()
            window = nil
            LoomView.framesIgnoreOcclusion = ignoredOcclusion
        }
    }

    private func pagerSource(_ overlay: String) -> String {
        """
        state page = 0
        ZStack(alignment: .top) {
            Pager(selection: $page) {
                ScrollView { VStack(spacing: 0) { for i in range(30) { Text("a\\(i)").frame(height: 40) } } }.id("p0")
                ScrollView { VStack(spacing: 0) { for i in range(30) { Text("b\\(i)").frame(height: 40) } } }.id("p1")
            }.fillWidth().fillHeight().id("pager")
            \(overlay)
        }.fillWidth().fillHeight()
        """
    }

    private func make(_ source: String) throws -> LoomView {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 330), styleMask: [.borderless], backing: .buffered, defer: false)
        window.prepareLoomTestWindow()
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 400, height: 330))
        view.hostedViewsFollowScroll = true
        window.contentView = view
        self.window = window
        view.updateNow()
        return view
    }

    private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
    private static var clock: UInt64 = 2_000_000_000_000

    private func wheel(dx: CGFloat = 0, dy: Int32 = 0, phase: Int64, ms: UInt64) throws -> NSEvent {
        let x = Int32(saturating: LoomNavigationView.isScrollInverted ? dx : -dx)
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: x, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        cg.timestamp = WheelGuardTests.clock + ms * 1_000_000
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    private func swipe(_ view: LoomView, at p: CGPoint) throws {
        let steps: [(CGFloat, Int64, UInt64)] = [(0, WheelGuardTests.began, 0), (-60, WheelGuardTests.changed, 16), (-60, WheelGuardTests.changed, 32), (-60, WheelGuardTests.changed, 48), (0, WheelGuardTests.ended, 600)]
        for (dx, phase, ms) in steps { view.scrollWheel(with: try wheel(dx: dx, phase: phase, ms: ms), at: p) }
        WheelGuardTests.clock += 10_000_000_000
    }

    private func element(_ view: LoomView, _ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

    private let overStrip = CGPoint(x: 200, y: 20)
    private let overPages = CGPoint(x: 200, y: 200)

    func testASwipeOverABlockingStripDoesNotPageButOverThePagesItDoes() throws {
        prepareWheelGuard()
        let view = try make(pagerSource("Rect().frame(height: 40).fillWidth().blocksPaging().id(\"strip\")"))
        let pager = try element(view, "pager")
        try swipe(view, at: overStrip)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 0)
        XCTAssertEqual(pager.scrollOffset.x, 0)
        XCTAssertNil(try element(view, "p1").renderObject)
        try swipe(view, at: overPages)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
    }

    func testABlockingContainerBlocksPagingOverItsChildren() throws {
        prepareWheelGuard()
        let view = try make(pagerSource("ZStack { Rect().frame(height: 40).fillWidth().id(\"inner\") }.frame(height: 40).fillWidth().blocksPaging().id(\"strip\")"))
        try swipe(view, at: overStrip)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 0)
        try swipe(view, at: overPages)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
    }

    func testWithoutTheModifierOrWithItOffTheStripPages() throws {
        prepareWheelGuard()
        for overlay in ["Rect().frame(height: 40).fillWidth().id(\"strip\")", "Rect().frame(height: 40).fillWidth().blocksPaging(false).id(\"strip\")"] {
            let view = try make(pagerSource(overlay))
            try swipe(view, at: overStrip)
            XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1, overlay)
        }
    }

    func testABlockingViewBelowThePagerDoesNotBlockIt() throws {
        prepareWheelGuard()
        let source = """
        state page = 0
        ZStack(alignment: .top) {
            Rect().frame(height: 40).fillWidth().blocksPaging().id("under")
            Pager(selection: $page) {
                Rect().id("p0")
                Rect().id("p1")
            }.fillWidth().fillHeight().id("pager")
        }.fillWidth().fillHeight()
        """
        let view = try make(source)
        try swipe(view, at: overStrip)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
    }

    func testOnlyADocumentThatUsesTheModifiersTurnsTheGuardsOn() throws {
        prepareWheelGuard()
        let plain = LoomRuntime(document: try LoomCompiler.compile(pagerSource("Rect().frame(height: 40).fillWidth()")))
        XCTAssertFalse(plain.hasBlocksPaging)
        XCTAssertFalse(plain.hasSwallowsScroll)
        let blocking = LoomRuntime(document: try LoomCompiler.compile(pagerSource("Rect().frame(height: 40).fillWidth().blocksPaging()")))
        XCTAssertTrue(blocking.hasBlocksPaging)
        XCTAssertFalse(blocking.hasSwallowsScroll)
        let swallowing = LoomRuntime(document: try LoomCompiler.compile(pagerSource("Rect().frame(height: 40).fillWidth().swallowsScroll()")))
        XCTAssertFalse(swallowing.hasBlocksPaging)
        XCTAssertTrue(swallowing.hasSwallowsScroll)
    }

    func testOnlyTheFlaggedViewBlocksSoTheMarginsAroundItStillPage() throws {
        prepareWheelGuard()
        let overlay = "ZStack { Rect().frame(width: 100, height: 40).blocksPaging().id(\"pill\") }.fillWidth().frame(height: 40).id(\"strip\")"
        let view = try make(pagerSource(overlay))
        try swipe(view, at: CGPoint(x: 200, y: 20))
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 0)
        try swipe(view, at: CGPoint(x: 20, y: 20))
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
    }

    func testTheModifiersSurviveTheBinaryFormat() throws {
        prepareWheelGuard()
        let compiled = try LoomCompiler.compile(pagerSource("Rect().frame(height: 40).fillWidth().blocksPaging().swallowsScroll().id(\"strip\")"))
        let decoded = try Document(data: compiled.encoded())
        XCTAssertEqual(decoded, compiled)
        let view = LoomView(document: decoded, frame: NSRect(x: 0, y: 0, width: 400, height: 330))
        view.updateNow()
        let strip = try element(view, "strip")
        XCTAssertTrue(strip.style.blocksPaging)
        XCTAssertTrue(strip.style.swallowsScroll)
        XCTAssertFalse(try element(view, "pager").style.blocksPaging)
    }

    private func scrollSource(_ overlay: String) -> String {
        """
        ZStack(alignment: .top) {
            ScrollView { VStack(spacing: 0) { for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() } } }.id("list")
            \(overlay)
        }.fillWidth().fillHeight()
        """
    }

    @MainActor
    private func scrollBy(_ view: LoomView, _ dy: Int32, at p: CGPoint) throws {
        view.scrollWheel(with: try wheel(dy: dy, phase: WheelGuardTests.began, ms: 0), at: p)
        for i in 1...4 { view.scrollWheel(with: try wheel(dy: dy, phase: WheelGuardTests.changed, ms: UInt64(clamping: 16 * i)), at: p) }
        view.scrollWheel(with: try wheel(phase: WheelGuardTests.ended, ms: 100), at: p)
        view.layerScrollMotion.flush()
        WheelGuardTests.clock += 10_000_000_000
    }

    @MainActor
    func testAnOverlayThatSwallowsScrollStopsTheWheelOverItOnly() throws {
        prepareWheelGuard()
        let view = try make(scrollSource("Rect().frame(height: 100).fillWidth().onTap {}.swallowsScroll().id(\"cover\")"))
        let list = try element(view, "list")
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertEqual(list.scrollOffset.y, 0)
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 250))
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
    }

    @MainActor
    func testSwallowingAlsoCoversTheChildrenOfTheOverlay() throws {
        prepareWheelGuard()
        let view = try make(scrollSource("ZStack { Text(\"x\").frame(height: 100).fillWidth().id(\"inner\") }.frame(height: 100).fillWidth().swallowsScroll().id(\"cover\")"))
        let list = try element(view, "list")
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertEqual(list.scrollOffset.y, 0)
    }

    @MainActor
    func testAnOverlayWithoutTheModifierOrWithItOffLetsTheWheelThrough() throws {
        prepareWheelGuard()
        for overlay in ["Rect().frame(height: 100).fillWidth().onTap {}.id(\"cover\")", "Rect().frame(height: 100).fillWidth().onTap {}.swallowsScroll(false).id(\"cover\")"] {
            let view = try make(scrollSource(overlay))
            let list = try element(view, "list")
            try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
            XCTAssertGreaterThan(list.scrollOffset.y, 0, overlay)
        }
    }

    func testASwallowingOverlayStopsPagerSwipesUnderIt() throws {
        prepareWheelGuard()
        let view = try make(pagerSource("Rect().frame(height: 400).fillWidth().onTap {}.swallowsScroll().id(\"cover\")"))
        try swipe(view, at: overPages)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 0)
    }

    @MainActor
    func testAnOverlayThatAppearsAndDisappearsFollowsTheCondition() throws {
        prepareWheelGuard()
        let source = """
        state shown = true
        ZStack(alignment: .top) {
            ScrollView { VStack(spacing: 0) { for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() } } }.id("list")
            if shown { Rect().frame(height: 100).fillWidth().onTap {}.swallowsScroll().id("cover") }
        }.fillWidth().fillHeight()
        """
        let view = try make(source)
        let list = try element(view, "list")
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertEqual(list.scrollOffset.y, 0)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
    }

    @MainActor
    func testTheFlagOnTheOverlayRootStopsTheWheelOverAFillSizeChild() throws {
        prepareWheelGuard()
        let overlay = "ZStack { Rect().onTap {}.id(\"material\"); VStack(spacing: 0) { Spacer() }.fillWidth().fillHeight().id(\"content\") }.frame(height: 100).fillWidth().swallowsScroll().id(\"premium\")"
        let view = try make(scrollSource(overlay))
        let list = try element(view, "list")
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertEqual(list.scrollOffset.y, 0)
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 250))
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
    }

    @MainActor
    func testAFlagOnlyOnABackgroundRectIsHiddenByAFillSizeSibling() throws {
        prepareWheelGuard()
        let overlay = "ZStack { Rect().onTap {}.swallowsScroll().id(\"material\"); VStack(spacing: 0) { Spacer() }.fillWidth().fillHeight().id(\"content\") }.frame(height: 100).fillWidth().id(\"premium\")"
        let view = try make(scrollSource(overlay))
        let list = try element(view, "list")
        try scrollBy(view, -40, at: CGPoint(x: 200, y: 50))
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
    }
}
