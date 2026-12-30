import AppKit
import XCTest
@testable import LoomUI

final class MenuReturnKeyTests: XCTestCase {
    private func event(_ key: UInt16 = 36, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: key == 76 ? "\u{3}" : "\r", charactersIgnoringModifiers: key == 76 ? "\u{3}" : "\r", isARepeat: repeatKey, keyCode: key))
    }

    func testNativeReturnLabelsPreserveExactModifiers() {
        XCTAssertEqual(LoomMenuNavigation.returnKeyEquivalent(key: "\r", modifiers: [.command, .shift]), "⇧⌘↩")
        XCTAssertEqual(LoomMenuNavigation.returnKeyEquivalent(key: "\u{3}", modifiers: [.control, .option, .shift, .command]), "⌃⌥⇧⌘⌤")
        XCTAssertEqual(LoomMenuNavigation.returnKeyEquivalent(key: "\r", modifiers: [.capsLock, .numericPad, .function]), "↩")
        XCTAssertNil(LoomMenuNavigation.returnKeyEquivalent(key: "s", modifiers: .command))
    }

    func testReturnAndKeypadEnterFindSameExplicitTarget() throws {
        for key in [UInt16(36), UInt16(76)] {
            for label in ["⇧⌘↩", "⇧⌘⌤"] {
                let entries = [LoomMenuEntry(title: "Ordinary"), LoomMenuEntry(title: "Silent", key: label)]
                XCTAssertEqual(LoomMenuNavigation.returnKeyEquivalent(entries, for: try event(key, [.command, .shift])), 1)
                XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(key, [.command, .shift])), 1)
            }
        }
    }

    func testAdditionalModifiersDoNotMatchOrActivateSelectedRow() throws {
        let entries = [LoomMenuEntry(title: "Ordinary"), LoomMenuEntry(title: "Silent", key: "⇧⌘↩")]
        let combinations: [NSEvent.ModifierFlags] = [[], .command, .shift, [.command, .option], [.command, .shift, .option], [.command, .shift, .control]]
        for flags in combinations {
            XCTAssertNil(LoomMenuNavigation.returnKeyEquivalent(entries, for: try event(36, flags)))
            XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(36, flags)), flags.isEmpty ? 0 : nil)
        }
    }

    func testIrrelevantFlagsDoNotPreventExactTarget() throws {
        let entries = [LoomMenuEntry(title: "Silent", key: "⇧⌘↩")]
        XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: nil, event: try event(76, [.command, .shift, .capsLock, .numericPad, .function])), 0)
    }

    func testDisabledSeparatorInertAndSubmenuEntriesCannotBeShortcutTargets() throws {
        let disabled = LoomMenuEntry(title: "Disabled", enabled: false, key: "⇧⌘↩")
        let separator = LoomMenuEntry(title: "Separator", separator: true, key: "⇧⌘↩")
        var inert = LoomMenuEntry(title: "Inert", key: "⇧⌘↩")
        inert.inert = true
        let submenu = LoomMenuEntry(title: "Submenu", key: "⇧⌘↩", submenu: [LoomMenuEntry(title: "Child")])
        let lazySubmenu = LoomMenuEntry(title: "Lazy", key: "⇧⌘↩", loadSubmenu: { _ in })
        let valid = LoomMenuEntry(title: "Silent", key: "⇧⌘↩")
        let entries = [disabled, separator, inert, submenu, lazySubmenu, valid]
        XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(36, [.command, .shift])), 5)
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(Array(entries.dropLast()), selected: 3, event: try event(36, [.command, .shift])))
    }

    func testFirstEligibleDuplicateWins() throws {
        let entries = [LoomMenuEntry(title: "First", key: "⇧⌘↩"), LoomMenuEntry(title: "Second", key: "⇧⌘↩")]
        XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 1, event: try event(36, [.command, .shift])), 0)
    }

    func testRepeatedShortcutCannotFallThroughToSelection() throws {
        let entries = [LoomMenuEntry(title: "Ordinary"), LoomMenuEntry(title: "Silent", key: "⇧⌘↩")]
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(36, [.command, .shift], repeatKey: true)))
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(76, [.command, .option], repeatKey: true)))
    }

    func testPlainReturnRetainsSelectionAndSubmenuNavigation() throws {
        let entries = [LoomMenuEntry(title: "Ordinary"), LoomMenuEntry(title: "Submenu", submenu: [LoomMenuEntry(title: "Child")])]
        for key in [UInt16(36), UInt16(76)] {
            XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(key)), 0)
            XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 1, event: try event(key)), 1)
            XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: nil, event: try event(key)))
            XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 8, event: try event(key)))
        }
    }

    func testUnmodifiedExplicitReturnStillOverridesSelection() throws {
        let entries = [LoomMenuEntry(title: "Ordinary"), LoomMenuEntry(title: "Default", key: "↩")]
        XCTAssertEqual(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event()), 1)
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(repeatKey: true)))
    }

    func testNonReturnAndKeyUpEventsDoNotSelect() throws {
        let entries = [LoomMenuEntry(title: "Silent", key: "⇧⌘↩")]
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(1, [.command, .shift])))
        XCTAssertNil(LoomMenuNavigation.returnKeySelection(entries, selected: 0, event: try event(36, [.command, .shift], type: .keyUp)))
    }

    func testExistingLetterEquivalentsAndSearchRemainAvailable() throws {
        let entries = [LoomMenuEntry(title: "Copy", key: "⌘C"), LoomMenuEntry(title: "Save", key: "⌘S")]
        XCTAssertEqual(LoomMenuNavigation.keyEquivalent(entries, key: "⌘S"), 1)
        XCTAssertEqual(LoomMenuNavigation.keyEquivalent(for: try event(8, .command)), "⌘C")
        XCTAssertEqual(LoomMenuNavigation.search(entries, query: "sa"), 1)
    }
}
