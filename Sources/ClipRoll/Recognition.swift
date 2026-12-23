import Foundation

enum TextAction: Sendable {
    case copy(String, String)
    case open(String, URL)
}

enum TextKind: String, Sendable {
    case text = "Text", url = "URL", email = "Email", color = "Color", json = "JSON", code = "Code"

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .url: "link"
        case .email: "envelope"
        case .color: "paintpalette"
        case .json: "curlybraces"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }

    static func classify(_ text: String) -> TextKind {
        guard let value = candidate(text) else { return .text }
        if link(value) != nil { return .url }
        if emailAddress(value) != nil { return .email }
        if RGB(value) != nil { return .color }
        if JSONDocument(value, format: false) != nil { return .json }
        return looksLikeCode(value) ? .code : .text
    }

    func actions(for text: String) -> [TextAction] {
        guard self != .text, let value = Self.candidate(text) else { return [] }
        switch self {
        case .text: return []
        case .url:
            guard let (url, host) = Self.link(value) else { return [] }
            return [.open("Open Link", url), .copy("Copy Domain", host)]
        case .email:
            guard let (url, host) = Self.emailAddress(value) else { return [] }
            return [.open("Compose", url), .copy("Copy Domain", host)]
        case .color:
            guard let rgb = RGB(value) else { return [] }
            let hex = String(format: "#%02X%02X%02X", rgb.red, rgb.green, rgb.blue)
            return [.copy("Copy Hex", hex), .copy("Copy RGB", "rgb(\(rgb.red), \(rgb.green), \(rgb.blue))")]
        case .json:
            guard let document = JSONDocument(value, format: true) else { return [] }
            return [.copy("Pretty Print", document.pretty), .copy("Minify", document.compact)]
        case .code:
            guard Self.looksLikeCode(value) else { return [] }
            // Outgrow any backticks in the snippet, preserving its original whitespace.
            var length = 3, run = 0
            for byte in text.utf8 {
                run = byte == UInt8(ascii: "`") ? run + 1 : 0
                length = max(length, run + 1)
            }
            let fence = String(repeating: "`", count: length)
            let newline = text.utf8.last == UInt8(ascii: "\n") ? "" : "\n"
            return [.copy("Copy as Markdown", "\(fence)\n\(text)\(newline)\(fence)")]
        }
    }

    static func swatch(_ text: String) -> (red: Double, green: Double, blue: Double)? {
        guard let value = candidate(text), let rgb = RGB(value) else { return nil }
        return (Double(rgb.red) / 255, Double(rgb.green) / 255, Double(rgb.blue) / 255)
    }

    // Bound work before trimming. Never interpret just a prefix as a complete link or document.
    private static func candidate(_ text: String) -> String? {
        guard text.utf8.count <= 64 * 1024 else { return nil }
        let value = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        return value.isEmpty ? nil : value
    }

    private static func link(_ text: String) -> (URL, String)? {
        guard text.utf8.count <= 8192, text.first == "h" || text.first == "H",
              let parts = URLComponents(string: text, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil, let host = parts.encodedHost,
              let end = parts.rangeOfHost?.upperBound, let string = parts.string, let url = parts.url
        else { return nil }
        if string[end...].hasPrefix(":"), !(1...65535).contains(parts.port ?? 0) { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            var address = in6_addr()
            guard inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1 else { return nil }
        } else if host.allSatisfy({ $0 == "." || $0.isNumber }) {
            var address = in_addr()
            guard inet_pton(AF_INET, host, &address) == 1 else { return nil }
        } else if !validDomain(host) { return nil }
        return (url, host.lowercased())
    }

    private static func emailAddress(_ text: String) -> (URL, String)? {
        // A single plain address, not a mailto URI, display name, or list of recipients.
        guard text.utf8.count <= 254, text.contains("@"),
              let match = text.wholeMatch(of: /([a-zA-Z0-9_+'-]+(?:\.[a-zA-Z0-9_+'-]+)*)@([a-zA-Z0-9.-]+\.[a-zA-Z]{2,63})/),
              match.1.utf8.count <= 64, validDomain(String(match.2)),
              let url = URL(string: "mailto:\(text)", encodingInvalidCharacters: false) else { return nil }
        return (url, match.2.lowercased())
    }

    private static func validDomain(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            $0.first != "-" && $0.last != "-" && $0.wholeMatch(of: /[a-zA-Z0-9-]{1,63}/) != nil
        }
    }

    private static func looksLikeCode(_ text: String) -> Bool {
        let sample = String(decoding: text.utf8.prefix(1024), as: UTF8.self)
        return sample.range(of: ##"""
            (?mx) ^ \h* (?:
                (?: (?:public|private|static|export|async) \h+ )*
                (?: (?:let|var|const) \h+ [\w$]+ (?: \h* : [^=\r\n]+ )? \h* =
                  | (?:func|function|def) \h+ \w+ \h* \(
                  | (?:class|struct|enum|interface|protocol) \h+ \w+ [^\r\n{]* \{
                )
              | (?:print|console\.log|printf) \h* \(
              | (?:if|for|while) \b [^\r\n{]+ \{
              | (?:int|void|bool|double) \h+ \w+ \h* \( [^)]* \) \h* \{
              | import \h+ [A-Z][\w.]* \h* $
              | SELECT \h+ \S .* \h+ FROM \h+ \w+
              | \#!/ | \#include \h* [<"] | ```
            )
            """##, options: .regularExpression) != nil
    }
}

private struct RGB {
    let red, green, blue: UInt8

    init?(_ text: String) {
        guard text.utf8.count <= 64 else { return nil }
        if text.hasPrefix("#") {
            let digits = text.dropFirst()
            guard digits.count == 3 || digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            let hex = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            guard let value = UInt32(hex, radix: 16) else { return nil }
            red = UInt8(value >> 16)
            green = UInt8((value >> 8) & 255)
            blue = UInt8(value & 255)
        } else {
            guard text.hasSuffix(")"), text.prefix(4).lowercased() == "rgb(" else { return nil }
            let body = text.dropFirst(4).dropLast()
            let channels = body.contains(",")
                ? body.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                : body.split(whereSeparator: \.isWhitespace).map(String.init)
            guard channels.count == 3,
                  channels.allSatisfy({ $0.utf8.count <= 3 && $0.allSatisfy(\.isNumber) }),
                  let r = UInt8(channels[0]), let g = UInt8(channels[1]), let b = UInt8(channels[2]) else { return nil }
            (red, green, blue) = (r, g, b)
        }
    }
}

// Validate the JSON grammar but never materialize a dictionary or a floating-point number.
// Both outputs reuse the original scalar slices, including duplicate keys and escape spelling.
private struct JSONDocument {
    private var input: Substring.UnicodeScalarView
    private let format: Bool
    private(set) var pretty = ""
    private(set) var compact = ""

    init?(_ text: String, format: Bool) {
        input = text[...].unicodeScalars
        self.format = format
        guard input.first == "{" || input.first == "[", value(depth: 0), input.isEmpty else { return nil }
    }

    private mutating func value(depth: Int) -> Bool {
        guard let first = input.first else { return false }
        guard first == "{" || first == "[" else { return token() }
        guard depth < 64, token(first) else { return false }
        let close: Unicode.Scalar = first == "{" ? "}" : "]"
        if token(close) { return true }
        let indent = format ? "\n" + String(repeating: "  ", count: depth) : ""
        let childIndent = format ? indent + "  " : ""
        repeat {
            if format { pretty += childIndent }
            if first == "{" {
                guard input.first == "\"", token(), token(":") else { return false }
                if format { pretty += " " }
            }
            guard value(depth: depth + 1) else { return false }
        } while token(",")
        if format { pretty += indent }
        return token(close)
    }

    private mutating func token(_ punctuation: Unicode.Scalar? = nil) -> Bool {
        let start = input
        if let punctuation {
            guard take(punctuation) else { return false }
        } else if take("\"") {
            guard stringBody() else { return false }
        } else if let literal = ["true", "false", "null"].first(where: { input.starts(with: $0.unicodeScalars) }) {
            input.removeFirst(literal.utf8.count)
        } else {
            _ = take("-")
            guard take("0") || digits() else { return false }
            if take("."), !digits() { return false }
            if take("e") || take("E") {
                if !take("+") { _ = take("-") }
                guard digits() else { return false }
            }
        }
        if format {
            let raw = String(start[..<input.startIndex])
            pretty += raw
            compact += raw
        }
        while let c = input.first, c == " " || c == "\t" || c == "\r" || c == "\n" { input.removeFirst() }
        return true
    }

    private mutating func stringBody() -> Bool {
        while let c = input.popFirst() {
            if c == "\"" { return true }
            guard c.value >= 0x20 else { return false }
            if c == "\\" {
                guard let escape = input.popFirst() else { return false }
                if escape == "u" {
                    guard let unit = hexUnit() else { return false }
                    if (0xD800...0xDBFF).contains(unit) {
                        guard take("\\"), take("u"), let low = hexUnit(), (0xDC00...0xDFFF).contains(low) else { return false }
                    } else if (0xDC00...0xDFFF).contains(unit) { return false }
                } else if !"\"\\/bfnrt".unicodeScalars.contains(escape) { return false }
            }
        }
        return false
    }

    private mutating func hexUnit() -> UInt16? {
        let hex = input.prefix(4)
        guard hex.count == 4, hex.allSatisfy({ $0.properties.isASCIIHexDigit }) else { return nil }
        input.removeFirst(4)
        return UInt16(String(hex), radix: 16)
    }

    private mutating func digits() -> Bool {
        let start = input.startIndex
        while let c = input.first, ("0"..."9").contains(c) { input.removeFirst() }
        return input.startIndex != start
    }

    private mutating func take(_ c: Unicode.Scalar) -> Bool {
        guard input.first == c else { return false }
        input.removeFirst()
        return true
    }
}
