import Foundation
import Testing
@testable import ClipRoll

struct RecognitionTests {
    @Test func explicitWebLinksKeepTheFullDestination() throws {
        let link = "HTTPS://Docs.Example.org:8443/a%20b?q=x%26y#part"
        let input = " \t\(link)\r\n"
        #expect(TextKind.classify(input) == .url)
        let actions = TextKind.url.actions(for: input)
        try #require(actions.count == 2)
        guard case let .open("Open Link", url) = actions[0],
              case let .copy("Copy Domain", domain) = actions[1] else {
            Issue.record("Expected an open action followed by a domain copy")
            return
        }
        #expect(url.absoluteString == link)
        #expect(domain == "docs.example.org")
        #expect(TextKind.classify("http://localhost:8080/") == .url)
        #expect(TextKind.classify("http://[::1]/") == .url)
        #expect(TextKind.classify("http://127.0.0.1:8000/") == .url)
        #expect(TextKind.email.actions(for: link).isEmpty)
    }

    @Test func composeIsOnlyForOnePlainAddress() throws {
        let input = " First.Last+news@Mail.Example.org\n"
        #expect(TextKind.classify(input) == .email)
        let actions = TextKind.email.actions(for: input)
        try #require(actions.count == 2)
        guard case let .open("Compose", url) = actions[0],
              case let .copy("Copy Domain", domain) = actions[1] else {
            Issue.record("Expected a compose action followed by a domain copy")
            return
        }
        #expect(url.absoluteString == "mailto:First.Last+news@Mail.Example.org")
        #expect(url.query() == nil && url.fragment() == nil)
        #expect(domain == "mail.example.org")
        #expect(TextKind.url.actions(for: input).isEmpty)
    }

    @Test(arguments: [
        "example.org", "//example.org", "https:example.org", "http:///path", "https://",
        "file:///tmp/example", "javascript:alert(1)", "ftp://example.org", "data:text/plain,hi",
        "https://example.org/a b", "https://example.org/%zz", "http://example.org\nhttps://other.org",
        "https://name@example.org/", "https://%FF@example.org/", "https://a%2Fb.org", "https://bad..org", "http://[bad]/",
        "http://example.org:", "http://example.org:65536", "http://123.456.7.8/", "see https://example.org",
        "mailto:a@example.org", "Name <a@example.org>", "a@example.org,other@example.org",
        "a@example.org?subject=hi", "a%0ab@example.org", "a@example.org\r\nb@example.org",
        "a@@example.org", ".a@example.org", "a..b@example.org", "a@-example.org", "a@localhost",
    ])
    func rejectsAmbiguousOrMalformedDestinations(_ input: String) {
        #expect(TextKind.classify(input) == .text)
        #expect(TextKind.url.actions(for: input).isEmpty)
        #expect(TextKind.email.actions(for: input).isEmpty)
    }

    @Test(arguments: [" #F08\n", "#ff0088", "rgb(255,0,136)", "RGB( 255, 0, 136 )", "rgb(255 0 136)"])
    func colorActionsAndSwatchAgree(_ input: String) throws {
        #expect(TextKind.classify(input) == .color)
        #expect(copies(.color, input) == ["#FF0088", "rgb(255, 0, 136)"])
        let color = try #require(TextKind.swatch(input))
        #expect(color.red == 1 && color.green == 0 && color.blue == 136.0 / 255)
    }

    @Test(arguments: [
        "bad", "#GGG", "#12", "#1234", "#11223344", "#12345+", "rgb(1,2)", "rgb(1,2,3,4)",
        "rgb(-1,0,0)", "rgb(256,1,0)", "rgb(0.5,0,0)", "rgb(1,,3)", "rgb(0,0,0) more",
    ])
    func rejectsInvalidOrLossyColors(_ input: String) {
        #expect(TextKind.classify(input) == .text)
        #expect(TextKind.swatch(input) == nil)
        #expect(TextKind.color.actions(for: input).isEmpty)
    }

    @Test func formatsNestedJSONWithoutChangingStrings() {
        let input = #" { "z" : [true, false ,null, { }, [ ] ], "a" : " a, b : [ } \" \\ \/ \n " } "#
        let pretty = #"""
        {
          "z": [
            true,
            false,
            null,
            {},
            []
          ],
          "a": " a, b : [ } \" \\ \/ \n "
        }
        """#
        let compact = #"{"z":[true,false,null,{},[]],"a":" a, b : [ } \" \\ \/ \n "}"#
        for value in [input, pretty, compact] {
            #expect(TextKind.classify(value) == .json)
            #expect(copies(.json, value) == [pretty, compact])
        }
    }

    @Test func preservesJSONTokensEvenWhenFoundationValuesWouldLoseInformation() throws {
        let json = #"[{"x":90071992547409931234567890123456789,"x":-0.0000000000000000000001000,"x":1E+9999},-0,1e-9999,"é","é","A","𝄞"]"#
        #expect(TextKind.classify(json) == .json)
        let values = copies(.json, json)
        try #require(values.count == 2)
        #expect(values[1].utf8.elementsEqual(json.utf8))
        let roundTrip = try #require(copies(.json, values[0]).last)
        #expect(roundTrip.utf8.elementsEqual(json.utf8))
        let escaped = #"["\uD834\uDD1E","\u00e9"]"#
        #expect(copies(.json, escaped).last == escaped)
    }

    @Test(arguments: [
        "null", "42", "true", "\"string\"", "[1,]", "{\"a\":1,}", "[1 2]", "[+1]", "[.1]",
        "[01]", "[1.]", "[1e-]", "[NaN]", "[falsee]", "[null] []", "[{}", "{x:0}", "{\"a\" 1}",
        #"["\q"]"#, #"["\u123"]"#, #"["\uD800"]"#, #"["\uDC00"]"#, "[\"a\nb\"]", "[\"abc]",
    ])
    func onlyCompleteJSONContainersCanBeFormatted(_ input: String) {
        #expect(TextKind.classify(input) == .text)
        #expect(TextKind.json.actions(for: input).isEmpty)
    }

    @Test func codeIsOnlyCopiedAndItsFenceCannotCloseEarly() {
        let code = "    let message = \"```\"\n    print(message)\n"
        #expect(TextKind.classify(code) == .code)
        #expect(copies(.code, code) == ["````\n\(code)````"])
        #expect(copies(.code, "const x = 1;") == ["```\nconst x = 1;\n```"])
        #expect(TextKind.classify("func hello() { print(42) }") == .code)
        #expect(TextKind.classify("def hello():\n    return 42") == .code)
        #expect(TextKind.classify("#!/bin/sh\nexit 0") == .code)
        #expect(TextKind.classify("if ready { run() }") == .code)
        #expect(TextKind.classify("int main(void) { return 0; }") == .code)
        #expect(TextKind.classify("SELECT id FROM items;") == .code)
    }

    @Test func plainTextHasNoActions() {
        for input in ["", " \n\t", "hello", "let me know", "First line\nSecond line", "price: 12; quantity: 3"] {
            #expect(TextKind.classify(input) == .text)
            #expect(TextKind.text.actions(for: input).isEmpty)
            #expect(TextKind.code.actions(for: input).isEmpty)
        }
    }

    @Test func oversizedInputAndNestingFailClosed() {
        let padding = String(repeating: " ", count: 1024 * 1024)
        for (kind, prefix) in [(TextKind.url, "https://example.org"), (.email, "a@example.org"),
                               (.color, "#fff"), (.json, "{}"), (.code, "let x = 1")] {
            let input = prefix + padding
            #expect(TextKind.classify(input) == .text)
            #expect(kind.actions(for: input).isEmpty)
            #expect(TextKind.swatch(input) == nil)
        }
        let deep = String(repeating: "[", count: 2000) + String(repeating: "]", count: 2000)
        #expect(TextKind.classify(deep) == .text)
        #expect(TextKind.json.actions(for: deep).isEmpty)
    }

    private func copies(_ kind: TextKind, _ input: String) -> [String] {
        kind.actions(for: input).compactMap { action in
            guard case let .copy(label, value) = action else {
                Issue.record("Expected only copy actions")
                return nil
            }
            #expect(!label.isEmpty)
            return value
        }
    }
}
