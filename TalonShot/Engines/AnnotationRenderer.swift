import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit

/// High-resolution compositor for pro screenshot annotations:
/// Spotlight, Loupe magnifier, Numbered Step Badges, Arrows, Shapes, Highlighter, Freehand Mosaic, Text, and Watermarks.
nonisolated enum AnnotationRenderer {
    static func render(
        base image: UIImage,
        annotations: [AnnotationItem],
        watermark: WatermarkConfig = WatermarkConfig()
    ) -> UIImage {
        let hasWork = !annotations.isEmpty || (watermark.layout != .none && !watermark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        guard hasWork, let cg = ImageUtilities.normalizedCGImage(from: image) else {
            return image
        }

        let width = cg.width
        let height = cg.height
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false

        // Precompute pixelated copy only if a freehand mosaic brush stroke exists
        let hasMosaic = annotations.contains { $0.kind == .mosaicBrush }
        let mosaicImage: UIImage? = hasMosaic ? makeMosaicUIImage(from: cg) : nil
        let baseUIImage = UIImage(cgImage: cg)

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            let fullRect = CGRect(origin: .zero, size: size)
            baseUIImage.draw(in: fullRect)

            // 1. Freehand mosaic strokes first (so arrows/labels stay crisp on top)
            for item in annotations where item.kind == .mosaicBrush {
                drawMosaicBrush(item, in: ctx, size: size, mosaicImage: mosaicImage)
            }

            // 2. Spotlights (dim everything outside all spotlight cutouts combined)
            let spotlights = annotations.filter { $0.kind == .spotlight }
            if !spotlights.isEmpty {
                drawSpotlights(spotlights, in: ctx, size: size)
            }

            // 3. Highlighter, shapes, arrows, badges, text
            for item in annotations {
                switch item.kind {
                case .mosaicBrush, .spotlight, .loupe:
                    continue
                case .highlighter:
                    drawHighlighter(item, in: ctx, size: size)
                case .rectangle:
                    drawRectangle(item, in: ctx, size: size)
                case .ellipse:
                    drawEllipse(item, in: ctx, size: size)
                case .arrow:
                    drawArrow(item, in: ctx, size: size)
                case .stepBadge:
                    drawStepBadge(item, in: ctx, size: size)
                case .text:
                    drawTextLabel(item, in: ctx, size: size)
                }
            }

            // 4. Loupes (magnifiers render on top so zoomed details pop clearly)
            for item in annotations where item.kind == .loupe {
                drawLoupe(item, baseImage: baseUIImage, in: ctx, size: size)
            }

            // 5. Watermark
            drawWatermark(watermark, in: ctx, size: size)
        }
    }

    // MARK: - Individual Drawing Primitives (UIKit top-left coordinates)

    private static func denormalize(_ p: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: p.x * size.width, y: p.y * size.height)
    }

    private static func denormalize(_ r: CGRect, size: CGSize) -> CGRect {
        CGRect(
            x: r.minX * size.width,
            y: r.minY * size.height,
            width: r.width * size.width,
            height: r.height * size.height
        )
    }

    private static func drawSpotlights(_ items: [AnnotationItem], in ctx: CGContext, size: CGSize) {
        let fullRect = CGRect(origin: .zero, size: size)
        let dimPath = UIBezierPath(rect: fullRect)
        var frames: [CGRect] = []
        for item in items {
            let rect = denormalize(item.normalizedRect, size: size)
            guard rect.width >= 4, rect.height >= 4 else { continue }
            let radius = min(rect.width, rect.height) * 0.12
            dimPath.append(UIBezierPath(roundedRect: rect, cornerRadius: radius))
            frames.append(rect)
        }
        guard !frames.isEmpty else { return }

        ctx.saveGState()
        dimPath.usesEvenOddFillRule = true
        ctx.addPath(dimPath.cgPath)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.56))
        ctx.fillPath(using: .evenOdd)

        let borderW = max(2.5, min(size.width, size.height) * 0.004)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
        ctx.setLineWidth(borderW)
        for rect in frames {
            let radius = min(rect.width, rect.height) * 0.12
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawLoupe(_ item: AnnotationItem, baseImage: UIImage, in ctx: CGContext, size: CGSize) {
        let center = denormalize(item.start, size: size)
        let edge = denormalize(item.end, size: size)
        let dist = hypot(edge.x - center.x, edge.y - center.y)
        let defaultRadius = min(size.width, size.height) * 0.14
        let radius = max(min(size.width, size.height) * 0.06, min(min(size.width, size.height) * 0.30, dist > 12 ? dist : defaultRadius))
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let zoom = max(1.5, min(4.0, item.loupeZoom))

        // Drop shadow under lens
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: radius * 0.08), blur: radius * 0.24, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: circleRect)
        ctx.restoreGState()

        // Zoomed image inside circular clip
        ctx.saveGState()
        ctx.addEllipse(in: circleRect)
        ctx.clip()
        let scaledW = size.width * zoom
        let scaledH = size.height * zoom
        let drawOrigin = CGPoint(
            x: center.x - center.x * zoom,
            y: center.y - center.y * zoom
        )
        baseImage.draw(in: CGRect(origin: drawOrigin, size: CGSize(width: scaledW, height: scaledH)))
        ctx.restoreGState()

        // Crisp ring border
        let ringW = max(4, radius * 0.065)
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96))
        ctx.setLineWidth(ringW)
        ctx.strokeEllipse(in: circleRect.insetBy(dx: ringW * 0.35, dy: ringW * 0.35))

        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(max(2, ringW * 0.42))
        ctx.strokeEllipse(in: circleRect)
        ctx.restoreGState()
    }

    private static func drawRectangle(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let rect = denormalize(item.normalizedRect, size: size)
        guard rect.width >= 2, rect.height >= 2 else { return }
        let lineW = max(3, min(size.width, size.height) * item.lineWidthRatio)
        let radius = min(rect.width, rect.height) * 0.08
        ctx.saveGState()
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(lineW)
        ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawEllipse(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let rect = denormalize(item.normalizedRect, size: size)
        guard rect.width >= 2, rect.height >= 2 else { return }
        let lineW = max(3, min(size.width, size.height) * item.lineWidthRatio)
        ctx.saveGState()
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(lineW)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    private static func drawHighlighter(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let rect = denormalize(item.normalizedRect, size: size)
        guard rect.width >= 2, rect.height >= 2 else { return }
        ctx.saveGState()
        ctx.setFillColor(CGColor(srgbRed: item.color.r, green: item.color.g, blue: item.color.b, alpha: 0.34))
        let radius = min(rect.width, rect.height) * 0.22
        ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawArrow(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let start = denormalize(item.start, size: size)
        let end = denormalize(item.end, size: size)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 8 else { return }

        let lineW = max(4, min(size.width, size.height) * item.lineWidthRatio)
        let headLen = max(lineW * 3.2, min(length * 0.38, lineW * 4.5))
        let headWidth = headLen * 0.72
        let angle = atan2(dy, dx)

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (headLen * 0.78),
            y: end.y - sin(angle) * (headLen * 0.78)
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.25))
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setFillColor(item.color.cgColor)
        ctx.setLineWidth(lineW)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let leftWing = CGPoint(
            x: end.x - cos(angle) * headLen + sin(angle) * (headWidth * 0.5),
            y: end.y - sin(angle) * headLen - cos(angle) * (headWidth * 0.5)
        )
        let rightWing = CGPoint(
            x: end.x - cos(angle) * headLen - sin(angle) * (headWidth * 0.5),
            y: end.y - sin(angle) * headLen + cos(angle) * (headWidth * 0.5)
        )
        ctx.move(to: end)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawStepBadge(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let center = denormalize(item.start, size: size)
        let radius = max(18, min(size.width, size.height) * 0.032)
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30))
        ctx.setFillColor(item.color.cgColor)
        ctx.fillEllipse(in: circle)

        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.setLineWidth(max(2.5, radius * 0.14))
        ctx.strokeEllipse(in: circle)
        ctx.restoreGState()

        let text = "\(item.badgeNumber)" as NSString
        let font = UIFont.systemFont(ofSize: radius * 1.15, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let textSize = text.size(withAttributes: attrs)
        let textRect = CGRect(
            x: center.x - textSize.width / 2,
            y: center.y - textSize.height / 2,
            width: textSize.width,
            height: textSize.height
        )
        text.draw(in: textRect, withAttributes: attrs)
    }

    private static func drawTextLabel(_ item: AnnotationItem, in ctx: CGContext, size: CGSize) {
        let trimmed = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let anchor = denormalize(item.start, size: size)
        let fontSize = max(20, min(size.width, size.height) * 0.036)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let nsText = trimmed as NSString
        let textSize = nsText.size(withAttributes: attrs)
        let padX = fontSize * 0.55
        let padY = fontSize * 0.32
        let pillRect = CGRect(
            x: max(8, min(size.width - textSize.width - padX * 2 - 8, anchor.x - (textSize.width + padX * 2) / 2)),
            y: max(8, min(size.height - textSize.height - padY * 2 - 8, anchor.y - (textSize.height + padY * 2) / 2)),
            width: textSize.width + padX * 2,
            height: textSize.height + padY * 2
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28))
        ctx.setFillColor(item.color.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height * 0.30).cgPath)
        ctx.fillPath()
        ctx.restoreGState()

        nsText.draw(
            in: CGRect(x: pillRect.minX + padX, y: pillRect.minY + padY, width: textSize.width, height: textSize.height),
            withAttributes: attrs
        )
    }

    private static func drawMosaicBrush(_ item: AnnotationItem, in ctx: CGContext, size: CGSize, mosaicImage: UIImage?) {
        let pts = item.points.isEmpty ? [item.start, item.end] : item.points
        guard !pts.isEmpty else { return }
        let strokeW = max(18, min(size.width, size.height) * max(0.035, item.lineWidthRatio * 4.5))
        let path = CGMutablePath()
        let first = denormalize(pts[0], size: size)
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
        } else {
            for p in pts.dropFirst() {
                path.addLine(to: denormalize(p, size: size))
            }
        }
        let stroked = path.copy(strokingWithWidth: strokeW, lineCap: .round, lineJoin: .round, miterLimit: 2)
        ctx.saveGState()
        ctx.addPath(stroked)
        ctx.clip()
        if let mosaicImage {
            mosaicImage.draw(in: CGRect(origin: .zero, size: size))
        } else {
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        ctx.restoreGState()
    }

    private static func drawWatermark(_ config: WatermarkConfig, in ctx: CGContext, size: CGSize) {
        let trimmed = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.layout != .none, !trimmed.isEmpty else { return }

        let baseSide = min(size.width, size.height)
        let uiColor = UIColor(
            red: config.color.r,
            green: config.color.g,
            blue: config.color.b,
            alpha: max(0.08, min(0.85, config.opacity))
        )

        switch config.layout {
        case .none:
            return
        case .bottomRight:
            let fontSize = max(18, baseSide * 0.030)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: uiColor
            ]
            let ns = trimmed as NSString
            let tSize = ns.size(withAttributes: attrs)
            let margin = max(18, baseSide * 0.032)
            let rect = CGRect(
                x: size.width - tSize.width - margin,
                y: size.height - tSize.height - margin,
                width: tSize.width,
                height: tSize.height
            )
            ns.draw(in: rect, withAttributes: attrs)

        case .tiled:
            let fontSize = max(20, baseSide * 0.034)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: uiColor
            ]
            let ns = trimmed as NSString
            let tSize = ns.size(withAttributes: attrs)
            let stepX = max(tSize.width + baseSide * 0.16, baseSide * 0.34)
            let stepY = max(tSize.height + baseSide * 0.16, baseSide * 0.26)

            ctx.saveGState()
            let diagonal = hypot(size.width, size.height)
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: -.pi / 6)
            var y = -diagonal * 0.65
            var rowIdx = 0
            while y < diagonal * 0.65 {
                let offsetX = (rowIdx % 2 == 0) ? 0.0 : stepX * 0.5
                var x = -diagonal * 0.65 + offsetX
                while x < diagonal * 0.65 {
                    ns.draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                    x += stepX
                }
                y += stepY
                rowIdx += 1
            }
            ctx.restoreGState()
        }
    }

    private static func makeMosaicUIImage(from cgImage: CGImage) -> UIImage? {
        let ciInput = CIImage(cgImage: cgImage)
        let extent = ciInput.extent
        let filter = CIFilter.pixellate()
        filter.inputImage = ciInput.clampedToExtent()
        filter.scale = max(14, min(38, Float(min(extent.width, extent.height)) * 0.025))
        guard let out = filter.outputImage?.cropped(to: extent) else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let outCG = context.createCGImage(out, from: extent) else { return nil }
        return UIImage(cgImage: outCG)
    }
}
