public import Foundation
public import LoomCore

public enum LoomCompilation {
    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        public let line: Int
        public let column: Int
        public let transient: Bool

        public init(message: String, line: Int = 0, column: Int = 0, transient: Bool = false) {
            self.message = message
            self.line = line
            self.column = column
            self.transient = transient
        }

        public var description: String { line > 0 ? "\(line):\(column): \(message)" : message }
    }

    // The three compiler entry points are installed at launch, before any source is compiled, and only read after that.
    // Sendable: installed at launch before any source is compiled, and only read after that.
    nonisolated(unsafe) public static var compile: (String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) = { _, _, _, _ in
        throw Failure(message: "no Loom compiler is installed in this process", transient: true)
    }

    // Sendable: installed at launch before any source is compiled, and only read after that.
    nonisolated(unsafe) public static var compileWithModules: ((String, String?, LoomLibraries?, LoomTrust, LoomModuleResolver?, String?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))?

    // Sendable: installed at launch before any source is compiled, and only read after that.
    nonisolated(unsafe) public static var compileEncoded: ((String, String?, LoomLibraries?, LoomTrust, LoomModuleResolver?, String?) throws -> Data)?

    public static func encoded(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> Data {
        if let compileEncoded = unsafe compileEncoded { return try compileEncoded(source, prelude, libraries, trust, mayImportModules(source) ? modules : nil, sourceID) }
        return try document(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID).encoded()
    }

    public static func sourceMap(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        guard mayImportModules(source), let modules, let compileWithModules = unsafe compileWithModules else { return try unsafe compile(source, prelude, libraries, trust) }
        return try compileWithModules(source, prelude, libraries, trust, modules, sourceID)
    }

    package static func mayImportModules(_ source: String) -> Bool {
        source.contains(".loom") && source.contains("import")
    }

    private final class WarningCapture {
        var warnings: [Failure] = []
    }

    private static let warningKey = "LoomCompilation.warningCapture"

    @_spi(LoomTools) public static func capturingWarnings<T>(_ body: () throws -> T) rethrows -> (T, [Failure]) {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[warningKey]
        let capture = WarningCapture()
        dictionary[warningKey] = capture
        defer { dictionary[warningKey] = previous }
        return (try body(), capture.warnings)
    }

    private static let storedWarnings = loomLocked([Failure]())

    public static var lastWarnings: [Failure] {
        get {
            storedWarnings.read { $0 }
        }
        set {
            if let capture = Thread.current.threadDictionary[warningKey] as? WarningCapture {
                capture.warnings = newValue
                return
            }
            storedWarnings.update { $0 = newValue }
        }
    }

    public static func document(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> Document {
        try sourceMap(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID).document
    }
}
