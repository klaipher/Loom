import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor
final class WindowFollowingBackdropTests: XCTestCase {
    private func makeView(_ modifier: String, material: String = "light") throws -> (view: LoomView, window: NSWindow) {
        let source = "VStack { ZStack {}.frame(width: 100, height: 40).backdrop(material: \"\(material)\"\(modifier)).id(\"m\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.trust = .app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock {
            window.contentView = nil
            window.close()
        }
        view.updateNow()
        return (view, window)
    }

    private func material(_ view: LoomView) throws -> LoomMaterial {
        let layer = try XCTUnwrap(view.element(id: "m")?.renderObject as? LoomLayer)
        return try XCTUnwrap(layer.surface?.material)
    }

    func testWarmupCoalescesRequestsAndAllowsImmediateUse() {
        let previous = LoomMaterialTemplates.reduceTransparency
        let saved = LoomMaterialTemplates.templates.update { cache in
            let old = cache
            cache = LoomMaterialTemplates.Cache()
            return old
        }
        defer {
            LoomMaterialTemplates.templates.update { $0 = saved }
            LoomMaterialTemplates.reduceTransparency = previous
        }
        LoomMaterialTemplates.reduceTransparency = { false }
        let light = LoomMaterialKey(material: LoomMaterialTemplates.lightRaw, dark: false)
        let dark = LoomMaterialKey(material: LoomMaterialTemplates.darkRaw, dark: true)
        for _ in 0..<256 {
            LoomMaterialWarmup.warm("light", dark: false)
            LoomMaterialWarmup.warm("dark", dark: true)
        }
        XCTAssertEqual(LoomMaterialTemplates.templates.read { $0.pending }, [light, dark])
        XCTAssertFalse(LoomMaterialTemplates.captured(light))
        let immediate = LoomMaterialTemplates.data(light)
        XCTAssertNotNil(immediate)
        XCTAssertTrue(LoomMaterialTemplates.captured(light))
        let drained = expectation(description: "material warmup")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 3)
        XCTAssertTrue(LoomMaterialTemplates.captured(dark))
        XCTAssertEqual(LoomMaterialTemplates.data(light), immediate)
        LoomMaterialWarmup.warm("light", dark: false)
        LoomMaterialWarmup.warm("dark", dark: true)
        LoomMaterialWarmup.warm("unknown", dark: false)
        let missing = LoomMaterialKey(material: LoomMaterialTemplates.lightRaw, dark: true)
        LoomMaterialTemplates.templates.update { cache in _ = cache.missing.insert(missing) }
        LoomMaterialWarmup.warm("light", dark: true)
        LoomMaterialTemplates.reduceTransparency = { true }
        LoomMaterialWarmup.warm("dark", dark: false)
        XCTAssertTrue(LoomMaterialTemplates.templates.read { $0.pending.isEmpty })
    }

    func testTheInactiveTemplateIsCapturedSeparatelyFromTheActiveOne() throws {
        for raw in [LoomMaterialTemplates.lightRaw, LoomMaterialTemplates.darkRaw, LoomMaterialTemplates.appearanceBasedRaw] {
            let active = LoomMaterialKey(material: raw, dark: false, reduced: false)
            let inactive = LoomMaterialKey(material: raw, dark: false, reduced: false, inactive: true)
            XCTAssertNotEqual(active, inactive)
            XCTAssertNotNil(LoomMaterialTemplates.data(active), "active \(raw)")
            XCTAssertNotNil(LoomMaterialTemplates.data(inactive), "inactive \(raw)")
            XCTAssertNotNil(LoomMaterialTemplates.templates.read { $0.layers[active] })
            XCTAssertNotNil(LoomMaterialTemplates.templates.read { $0.layers[inactive] })
        }
    }

    func testAMaterialWithoutTheFieldIgnoresTheWindowState() throws {
        let (view, _) = try makeView("")
        let m = try material(view)
        XCTAssertFalse(m.followsWindow)
        XCTAssertEqual(m.key?.inactive, false)
        view.renderer.setWindowInactive(true)
        XCTAssertEqual(m.key?.inactive, false)
        view.updateNow()
        XCTAssertEqual(try material(view).key?.inactive, false)
    }

    func testAFollowingMaterialSwitchesTemplatesWhenTheWindowStateChanges() throws {
        let (view, window) = try makeView(", followsWindow: true")
        XCTAssertFalse(window.isKeyWindow)
        let m = try material(view)
        XCTAssertTrue(m.followsWindow)
        XCTAssertEqual(m.key?.inactive, true)
        let inactive = try XCTUnwrap(m.backdrop)
        XCTAssertNotNil(inactive.superlayer)
        view.renderer.setWindowInactive(false)
        XCTAssertEqual(m.key?.inactive, false)
        let active = try XCTUnwrap(m.backdrop)
        XCTAssertFalse(active === inactive)
        XCTAssertNil(inactive.superlayer)
        XCTAssertNotNil(active.superlayer)
        view.renderer.setWindowInactive(false)
        XCTAssertTrue(m.backdrop === active)
        view.renderer.setWindowInactive(true)
        XCTAssertEqual(m.key?.inactive, true)
        XCTAssertFalse(m.backdrop === active)
    }

    func testTheInactiveCloneIsDrawnAndSizedWithTheElement() throws {
        let (view, _) = try makeView(", followsWindow: true")
        let m = try material(view)
        XCTAssertEqual(m.key?.inactive, true)
        let drawn = try XCTUnwrap(m.backdrop)
        XCTAssertNotNil(drawn.superlayer)
        XCTAssertEqual(drawn.bounds.size, CGSize(width: 100, height: 40))
        XCTAssertFalse((drawn.sublayers ?? []).isEmpty)
    }

    func testAnUncapturableInactiveTemplateFallsBackToTheActiveOne() throws {
        let inactiveKey = LoomMaterialKey(material: LoomMaterialTemplates.lightRaw, dark: false, reduced: false, inactive: true)
        let saved = LoomMaterialTemplates.templates.update { cache in
            cache.missing.insert(inactiveKey)
            return cache.layers.removeValue(forKey: inactiveKey)
        }
        defer {
            LoomMaterialTemplates.templates.update { cache in
                cache.missing.remove(inactiveKey)
                cache.layers[inactiveKey] = saved
            }
        }
        let (view, _) = try makeView(", followsWindow: true")
        let m = try material(view)
        XCTAssertEqual(m.key?.inactive, true)
        let drawn = try XCTUnwrap(m.backdrop)
        XCTAssertNotNil(drawn.superlayer)
        XCTAssertEqual(drawn.bounds.size, CGSize(width: 100, height: 40))
    }

    func testWindowStyleMaterialsDropTheDefaultTintWhileInactive() throws {
        let (view, _) = try makeView(", followsWindow: true", material: "window")
        let m = try material(view)
        XCTAssertEqual(m.key?.inactive, true)
        XCTAssertEqual(m.tint.backgroundColor?.alpha, 0)
        view.renderer.setWindowInactive(false)
        XCTAssertEqual(try XCTUnwrap(m.tint.backgroundColor).alpha, 0.2, accuracy: 0.001)
        view.renderer.setWindowInactive(true)
        XCTAssertEqual(m.tint.backgroundColor?.alpha, 0)
    }

    func testAMaterialCreatedWhileTheWindowIsInactiveStartsInactive() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state on = false
        VStack { if on { ZStack {}.frame(width: 100, height: 40).backdrop(material: "light", followsWindow: true).id("m") } }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.trust = .app
        view.updateNow()
        view.renderer.setWindowInactive(true)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertEqual(try material(view).key?.inactive, true)
        view.renderer.setWindowInactive(false)
        XCTAssertEqual(try material(view).key?.inactive, false)
    }

    func testTheViewDerivesTheStateFromItsWindow() throws {
        let (view, window) = try makeView(", followsWindow: true")
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertTrue(view.renderer.windowInactive)
        let borderless = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        borderless.isReleasedWhenClosed = false
        addTeardownBlock {
            borderless.contentView = nil
            borderless.close()
        }
        borderless.contentView = view
        view.syncWindowMaterials()
        XCTAssertFalse(view.renderer.windowInactive)
        XCTAssertEqual(try material(view).key?.inactive, false)
    }

    func testMainAndApplicationNotificationsResyncTheState() throws {
        let (view, window) = try makeView(", followsWindow: true")
        XCTAssertTrue(view.renderer.windowInactive)
        for (name, object) in [(NSWindow.didBecomeMainNotification, window as AnyObject?), (NSWindow.didResignMainNotification, window as AnyObject?), (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil)] {
            view.renderer.setWindowInactive(false)
            NotificationCenter.default.post(name: name, object: object)
            XCTAssertTrue(view.renderer.windowInactive, name.rawValue)
            XCTAssertEqual(try material(view).key?.inactive, true)
        }
    }

    func testARecycledMaterialStopsFollowing() throws {
        let (view, _) = try makeView(", followsWindow: true")
        let m = try material(view)
        XCTAssertEqual(view.renderer.followingMaterials.count, 1)
        view.renderer.recycleMaterial(m)
        XCTAssertEqual(view.renderer.followingMaterials.count, 0)
        XCTAssertFalse(m.followsWindow)
    }

    func testTheKeyIsUnchangedForEveryOtherCaller() {
        let key = LoomMaterialKey(material: LoomMaterialTemplates.appearanceBasedRaw, dark: false, reduced: true)
        XCTAssertFalse(key.inactive)
        XCTAssertEqual(key, LoomMaterialKey(material: LoomMaterialTemplates.appearanceBasedRaw, dark: false, reduced: true, inactive: false))
    }
}
