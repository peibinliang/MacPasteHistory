import Foundation

struct OCRResult: Equatable, Sendable {
    let text: String
    let observationsCount: Int
    let languages: [String]
}

struct OCRTextObservation: Equatable, Sendable {
    let text: String
    let boundingBox: CGRect
    let language: String?
}

enum OCRServiceError: String, Error, Equatable {
    case imageMissing
    case imageDecodeFailed
    case visionFailed
    case noTextFound
}

protocol OCRServicing: Sendable {
    func recognizeText(in imageURL: URL) async throws -> OCRResult
    func recognizeText(in imageData: Data) async throws -> OCRResult
}

extension OCRServicing {
    func recognizeText(in imageData: Data) async throws -> OCRResult {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ocr-\(UUID().uuidString).png")
        do {
            try imageData.write(to: temporaryURL, options: .atomic)
        } catch {
            throw OCRServiceError.imageDecodeFailed
        }
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        return try await recognizeText(in: temporaryURL)
    }
}

protocol OCRRequestExecuting: Sendable {
    func recognizeObservations(in imageURL: URL) async throws -> [OCRTextObservation]
    func recognizeObservations(in imageData: Data) async throws -> [OCRTextObservation]
}

extension OCRRequestExecuting {
    func recognizeObservations(in imageData: Data) async throws -> [OCRTextObservation] {
        try await recognizeObservations(in: URL(fileURLWithPath: "/in-memory.png"))
    }
}
