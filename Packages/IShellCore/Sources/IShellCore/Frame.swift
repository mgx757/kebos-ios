import Foundation

public enum Limits {
    public static let version: UInt64 = 1
    /// The largest frame before the device is authenticated.
    public static let preAuthFrame = 4 * 1024
    /// The largest frame after.
    public static let maxFrame = 1024 * 1024
    /// Counters and ids stay below 2^53 so every JSON reader keeps them exact.
    public static let maxCounter: UInt64 = (1 << 53) - 1
    public static let maxInput = 64 * 1024
    /// How many tiers `ready` may list. There are 5; the specification leaves room for more.
    public static let maxTiers = 8
    /// The longest `detail` of an `approval`, in characters.
    public static let maxDetail = 8192
}

public enum FrameError: Error, Equatable {
    /// A length of 0, or over the limit. The connection ends.
    case size
}

/// A frame is a u32 little-endian length, then that many bytes of JSON.
public enum Frame {
    /// The first frame in `buffer`: its payload and how many bytes it took, or
    /// `nil` when more bytes are needed. A bad length is refused as soon as the
    /// four bytes are in, before any data is waited for.
    public static func decode(_ buffer: Data, limit: Int) throws -> (payload: Data, consumed: Int)? {
        let bytes = [UInt8](buffer.prefix(4))
        guard bytes.count == 4 else { return nil }
        let length = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        guard length > 0, length <= limit else { throw FrameError.size }
        guard buffer.count >= 4 + length else { return nil }
        let start = buffer.startIndex + 4
        return (Data(buffer[start ..< start + length]), 4 + length)
    }

    /// The frame for `payload`.
    public static func encode(_ payload: Data) throws -> Data {
        guard !payload.isEmpty, payload.count <= Limits.maxFrame else { throw FrameError.size }
        let length = UInt32(payload.count)
        var out = Data([
            UInt8(length & 0xff),
            UInt8(length >> 8 & 0xff),
            UInt8(length >> 16 & 0xff),
            UInt8(length >> 24 & 0xff),
        ])
        out.append(payload)
        return out
    }
}

/// Collects what the network delivers and hands out whole frames.
public struct FrameBuffer {
    private var data = Data()
    public var limit: Int

    public init(limit: Int = Limits.preAuthFrame) {
        self.limit = limit
    }

    public mutating func append(_ bytes: Data) {
        data.append(bytes)
    }

    /// The next payload, or `nil` if it isn't all here yet.
    public mutating func next() throws -> Data? {
        guard let (payload, consumed) = try Frame.decode(data, limit: limit) else { return nil }
        data = Data(data.dropFirst(consumed))
        return payload
    }
}
