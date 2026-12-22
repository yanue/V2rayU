import Cocoa
import CoreGraphics
import CoreImage

class Scanner {
    enum ScanResult {
        case captureFailed, notFound
        case found(String)
    }

    static func scanQRCodeFromScreen() -> ScanResult {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return .captureFailed }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success, count > 0,
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else {
            return .captureFailed
        }

        var result = ScanResult.notFound
        for display in displays.prefix(Int(count)) {
            guard let image = CGDisplayCreateImage(display) else {
                result = .captureFailed
                continue
            }
            let features = detector.features(in: CIImage(cgImage: image))
            if let uri = firstValidURI(features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }) {
                return .found(uri)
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
