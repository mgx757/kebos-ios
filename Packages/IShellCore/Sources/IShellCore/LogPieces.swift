import Foundation

/// A run's log, read from the PC in signed pieces. Each piece costs one Face ID, so the
/// phone asks for the end of the log first (what a person wants) and earlier pieces only
/// on request.
public struct LogPieces: Equatable, Sendable {
    /// The most one `logs.read` may ask for.
    public static let maxChunk: UInt32 = 256 * 1024

    public private(set) var pieces: [(offset: UInt64, data: Data)] = []
    /// The size the PC reported for the run when the list was read.
    public let size: UInt64

    public init(size: UInt64) { self.size = size }

    public static func == (a: LogPieces, b: LogPieces) -> Bool {
        a.size == b.size && a.pieces.count == b.pieces.count
            && zip(a.pieces, b.pieces).allSatisfy { $0.offset == $1.offset && $0.data == $1.data }
    }

    /// The first piece to ask for: the last `maxChunk` bytes.
    public var firstRequest: (offset: UInt64, length: UInt32) {
        let start = size > UInt64(Self.maxChunk) ? size - UInt64(Self.maxChunk) : 0
        return (start, UInt32(min(size - start, UInt64(Self.maxChunk))).clampedToAtLeastOne)
    }

    /// Where the text starts in the file.
    public var start: UInt64 { pieces.first?.offset ?? size }

    /// The piece before the ones held, or `nil` at the start of the file.
    public var earlierRequest: (offset: UInt64, length: UInt32)? {
        guard let first = pieces.first, first.offset > 0 else { return nil }
        let begin = first.offset > UInt64(Self.maxChunk) ? first.offset - UInt64(Self.maxChunk) : 0
        return (begin, UInt32(first.offset - begin))
    }

    /// The piece that follows the last one, for a run that kept writing.
    public var laterRequest: (offset: UInt64, length: UInt32)? {
        guard let last = pieces.last else { return nil }
        return (last.offset + UInt64(last.data.count), Self.maxChunk)
    }

    /// Keeps a piece that joins the ones held (it ends where the first starts, or starts
    /// where the last ends). Anything else is dropped. Whether it was kept.
    @discardableResult
    public mutating func add(offset: UInt64, data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        if pieces.isEmpty {
            pieces = [(offset, data)]
            return true
        }
        if let first = pieces.first, offset + UInt64(data.count) == first.offset {
            pieces.insert((offset, data), at: 0)
            return true
        }
        if let last = pieces.last, offset == last.offset + UInt64(last.data.count) {
            pieces.append((offset, data))
            return true
        }
        return false
    }

    /// What a person reads: the pieces joined, without terminal escape sequences, and
    /// without the first line when the text starts in the middle of the file (it
    /// would be cut).
    public var text: String {
        var bytes = Data()
        for piece in pieces { bytes.append(piece.data) }
        // A piece can begin in the middle of a character.
        var body = bytes[...]
        while let byte = body.first, byte & 0xC0 == 0x80 { body = body.dropFirst() }
        var text = LogText.clean(String(decoding: body, as: UTF8.self))
        if start > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}

private extension UInt32 {
    var clampedToAtLeastOne: UInt32 { Swift.max(self, 1) }
}

/// Run logs keep the raw bytes of a terminal. A phone shows text, so the escape
/// sequences that move the cursor or set a colour go, and so do other control characters.
public enum LogText {
    public static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        var pending = scalars.next()
        while let scalar = pending {
            pending = scalars.next()
            switch scalar {
            case "\u{1B}":
                // CSI: ESC [ ... final byte @ to ~. OSC: ESC ] ... BEL or ESC \.
                // Anything else after ESC is a two-character sequence.
                guard let kind = pending else { break }
                pending = scalars.next()
                if kind == "[" {
                    while let c = pending {
                        pending = scalars.next()
                        if (0x40 ... 0x7E).contains(c.value) { break }
                    }
                } else if kind == "]" {
                    while let c = pending {
                        pending = scalars.next()
                        if c == "\u{07}" { break }
                        if c == "\u{1B}" {
                            if pending == "\\" { pending = scalars.next() }
                            break
                        }
                    }
                }
            case "\r":
                // CRLF is one line break; a lone CR (a progress line redrawn) is dropped.
                continue
            case "\n", "\t":
                out.append(scalar)
            default:
                if scalar.value >= 0x20, scalar.value != 0x7F, !(0x80 ... 0x9F).contains(scalar.value) {
                    out.append(scalar)
                }
            }
        }
        return String(out)
    }
}
