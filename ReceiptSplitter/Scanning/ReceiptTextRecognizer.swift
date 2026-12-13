//
//  ReceiptTextRecognizer.swift
//  ReceiptSplitter
//
//  Reads the text in receipt photos with Apple's on-device Vision framework
//  and returns it as lines, top to bottom, the way they're printed.
//

import UIKit
import Vision
import ImageIO

enum ReceiptTextRecognizer {

    /// Recognize text in one or more receipt images (e.g. a long receipt scanned
    /// as several pages) and return all lines in order.
    static func recognizeLines(in images: [UIImage]) async throws -> [String] {
        var lines: [String] = []
        for image in images {
            lines += try await recognizeLines(in: image)
        }
        return lines
    }

    static func recognizeLines(in image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        // Vision work is slow, so run it off the main thread
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["en-US"]

                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    continuation.resume(returning: groupIntoLines(observations))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Vision returns separate text boxes, and on receipts the item name and its
    /// price are usually far apart on the same printed row. Group boxes whose
    /// vertical centers line up into one line, ordered left to right.
    private static func groupIntoLines(_ observations: [VNRecognizedTextObservation]) -> [String] {
        struct Box {
            let text: String
            let rect: CGRect   // normalized, origin at bottom-left
        }

        let boxes: [Box] = observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            return Box(text: text, rect: obs.boundingBox)
        }
        // Top of the page first (Vision's y grows upward)
        .sorted { $0.rect.midY > $1.rect.midY }

        var rows: [[Box]] = []
        for box in boxes {
            if let last = rows.last,
               let anchor = last.first,
               abs(anchor.rect.midY - box.rect.midY) < min(anchor.rect.height, box.rect.height) * 0.6 {
                rows[rows.count - 1].append(box)
            } else {
                rows.append([box])
            }
        }

        return rows.map { row in
            row.sorted { $0.rect.minX < $1.rect.minX }
                .map(\.text)
                .joined(separator: "  ")
        }
    }
}

private extension CGImagePropertyOrientation {
    // Photos from the library keep their rotation in UIImage.imageOrientation;
    // Vision needs it so it reads the text upright.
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
