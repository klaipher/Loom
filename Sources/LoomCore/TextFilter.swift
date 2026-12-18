import Foundation

public enum LoomTextFilter {
    private static let compiled = loomLocked([String: LoomRegex.Program?]())
    private static let capacity = 32

    public static func allows(_ pattern: String, _ replacement: String) -> Bool {
        guard !pattern.isEmpty, !replacement.isEmpty else { return true }
        guard let program = expression(pattern) else { return true }
        guard replacement.utf8.count <= LoomRegex.inputLimit,
              (replacement.utf8.count + 1) * (pattern.utf8.count + 1) <= LoomRegex.workLimit else { return false }
        if LoomRegex.matches(replacement, program: program) { return true }
        guard let last = replacement.last, ["\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"].contains(last) else { return false }
        return LoomRegex.matches(String(replacement.dropLast()), program: program)
    }

    private static func expression(_ pattern: String) -> LoomRegex.Program? {
        if let cached = compiled.read({ $0[pattern] }) { return cached }
        let program = LoomRegex.filter(pattern)
        compiled.update { entries in
            if entries.count >= capacity { entries.removeAll(keepingCapacity: true) }
            entries[pattern] = program
        }
        return program
    }
}
