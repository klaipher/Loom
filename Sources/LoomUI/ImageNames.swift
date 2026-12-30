import AppKit
import LoomCore

public enum LoomImageNames {
    final class Entry {
        weak var layer: ImageLayer?
        var theme: LoomTheme

        init(_ layer: ImageLayer, theme: LoomTheme) {
            self.layer = layer
            self.theme = theme
        }
    }

    nonisolated(unsafe) static var watched: [String: Int] = [:]
    nonisolated(unsafe) static var layers: [String: [ObjectIdentifier: Entry]] = [:]

    public static func watch(_ name: String) {
        unsafe watched[name, default: 0] += 1
    }

    public static func unwatch(_ name: String) {
        guard let count = unsafe watched[name] else { return }
        if count > 1 {
            unsafe watched[name] = count - 1
            return
        }
        unsafe watched[name] = nil
        unsafe layers[name] = nil
        ImageLayer.forget([name])
    }

    public static func isWatched(_ name: String) -> Bool {
        unsafe !watched.isEmpty && watched[name] != nil
    }

    static func note(_ layer: ImageLayer, name: String, theme: LoomTheme) {
        if let entry = unsafe layers[name]?[ObjectIdentifier(layer)], entry.layer === layer {
            entry.theme = theme
            return
        }
        unsafe layers[name, default: [:]][ObjectIdentifier(layer)] = Entry(layer, theme: theme)
    }

    public static func invalidate(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { invalidate(names) }
            return
        }
        ImageLayer.forget(names)
        guard names.contains(where: { unsafe layers[$0] != nil }) else { return }
        LoomFrameCommit.deliver { reload(names) }
    }

    private static func reload(_ names: Set<String>) {
        for name in names {
            guard let list = unsafe layers[name] else { continue }
            for (id, entry) in list {
                guard let l = entry.layer, l.superlayer != nil, let e = l.owner, e.renderObject === l, (l.stateImage ?? e.style.image) == name else {
                    unsafe layers[name]?[id] = nil
                    continue
                }
                l.reloadThemed(e, theme: entry.theme)
            }
            if unsafe layers[name]?.isEmpty == true { unsafe layers[name] = nil }
        }
    }

    public static func forget(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        ImageLayer.forget(names)
    }
}

extension ImageLayer {
    static func forget(_ names: Set<String>) {
        unsafe cache.remove { key in
            guard let bar = key.firstIndex(of: "|") else { return names.contains(key) }
            return names.contains(String(key[..<bar]))
        }
        for name in names { unsafe themedNames[name] = nil }
    }
}
