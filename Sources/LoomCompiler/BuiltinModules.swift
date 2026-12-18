import Foundation
import LoomCore

public enum LoomBuiltinModules {
    public static let names = ["loom:vec3", "loom:vec2", "loom:flight", "loom:wind", "loom:chase", "loom:steer", "loom:weather"]
    private struct Entry {
        let text: String
        var parsed: FileAST? = nil
    }

    private static let cache = loomLocked([String: Entry]())

    public static func text(_ path: String) -> String? {
        guard names.contains(path) else { return nil }
        if let entry = cache.read({ $0[path] }) { return entry.text }
        let name = String(path.dropFirst(5))
        guard let url = LoomCompilerResources.bundle.url(forResource: name, withExtension: "loom", subdirectory: "Docs/modules"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return cache.update { entries in
            if let cached = entries[path] { return cached.text }
            entries[path] = Entry(text: text)
            return text
        }
    }

    static func source(_ path: String) -> LoomModuleSource? {
        text(path).map { LoomModuleSource(id: path, text: $0) }
    }

    static func parsed(_ builtin: LoomModuleSource) throws -> FileAST {
        try cache.update { entries in
            if let file = entries[builtin.id]?.parsed { return file }
            let file = try FileAST.parseModule(builtin.text)
            entries[builtin.id]?.parsed = file
            return file
        }
    }

    static func noFiles(_ path: String, _ importer: String?) throws -> LoomModuleSource {
        throw CompileError(message: "module imports other than loom: modules require a resolver", line: 1, column: 1)
    }
}
