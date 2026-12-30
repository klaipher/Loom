import Foundation
import zlib

enum TiledCompression {
    static func inflate(_ input: Data, into output: inout Data) -> Int? {
        guard let inputCount = UInt32(exactly: input.count),
              let outputCount = UInt32(exactly: output.count), inputCount > 0, outputCount > 0 else { return nil }
        var stream = unsafe z_stream()
        guard unsafe inflateInit_(&stream, ZLIB_VERSION, Int32(clamping: MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { unsafe inflateEnd(&stream) }
        let status = unsafe input.withUnsafeBytes { source in
            unsafe output.withUnsafeMutableBytes { destination in
                guard let inputStart = unsafe source.bindMemory(to: UInt8.self).baseAddress,
                      let outputStart = unsafe destination.bindMemory(to: UInt8.self).baseAddress else { return Z_STREAM_ERROR }
                unsafe stream.next_in = unsafe UnsafeMutablePointer(mutating: inputStart)
                unsafe stream.avail_in = inputCount
                unsafe stream.next_out = unsafe outputStart
                unsafe stream.avail_out = outputCount
                return unsafe zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, unsafe stream.total_in == inputCount else { return nil }
        return unsafe Int(stream.total_out)
    }
}
