import CoreGraphics
import Foundation
import PDFKit
import UIKit
import WebKit

nonisolated enum WebpageCaptureError: LocalizedError, Sendable {
    case emptyPage
    case pdfRenderFailed

    var errorDescription: String? {
        switch self {
        case .emptyPage: return "网页尚未加载完成"
        case .pdfRenderFailed: return "整页网页截图生成失败"
        }
    }
}

/// Captures the full scrollable height of a live WKWebView via native PDF snapshot rendering
/// so long articles/docs render crisply at retina resolution without scroll-stitching artifacts.
enum WebpageCaptureEngine {
    @MainActor
    static func captureFullPage(from webView: WKWebView, maxPixelHeight: CGFloat = 18_000) async throws -> UIImage {
        let contentHeight: CGFloat
        if let raw = try? await webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") as? Double,
           raw.isFinite, raw > 100 {
            contentHeight = CGFloat(raw)
        } else {
            contentHeight = max(webView.scrollView.contentSize.height, webView.bounds.height)
        }

        let contentWidth = max(webView.bounds.width, 390)
        guard contentWidth > 10, contentHeight > 10 else {
            throw WebpageCaptureError.emptyPage
        }

        let config = WKPDFConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight)

        let pdfData = try await webView.pdf(configuration: config)
        return try await Task.detached(priority: .userInitiated) {
            try renderPDFToImage(data: pdfData, maxPixelHeight: maxPixelHeight)
        }.value
    }

    nonisolated static func renderPDFToImage(data: Data, maxPixelHeight: CGFloat = 18_000) throws -> UIImage {
        guard let document = PDFDocument(data: data),
              let page = document.page(at: 0) else {
            throw WebpageCaptureError.pdfRenderFailed
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else {
            throw WebpageCaptureError.pdfRenderFailed
        }

        let preferredScale: CGFloat = 2.0
        let scale = min(preferredScale, maxPixelHeight / bounds.height)
        let pixelW = max(1, Int((bounds.width * scale).rounded()))
        let pixelH = max(1, Int((bounds.height * scale).rounded()))

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bytesPerRow: pixelW * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw WebpageCaptureError.pdfRenderFailed
        }

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)

        guard let cg = ctx.makeImage() else {
            throw WebpageCaptureError.pdfRenderFailed
        }
        return UIImage(cgImage: cg)
    }
}
