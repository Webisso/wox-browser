import Foundation
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct AddressParserTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("  example.com/a?b=c#d ", "https://example.com/a?b=c#d"),
        ("http://example.com", "http://example.com"),
        ("HTTPS://example.com", "HTTPS://example.com"),
        ("localhost:3000/x", "http://localhost:3000/x"),
        ("192.168.1.1", "http://192.168.1.1"),
        ("nas:8080", "http://nas:8080"),
        ("example.com:8443", "https://example.com:8443"),
        ("about:blank", "about:blank"),
    ])
    func addresses(input: String, expected: String) {
        #expect(AddressParser.url(for: input)?.absoluteString == expected)
    }

    @Test(arguments: [
        ("hava durumu", "hava%20durumu"),
        ("c++", "c%2B%2B"),
        ("a&b=c", "a%26b%3Dc"),
        ("şeker", "%C5%9Feker"),
        ("3.14", "3.14"),
        ("site:example.com kedi", "site%3Aexample.com%20kedi"),
        ("ali@example.com", "ali%40example.com"),
        ("javascript:alert(1)", "javascript%3Aalert%281%29"),
        ("merhaba.", "merhaba."),
    ])
    func searches(input: String, query: String) {
        #expect(AddressParser.url(for: input)?.absoluteString == "https://www.google.com/search?q=\(query)")
    }

    @Test func empty() { #expect(AddressParser.url(for: "   ") == nil) }

    @Test func turkishDomain() {
        #expect(AddressParser.url(for: "türkiye.com")?.absoluteString == "https://xn--trkiye-3ya.com")
    }
}
