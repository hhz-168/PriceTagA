import ImageIO
import UIKit
import Vision

/// iOS 內建 Vision OCR，完全在裝置端辨識，不上傳照片、不需 AI 服務。
enum PriceOCRService {
    static func recognizeLines(in image: UIImage) async throws -> [RecognizedLine] {
        guard let cgImage = image.cgImage else {
            throw OCRFailure.invalidImage
        }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        return try await withCheckedThrowingContinuation { continuation in
            // completion 與 perform throw 可能都觸發，只允許 resume 一次
            let resumeOnce = ResumeOnce(continuation)
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    resumeOnce.resume(throwing: error)
                    return
                }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines = observations.compactMap { observation -> RecognizedLine? in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    return RecognizedLine(
                        text: candidate.string,
                        height: Double(observation.boundingBox.height)
                    )
                }
                resumeOnce.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // 價格數字不需要語言修正，避免改錯
            request.minimumTextHeight = 0.01
            // 只設定裝置實際支援的語言，避免不支援時整體失敗
            let wanted = [
                "ja-JP", "zh-Hant", "en-US", "ko-KR", "th-TH", "vi-VN",
                "de-DE", "fr-FR", "es-ES", "it-IT",
            ]
            if let supported = try? request.supportedRecognitionLanguages() {
                let filtered = wanted.filter { supported.contains($0) }
                if !filtered.isEmpty {
                    request.recognitionLanguages = filtered
                }
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                } catch {
                    resumeOnce.resume(throwing: error)
                }
            }
        }
    }

    enum OCRFailure: LocalizedError {
        case invalidImage
        var errorDescription: String? { String(localized: "這張照片無法辨識，請換一張再試。") }
    }
}

private final class ResumeOnce {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[RecognizedLine], Error>?

    init(_ continuation: CheckedContinuation<[RecognizedLine], Error>) {
        self.continuation = continuation
    }

    func resume(returning lines: [RecognizedLine]) {
        take()?.resume(returning: lines)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<[RecognizedLine], Error>? {
        lock.lock()
        defer { lock.unlock() }
        let current = continuation
        continuation = nil
        return current
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
