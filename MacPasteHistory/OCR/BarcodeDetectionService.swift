import CoreGraphics
import Foundation
import ImageIO
import Vision

struct DetectedBarcode: Equatable, Sendable, Identifiable {
    let payload: String
    let symbology: String

    var id: String {
        "\(symbology):\(payload)"
    }

    /// Only allow safe http/https URLs to be opened directly in a browser.
    var openableWebURL: URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return url
    }
}

protocol BarcodeDetecting: Sendable {
    func detectBarcodes(in imageData: Data) async -> [DetectedBarcode]
}

final class BarcodeDetectionService: BarcodeDetecting, @unchecked Sendable {
    private let logger = Logger(category: "BarcodeDetectionService")

    func detectBarcodes(in imageData: Data) async -> [DetectedBarcode] {
        let task = Task<[DetectedBarcode], Never>.detached(priority: .userInitiated) {
            guard imageData.isEmpty == false,
                  let source = CGImageSourceCreateWithData(imageData as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return []
            }

            let request = VNDetectBarcodesRequest()
            do {
                try VNImageRequestHandler(cgImage: cgImage).perform([request])
            } catch {
                return []
            }

            var seenPayloads = Set<String>()
            var detected: [DetectedBarcode] = []
            for observation in request.results ?? [] {
                guard let rawValue = observation.payloadStringValue?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      rawValue.isEmpty == false,
                      seenPayloads.insert(rawValue).inserted else {
                    continue
                }
                detected.append(
                    DetectedBarcode(
                        payload: rawValue,
                        symbology: observation.symbology.rawValue
                    )
                )
            }
            return detected
        }

        let results = await task.value
        if results.isEmpty == false {
            logger.info("Detected barcode count in screenshot: \(results.count)")
        }
        return results
    }
}
