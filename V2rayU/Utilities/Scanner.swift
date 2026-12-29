import Cocoa
import CoreGraphics
import CoreImage
import ScreenCaptureKit

class Scanner {
    enum ScanResult: Equatable {
        case permissionDenied, captureFailed, notFound
        case found(String)
    }

    static func scanQRCodeFromScreen() async -> ScanResult {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return await scan(content.displays) { display in
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                config.showsCursor = false
                return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            }
        } catch {
            return captureError(error)
        }
    }

    private static func captureError(_ error: Error) -> ScanResult {
        let failure = error as NSError
        logger.error("Screen capture failed: \(failure.domain) \(failure.code)")
        return failure.domain == SCStreamErrorDomain && failure.code == SCStreamError.Code.userDeclined.rawValue
            ? .permissionDenied : .captureFailed
    }

    static func scan<Display>(_ displays: [Display], capture: (Display) async throws -> CGImage) async -> ScanResult {
        guard !displays.isEmpty, let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return .captureFailed }
        var result = ScanResult.notFound
        for display in displays {
            do {
                let image = try await capture(display)
                let features = detector.features(in: CIImage(cgImage: image))
                if let uri = firstValidURI(features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }) {
                    return .found(uri)
                }
            } catch {
                result = captureError(error)
                if result == .permissionDenied { return result }
            }
        }
        return result
    }

    static func firstValidURI(_ messages: [String]) -> String? {
        for message in messages {
            let uri = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if supportProtocol(uri: uri), !uri.contains(where: \.isNewline), ImportUri(share_uri: uri).doImport() != nil {
                return uri
            }
        }
        return nil
    }
}
