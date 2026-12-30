import AppKit
import LoomCore

struct LoomSegmentOption {
    let id: String
    let title: String
    let icon: String

    static func read(_ value: Value) -> [LoomSegmentOption] {
        let values: [Value] = value.asList ?? []
        return values.enumerated().map { index, option in
            if case let .record(fields) = option,
               let id = fields["id"]?.asString, let title = fields["title"]?.asString {
                return LoomSegmentOption(id: id, title: title, icon: fields["icon"]?.asString ?? "")
            }
            return LoomSegmentOption(id: String(index), title: option.text, icon: "")
        }
    }
}

extension SegmentsLayer {
    @MainActor
    func accessibilityItems(view: LoomView, element: Element, parent: AnyObject) -> [LoomSegmentAccessibilityItem] {
        let options = LoomSegmentOption.read(element.style.steps)
        let ids = Set(options.map(\.id))
        accessibilityTabs = accessibilityTabs.filter { ids.contains($0.key) }
        return options.map { option in
            let item = accessibilityTabs[option.id] ?? LoomSegmentAccessibilityItem(id: option.id)
            item.view = view
            item.element = element
            item.setAccessibilityParent(parent)
            accessibilityTabs[option.id] = item
            return item
        }
    }
}

@MainActor
final class LoomSegmentAccessibilityItem: NSAccessibilityElement {
    let id: String
    weak var view: LoomView?
    weak var element: Element?

    init(id: String) {
        self.id = id
        super.init()
    }

    private var options: [LoomSegmentOption] {
        guard let element else { return [] }
        return LoomSegmentOption.read(element.style.steps)
    }

    var index: Int? { options.firstIndex(where: { $0.id == id }) }

    override func isAccessibilityElement() -> Bool { loomAssumeMain(self) { $0.isAccessibilityElementOnMain() } }

    private func isAccessibilityElementOnMain() -> Bool {
        guard let view, let element else { return false }
        return index != nil && view.isMountedAccessibilityRowProxy(element)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { loomAssumeMain(self) { $0.accessibilityRoleOnMain() } }
    private func accessibilityRoleOnMain() -> NSAccessibility.Role? { .radioButton }

    override func accessibilityLabel() -> String? { loomAssumeMain(self) { $0.accessibilityLabelOnMain() } }
    private func accessibilityLabelOnMain() -> String? { options.first(where: { $0.id == id })?.title }

    override func isAccessibilityEnabled() -> Bool { loomAssumeMain(self) { $0.isAccessibilityEnabledOnMain() } }
    private func isAccessibilityEnabledOnMain() -> Bool { element?.style.disabled == false && isAccessibilityElement() }

    override func isAccessibilitySelected() -> Bool { loomAssumeMain(self) { $0.isAccessibilitySelectedOnMain() } }

    private func isAccessibilitySelectedOnMain() -> Bool {
        guard let layer = element?.renderObject as? SegmentsLayer, let index else { return false }
        return layer.isAccessibilitySelected(id: id, index: index)
    }

    override func accessibilityValue() -> Any? { loomAssumeMain(self) { $0.accessibilityValueOnMain() } }
    private func accessibilityValueOnMain() -> Any? { NSNumber(value: isAccessibilitySelected()) }

    override func accessibilityFrame() -> NSRect { loomAssumeMain(self) { $0.accessibilityFrameOnMain() } }

    private func accessibilityFrameOnMain() -> NSRect {
        guard let view, let element, let layer = element.renderObject as? SegmentsLayer, let index else { return .zero }
        let slots = layer.slotFrames
        guard slots.indices.contains(index) else { return .zero }
        return view.screenFrame(element, clipped: false, includesOffscreen: true, relativeRect: slots[index])
    }

    override func accessibilityPerformPress() -> Bool { loomAssumeMain(self) { $0.accessibilityPerformPressOnMain() } }

    private func accessibilityPerformPressOnMain() -> Bool {
        guard isAccessibilityEnabled(), let view, let element, let index,
              let layer = element.renderObject as? SegmentsLayer else { return false }
        view.pickSegment(element, index, changed: index != layer.selectedIndex)
        return true
    }
}
