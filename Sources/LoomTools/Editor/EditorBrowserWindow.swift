public import AppKit

@MainActor
public enum LoomEditorBrowserWindow {
    @discardableResult
    public static func present(title: String, items: [LoomEditorBrowserItem], selected: Int = 0, autosaveName: String = "LoomEditorBrowser", warmCapacity: Int = 4, cacheIdentity: (() -> AnyHashable?)? = nil) -> NSWindow {
        let browser = LoomEditorBrowserView(items: items, selected: selected, warmCapacity: warmCapacity, cacheIdentity: cacheIdentity)
        return EditorDocumentWindow.present(browser, title: title, minimum: NSSize(width: 1020, height: 560), autosaveName: autosaveName) {
            browser.releaseAllEditors()
        }
    }
}
