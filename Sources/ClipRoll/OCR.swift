import Foundation
import Vision

actor OCR {
    static let shared = OCR()

    func read(_ picture: Picture) throws -> String {
        try Task.checkCancellation()
        return try autoreleasepool {
            let image = try picture.render(maxSide: 2800)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = false
            request.preferBackgroundProcessing = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            return String(decoding: text.utf16.prefix(65_536), as: UTF16.self)
        }
    }
}
