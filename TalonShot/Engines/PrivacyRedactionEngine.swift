import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit
import Vision

/// On-device Vision privacy detector (text + faces) & OCR extractor + CoreImage redaction renderer.
nonisolated enum PrivacyRedactionEngine {
    // MARK: - On-Device Vision Detection

    static func detectPrivacyItems(in image: UIImage) throws -> (detections: [PrivacyDetection], ocrLines: [OCRTextLine]) {
        guard let cg = ImageUtilities.normalizedCGImage(from: image) else {
            return ([], [])
        }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])

        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        textRequest.usesLanguageCorrection = true

        let faceRequest = VNDetectFaceRectanglesRequest()

        try handler.perform([textRequest, faceRequest])

        var detections: [PrivacyDetection] = []
        var ocrLines: [OCRTextLine] = []

        if let textObservations = textRequest.results {
            for obs in textObservations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                let rect = flipVisionRect(obs.boundingBox)
                ocrLines.append(OCRTextLine(
                    text: text,
                    confidence: candidate.confidence,
                    normalizedRect: rect
                ))

                let matches = classifySensitiveSubstrings(in: text)
                if matches.isEmpty {
                    detections.append(PrivacyDetection(
                        category: .customText,
                        matchedText: text,
                        normalizedRect: rect,
                        isRedacted: false
                    ))
                } else {
                    for (category, matchedText, range) in matches {
                        let subRect: CGRect
                        if let box = try? candidate.boundingBox(for: range) {
                            subRect = flipVisionRect(box.boundingBox)
                        } else {
                            subRect = rect
                        }
                        detections.append(PrivacyDetection(
                            category: category,
                            matchedText: matchedText,
                            normalizedRect: expandedNormalizedRect(subRect, dx: 0.005, dy: 0.003),
                            isRedacted: true
                        ))
                    }
                }
            }
        }

        if let faceObservations = faceRequest.results {
            for (index, face) in faceObservations.enumerated() {
                let rect = flipVisionRect(face.boundingBox)
                detections.append(PrivacyDetection(
                    category: .face,
                    matchedText: "人脸 #\(index + 1)",
                    normalizedRect: expandedNormalizedRect(rect, dx: 0.012, dy: 0.014),
                    isRedacted: true
                ))
            }
        }

        // Sort top-to-bottom, left-to-right for natural reading & toggling
        ocrLines.sort {
            if abs($0.normalizedRect.minY - $1.normalizedRect.minY) > 0.015 {
                return $0.normalizedRect.minY < $1.normalizedRect.minY
            }
            return $0.normalizedRect.minX < $1.normalizedRect.minX
        }
        detections.sort {
            if $0.isRedacted != $1.isRedacted { return $0.isRedacted && !$1.isRedacted }
            return $0.normalizedRect.minY < $1.normalizedRect.minY
        }

        return (detections, ocrLines)
    }

    static func recognizeTextOnly(in image: UIImage) throws -> [OCRTextLine] {
        guard let cg = ImageUtilities.normalizedCGImage(from: image) else { return [] }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        try handler.perform([request])

        let lines = (request.results ?? []).compactMap { obs -> OCRTextLine? in
            guard let top = obs.topCandidates(1).first else { return nil }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return OCRTextLine(
                text: trimmed,
                confidence: top.confidence,
                normalizedRect: flipVisionRect(obs.boundingBox)
            )
        }
        return lines.sorted {
            if abs($0.normalizedRect.minY - $1.normalizedRect.minY) > 0.015 {
                return $0.normalizedRect.minY < $1.normalizedRect.minY
            }
            return $0.normalizedRect.minX < $1.normalizedRect.minX
        }
    }

    // MARK: - PII Pattern Classifier (Testable Pure Function)

    static func classifySensitiveSubstrings(in text: String) -> [(PrivacyCategory, String, Range<String.Index>)] {
        let patterns: [(PrivacyCategory, String)] = [
            // Chinese mobile numbers (13x-19x, optionally hyphen/space separated) or masked 138****1234
            (.phone, #"(?<!\d)1[3-9]\d[\s\-]?\d{4}[\s\-]?\d{4}(?!\d)|(?<!\d)1[3-9]\d\*{3,4}\d{4}(?!\d)"#),
            // Email addresses
            (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
            // Chinese ID card (18 chars) or Bank card / long account numbers (12-19 digits, optionally grouped by 4)
            (.idOrCard, #"(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)|(?<!\d)(?:\d{4}[\s\-]?){3,4}\d{1,4}(?!\d)"#),
            // Monetary amounts (¥/￥/$ followed by digits, or digits followed by 元/万元)
            (.money, #"[¥￥$]\s*\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?\s*(?:万元|元)"#),
            // WeChat / explicit account handles
            (.handle, #"(?:微信号?|WX|vx|账号|ID)[：:\s]*[A-Za-z0-9_\-]{5,24}|@[A-Za-z0-9_\.]{3,24}"#)
        ]

        var results: [(PrivacyCategory, String, Range<String.Index>)] = []
        var occupiedRanges: [Range<String.Index>] = []
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)

        for (category, pattern) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            for match in regex.matches(in: text, options: [], range: nsRange) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                if occupiedRanges.contains(where: { $0.overlaps(swiftRange) }) { continue }
                occupiedRanges.append(swiftRange)
                results.append((category, String(text[swiftRange]), swiftRange))
            }
        }
        return results
    }

    // MARK: - CoreImage Redaction Rendering

    static func applyRedactions(
        to image: UIImage,
        detections: [PrivacyDetection],
        style: RedactionStyle
    ) -> UIImage {
        let active = detections.filter(\.isRedacted)
        guard !active.isEmpty, let cg = ImageUtilities.normalizedCGImage(from: image) else {
            return image
        }
        return applyRedactionRects(to: cg, normalizedRects: active.map(\.normalizedRect), style: style)
            .map { UIImage(cgImage: $0) } ?? image
    }

    static func applyRedactionRects(
        to cgImage: CGImage,
        normalizedRects: [CGRect],
        style: RedactionStyle
    ) -> CGImage? {
        guard !normalizedRects.isEmpty else { return cgImage }
        let width = cgImage.width
        let height = cgImage.height

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Prepare a filtered copy once when using blur/pixelate so even 30 boxes render in a single pass!
        let filteredCG: CGImage?
        switch style {
        case .solidBlack:
            filteredCG = nil
        case .gaussianBlur:
            filteredCG = makeFilteredCGImage(from: cgImage, style: .gaussianBlur)
        case .pixelate:
            filteredCG = makeFilteredCGImage(from: cgImage, style: .pixelate)
        }

        for norm in normalizedRects {
            let clamped = norm.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard clamped.width > 0.001, clamped.height > 0.001 else { continue }
            // Convert top-left normalized rect to CoreGraphics bottom-left pixel rect
            let pxX = clamped.minX * CGFloat(width)
            let pxW = clamped.width * CGFloat(width)
            let pxH = clamped.height * CGFloat(height)
            let pxY = CGFloat(height) - (clamped.maxY * CGFloat(height))
            let rect = CGRect(x: pxX, y: pxY, width: pxW, height: pxH)
            let radius = min(rect.width, rect.height) * 0.18
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let filteredCG {
                ctx.draw(filteredCG, in: CGRect(x: 0, y: 0, width: width, height: height))
            } else {
                ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0))
                ctx.fill(rect)
            }
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private static func makeFilteredCGImage(from cgImage: CGImage, style: RedactionStyle) -> CGImage? {
        let ciInput = CIImage(cgImage: cgImage)
        let extent = ciInput.extent
        let context = CIContext(options: [.useSoftwareRenderer: false])
        let minDim = min(extent.width, extent.height)

        switch style {
        case .gaussianBlur:
            let radius = max(10.0, min(32.0, Float(minDim) * 0.022))
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = ciInput.clampedToExtent()
            filter.radius = radius
            guard let out = filter.outputImage?.cropped(to: extent) else { return nil }
            return context.createCGImage(out, from: extent)
        case .pixelate:
            let scale = max(12.0, min(40.0, Float(minDim) * 0.024))
            let filter = CIFilter.pixellate()
            filter.inputImage = ciInput.clampedToExtent()
            filter.scale = scale
            guard let out = filter.outputImage?.cropped(to: extent) else { return nil }
            return context.createCGImage(out, from: extent)
        case .solidBlack:
            return nil
        }
    }

    private static func flipVisionRect(_ visionRect: CGRect) -> CGRect {
        CGRect(
            x: visionRect.minX,
            y: 1.0 - visionRect.maxY,
            width: visionRect.width,
            height: visionRect.height
        )
    }

    private static func expandedNormalizedRect(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        rect.insetBy(dx: -dx, dy: -dy)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
