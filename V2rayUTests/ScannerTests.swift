import Testing
@testable import V2rayU

struct ScannerTests {
    @Test func selectsOnlyFirstValidCode() {
        let first = "trojan://secret@one.example:443"
        let second = "trojan://secret@two.example:443"
        #expect(Scanner.firstValidURI(["https://example.org", "vmess://invalid", first, second]) == first)
        #expect(Scanner.firstValidURI([first + "\n" + second]) == nil)
        #expect(Scanner.firstValidURI([]) == nil)
    }
}
