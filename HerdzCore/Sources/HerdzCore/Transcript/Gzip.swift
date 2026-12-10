import Foundation

/// Reads `gzip -n` output: a 10-byte header, raw DEFLATE, then CRC-32 and the size (mod 2^32), little-endian.
enum Gzip {
    /// The uncompressed bytes, or nil when `data` isn't a plain gzip member or doesn't inflate to its stated size.
    static func inflate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        // Magic, DEFLATE, and no optional header fields (`-n` writes no name; gzip writes no extra or comment).
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8, bytes[3] == 0 else { return nil }
        let body = Data(bytes[10..<(bytes.count - 8)])
        let size = bytes[(bytes.count - 4)...].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if body.count == 2, size == 0 { return Data() }        // an empty input: just the end-of-stream block
        guard let out = try? (body as NSData).decompressed(using: .zlib) as Data,
              UInt32(truncatingIfNeeded: out.count) == size else { return nil }
        return out
    }
}
