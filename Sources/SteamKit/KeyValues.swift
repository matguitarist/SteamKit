import Foundation

/// Valve's KeyValues text format, which Steam keeps its files in (libraryfolders.vdf,
/// appmanifest_<id>.acf, loginusers.vdf, config.vdf): quoted keys, each followed by a quoted
/// value or a `{ … }` block.
///
/// The parser never fails. Comments (`//`), bare words, conditions (`[$OSX]`), a byte order
/// mark, CRLF lines and stray braces are skipped or read as Steam reads them; anything cut short
/// keeps what came before.
public indirect enum KeyValues: Sendable, Equatable {
    case text(String)
    case block([(key: String, value: KeyValues)])

    public static func == (a: KeyValues, b: KeyValues) -> Bool {
        switch (a, b) {
        case let (.text(x), .text(y)): x == y
        case let (.block(x), .block(y)): x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: false
        }
    }

    /// The value of the first `key`, ignoring case as Steam does.
    public subscript(_ key: String) -> KeyValues? {
        guard case let .block(pairs) = self else { return nil }
        return pairs.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    /// The text of a value; nil for a block.
    public var string: String? {
        if case let .text(value) = self { return value }
        return nil
    }

    /// The text as a whole number ("4", " 1026 "); nil when it isn't one.
    public var int: Int? { string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }

    /// The text as a 64-bit number (sizes, Steam IDs).
    public var int64: Int64? { string.flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }

    /// The pairs of a block, in file order; empty for a text.
    public var pairs: [(key: String, value: KeyValues)] {
        if case let .block(pairs) = self { return pairs }
        return []
    }

    /// A copy of this block with `key` set: the first pair with that key (any case) replaced,
    /// else a pair added at the end. A text becomes a block.
    public func setting(_ key: String, to value: KeyValues) -> KeyValues {
        var pairs = pairs
        if let index = pairs.firstIndex(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
            pairs[index].value = value
        } else {
            pairs.append((key, value))
        }
        return .block(pairs)
    }

    // MARK: - Reading

    /// The whole text as one block.
    public static func parse(_ text: String) -> KeyValues {
        var parser = Parser(bytes: Array(text.utf8))
        return .block(parser.block(depth: 0))
    }

    /// Raw file bytes as one block; bytes that aren't UTF-8 become U+FFFD.
    public static func parse(_ data: Data) -> KeyValues {
        var parser = Parser(bytes: Array(data))
        return .block(parser.block(depth: 0))
    }

    /// A file's contents as one block; nil when it can't be read. Bytes that aren't UTF-8 become
    /// U+FFFD rather than losing the file.
    public static func read(_ url: URL) -> KeyValues? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }

    // MARK: - Writing

    /// The text Steam would write: tab-indented, quoted, with `\\`, `\"`, `\n`, `\r` and `\t` escaped.
    /// A `.block` at the top writes its pairs; parse(formatted) gives the same value back.
    public var formatted: String {
        var out = ""
        Self.write(pairs, depth: 0, into: &out)
        return out
    }

    private static func write(_ pairs: [(key: String, value: KeyValues)], depth: Int, into out: inout String) {
        let indent = String(repeating: "\t", count: depth)
        for (key, value) in pairs {
            switch value {
            case let .text(text):
                out += "\(indent)\"\(escaped(key))\"\t\t\"\(escaped(text))\"\n"
            case let .block(inner):
                out += "\(indent)\"\(escaped(key))\"\n\(indent){\n"
                write(inner, depth: depth + 1, into: &out)
                out += "\(indent)}\n"
            }
        }
    }

    /// By Unicode scalar, not Character: "\r\n" is one Character and would slip past "\n".
    private static func escaped(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": out.append(contentsOf: #"\\"#.unicodeScalars)
            case "\"": out.append(contentsOf: #"\""#.unicodeScalars)
            case "\n": out.append(contentsOf: #"\n"#.unicodeScalars)
            case "\r": out.append(contentsOf: #"\r"#.unicodeScalars)
            case "\t": out.append(contentsOf: #"\t"#.unicodeScalars)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    // MARK: - Parser

    private struct Parser {
        enum Token { case text(String), open, close }

        let bytes: [UInt8]
        var index = 0

        /// Deeper blocks than this are read as empty, so a hostile file can't exhaust the stack.
        static let maxDepth = 200

        mutating func block(depth: Int) -> [(key: String, value: KeyValues)] {
            var pairs: [(key: String, value: KeyValues)] = []
            while let token = next() {
                switch token {
                case .close:
                    if depth > 0 { return pairs }
                    // A stray brace at the top: skip it and keep reading.
                case .open:
                    // A block with no key: read past it, without going deeper past maxDepth.
                    if depth >= Self.maxDepth {
                        skipBlock()
                    } else {
                        _ = block(depth: depth + 1)
                    }
                case .text(let key):
                    switch next() {
                    case .text(let value)?:
                        pairs.append((key, .text(value)))
                    case .open?:
                        if depth >= Self.maxDepth {
                            skipBlock()
                            pairs.append((key, .block([])))
                        } else {
                            pairs.append((key, .block(block(depth: depth + 1))))
                        }
                    case .close?:
                        // A key with no value ends its block.
                        if depth > 0 { return pairs }
                    case nil:
                        return pairs
                    }
                }
            }
            return pairs
        }

        mutating func skipBlock() {
            var level = 1
            while level > 0, let token = next() {
                if case .open = token { level += 1 }
                if case .close = token { level -= 1 }
            }
        }

        mutating func next() -> Token? {
            while index < bytes.count {
                let byte = bytes[index]
                if Self.isWhitespace(byte) {
                    index += 1
                } else if byte == 0xEF, index + 2 < bytes.count, bytes[index + 1] == 0xBB, bytes[index + 2] == 0xBF {
                    // UTF-8 BOM (U+FEFF)
                    index += 3
                } else if byte == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2F {
                    // // comment
                    index += 2
                    while index < bytes.count, bytes[index] != 0x0A { index += 1 }
                } else if byte == 0x7B { // {
                    index += 1
                    return .open
                } else if byte == 0x7D { // }
                    index += 1
                    return .close
                } else if byte == 0x22 { // "
                    return .text(quoted())
                } else if byte == 0x5B { // [
                    // Conditions such as [$OSX] or [$OSX || $LINUX] belong to the pair before them;
                    // consume from '[' through ']' (stopping on newline if unclosed) as one token.
                    index += 1
                    while index < bytes.count, bytes[index] != 0x5D, bytes[index] != 0x0A, bytes[index] != 0x0D {
                        index += 1
                    }
                    if index < bytes.count, bytes[index] == 0x5D {
                        index += 1
                    }
                } else {
                    return .text(bare())
                }
            }
            return nil
        }

        private static func isWhitespace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0B || byte == 0x0C
        }

        /// A quoted string; \n, \t, \r, \\ and \" are escapes, and any other backslash is kept
        /// as it is (a Windows path written without escapes keeps its backslashes).
        mutating func quoted() -> String {
            index += 1
            let start = index
            var escaped: [UInt8]?
            while index < bytes.count, bytes[index] != 0x22 {
                let byte = bytes[index]
                if byte == 0x5C, index + 1 < bytes.count {
                    if escaped == nil { escaped = Array(bytes[start..<index]) }
                    let next = bytes[index + 1]
                    switch next {
                    case 0x6E: escaped?.append(0x0A) // \n
                    case 0x74: escaped?.append(0x09) // \t
                    case 0x72: escaped?.append(0x0D) // \r
                    case 0x5C, 0x22: escaped?.append(next) // \\ or \"
                    default:
                        escaped?.append(0x5C)
                        escaped?.append(next)
                    }
                    index += 2
                } else {
                    escaped?.append(byte)
                    index += 1
                }
            }
            let result = if let escaped {
                String(decoding: escaped, as: UTF8.self)
            } else {
                String(decoding: bytes[start..<index], as: UTF8.self)
            }
            if index < bytes.count { index += 1 } // the closing quote
            return result
        }

        /// An unquoted word, up to white space, a brace, a quote, a condition, or a comment.
        mutating func bare() -> String {
            let start = index
            while index < bytes.count {
                let byte = bytes[index]
                if Self.isWhitespace(byte) || byte == 0x7B || byte == 0x7D || byte == 0x22 || byte == 0x5B { break }
                if byte == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2F { break }
                index += 1
            }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }
    }
}
