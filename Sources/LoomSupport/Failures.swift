public import Foundation
import Synchronization
import os

/// Work whose failure does not change what happens next. Each place is written to the log once per launch, with the domain and
/// the code of the error only: descriptions carry paths and names.
public enum LoomFailureLog {
    private static let lines = Mutex(Set<String>())
    private static let limit = 256

    public static func failed(_ what: StaticString, _ error: any Error, file: StaticString = #fileID, line: UInt = #line) {
        let error = error as NSError
        self.record("could not \(what) at \(file):\(line): \(error.domain) \(error.code)")
    }

    /// A value that is always there was not. A debug build stops at the place.
    public static func missing(_ what: StaticString, file: StaticString = #fileID, line: UInt = #line) {
        assertionFailure("\(what) is missing", file: file, line: line)
        self.record("\(what) is missing at \(file):\(line)")
    }

    private static func record(_ line: String) {
        let isNew = self.lines.withLock { lines in
            lines.count < self.limit && lines.insert(line).inserted
        }
        if isNew {
            os.Logger(subsystem: "Loom", category: "failure").error("\(line, privacy: .public)")
        }
    }
}

/// `loomAttempt("close the file") { try handle.close() }`. Where the caller can do something about the failure, use `do`/`catch`.
public func loomAttempt(_ what: StaticString, file: StaticString = #fileID, line: UInt = #line, _ work: () throws -> Void) {
    do {
        try work()
    } catch {
        LoomFailureLog.failed(what, error, file: file, line: line)
    }
}

/// `loomValue("read the file") { try Data(contentsOf: url) }`: the value, or nil with the failure written to the log.
public func loomValue<T>(_ what: StaticString, file: StaticString = #fileID, line: UInt = #line, _ work: () throws -> T) -> T? {
    do {
        return try work()
    } catch {
        LoomFailureLog.failed(what, error, file: file, line: line)
        return nil
    }
}

extension FileManager {
    /// Removes the file or folder. One that is not there is not a failure.
    public func loomRemoveIfPresent(at url: URL, file: StaticString = #fileID, line: UInt = #line) {
        do {
            try self.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            LoomFailureLog.failed("remove a file", error, file: file, line: line)
        }
    }

    /// Creates the folder with its parents when it is not there; a failure is written to the log and shows at the first write.
    public func loomCreateFolder(at url: URL, file: StaticString = #fileID, line: UInt = #line) {
        loomAttempt("create a folder", file: file, line: line) {
            try self.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}
