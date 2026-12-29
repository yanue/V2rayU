import Testing
import CoreImage
import ScreenCaptureKit
@testable import V2rayU

struct ScannerTests {
    @Test func distinguishesPermissionDenialFromCaptureFailure() async {
        let denied = await Scanner.scan([1]) { _ in
            throw NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
        }
        #expect(denied == .permissionDenied)
        let failed = await Scanner.scan([1]) { _ in throw NSError(domain: "test", code: -3801) }
        #expect(failed == .captureFailed)
        let empty = await Scanner.scan([Int]()) { _ in throw CancellationError() }
        #expect(empty == .captureFailed)
    }

    @Test func scansAnotherDisplayAfterFailure() async throws {
        let uri = "trojan://secret@one.example:443"
        let generator = try #require(CIFilter(name: "CIQRCodeGenerator"))
        generator.setValue(Data(uri.utf8), forKey: "inputMessage")
        let code = try #require(generator.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let white = CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -40, dy: -40))
        let context = CIContext()
        let image = try #require(context.createCGImage(code.composited(over: white), from: white.extent))
        let blank = try #require(context.createCGImage(white, from: white.extent))
        let noCode = await Scanner.scan([1]) { _ in blank }
        #expect(noCode == .notFound)
        let result = await Scanner.scan([1, 2, 3]) { screen in
            if screen == 1 { throw CancellationError() }
            return screen == 2 ? blank : image
        }
        #expect(result == .found(uri))
    }

    @Test func selectsOnlyFirstValidCode() {
        let first = "trojan://secret@one.example:443"
        let second = "trojan://secret@two.example:443"
        #expect(Scanner.firstValidURI(["https://example.org", "vmess://invalid", first, second]) == first)
        #expect(Scanner.firstValidURI([first + "\n" + second]) == nil)
        #expect(Scanner.firstValidURI([]) == nil)
    }
}
