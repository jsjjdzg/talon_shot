import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit

/// Renders device mockups ("套壳"), social media aspect-ratio frames, and multi-screenshot group collages.
nonisolated enum MockupRenderer {
    static func renderMockup(image: UIImage, config: MockupConfig) -> UIImage {
        guard config.enabled, let cg = ImageUtilities.normalizedCGImage(from: image) else {
            return image
        }

        let srcW = CGFloat(cg.width)
        let srcH = CGFloat(cg.height)
        guard srcW > 1, srcH > 1 else { return image }

        let hasBezel = config.frameStyle == .iPhoneTitanium || config.frameStyle == .iPhoneMidnight
        let bezelThickness = hasBezel ? max(16, min(srcW, srcH) * 0.034) : 0
        let framedW = srcW + bezelThickness * 2
        let framedH = srcH + bezelThickness * 2

        let pad = max(36, min(framedW, framedH) * CGFloat(max(0.03, min(0.24, config.paddingRatio))))
        let captionSpace: CGFloat = config.captionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? 0
            : max(60, min(framedW, framedH) * 0.11)

        var canvasW = framedW + pad * 2
        var canvasH = framedH + pad * 2 + captionSpace

        if let targetRatio = config.aspectPreset.aspectRatio {
            let currentRatio = canvasW / canvasH
            if currentRatio < targetRatio {
                canvasW = canvasH * targetRatio
            } else {
                canvasH = canvasW / targetRatio
            }
        }

        // Guard max output dimension for very long screenshots inside mockups
        let maxSide: CGFloat = 4096
        let scaleDown = min(1.0, maxSide / max(canvasW, canvasH))
        let outW = max(1, Int((canvasW * scaleDown).rounded()))
        let outH = max(1, Int((canvasH * scaleDown).rounded()))
        let outSize = CGSize(width: outW, height: outH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let srcUI = UIImage(cgImage: cg)
        let blurredBG: UIImage? = config.background == .blurredSelf ? makeBlurredBackground(from: cg) : nil

        let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
        return renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            drawBackground(config.background, blurredSelf: blurredBG, in: ctx, size: outSize)

            let scaledFramedW = framedW * scaleDown
            let scaledFramedH = framedH * scaleDown
            let scaledBezel = bezelThickness * scaleDown
            let scaledCaption = captionSpace * scaleDown

            let frameX = (outSize.width - scaledFramedW) / 2
            let frameY = (outSize.height - scaledCaption - scaledFramedH) / 2 + scaledCaption
            let frameRect = CGRect(x: frameX, y: frameY, width: scaledFramedW, height: scaledFramedH)
            let screenRect = frameRect.insetBy(dx: scaledBezel, dy: scaledBezel)

            let screenCorner: CGFloat
            switch config.frameStyle {
            case .none:
                screenCorner = 0
            case .cleanCard:
                screenCorner = min(screenRect.width, screenRect.height) * CGFloat(config.cornerRadiusRatio)
            case .iPhoneTitanium, .iPhoneMidnight:
                screenCorner = min(screenRect.width, screenRect.height) * 0.088
            }
            let outerCorner = screenCorner + scaledBezel * 0.72

            // Ground shadow
            if config.frameStyle != .none && config.shadowStrength > 0.01 {
                ctx.saveGState()
                let blur = max(12, min(outSize.width, outSize.height) * 0.045)
                ctx.setShadow(
                    offset: CGSize(width: 0, height: blur * 0.42),
                    blur: blur,
                    color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: min(0.75, config.shadowStrength))
                )
                ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1))
                ctx.addPath(UIBezierPath(roundedRect: frameRect, cornerRadius: outerCorner).cgPath)
                ctx.fillPath()
                ctx.restoreGState()
            }

            // Optional iPhone titanium / midnight metallic outer chassis
            if hasBezel {
                let outerColor: CGColor = config.frameStyle == .iPhoneTitanium
                    ? CGColor(srgbRed: 0.44, green: 0.45, blue: 0.48, alpha: 1)
                    : CGColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1)
                let innerColor = CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1)

                ctx.saveGState()
                ctx.setFillColor(outerColor)
                ctx.addPath(UIBezierPath(roundedRect: frameRect, cornerRadius: outerCorner).cgPath)
                ctx.fillPath()

                // Inner black glass bezel
                let innerBezelRect = frameRect.insetBy(dx: scaledBezel * 0.24, dy: scaledBezel * 0.24)
                ctx.setFillColor(innerColor)
                ctx.addPath(UIBezierPath(roundedRect: innerBezelRect, cornerRadius: max(0, outerCorner - scaledBezel * 0.2)).cgPath)
                ctx.fillPath()

                // Subtle rim highlight
                ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
                ctx.setLineWidth(max(1.2, scaledBezel * 0.08))
                ctx.addPath(UIBezierPath(roundedRect: frameRect.insetBy(dx: 0.6, dy: 0.6), cornerRadius: outerCorner).cgPath)
                ctx.strokePath()
                ctx.restoreGState()
            }

            // Screenshot clipped to rounded screen rect
            ctx.saveGState()
            if screenCorner > 0.5 {
                ctx.addPath(UIBezierPath(roundedRect: screenRect, cornerRadius: screenCorner).cgPath)
                ctx.clip()
            }
            srcUI.draw(in: screenRect)

            // Dynamic Island pill (only when image looks like a portrait phone screen)
            if hasBezel && config.showDynamicIsland && screenRect.height >= screenRect.width * 1.25 {
                let islandW = screenRect.width * 0.29
                let islandH = islandW * 0.28
                let islandRect = CGRect(
                    x: screenRect.midX - islandW / 2,
                    y: screenRect.minY + screenRect.width * 0.028,
                    width: islandW,
                    height: islandH
                )
                ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.04, blue: 0.06, alpha: 1))
                ctx.addPath(UIBezierPath(roundedRect: islandRect, cornerRadius: islandH / 2).cgPath)
                ctx.fillPath()
            }
            ctx.restoreGState()

            // Optional top headline caption
            let title = config.captionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                let fontSize = max(24, outSize.width * 0.044)
                let textColor: UIColor = config.background == .paper ? UIColor(white: 0.12, alpha: 1) : .white
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                    .foregroundColor: textColor
                ]
                let ns = title as NSString
                let tSize = ns.size(withAttributes: attrs)
                let titleY = max(16, (frameY - tSize.height) / 2)
                ns.draw(
                    in: CGRect(x: (outSize.width - tSize.width) / 2, y: titleY, width: tSize.width, height: tSize.height),
                    withAttributes: attrs
                )
            }
        }
    }

    /// Combines 2–4 screenshots into a polished social-ready group mockup collage.
    static func renderCollage(
        images: [UIImage],
        layout: CollageLayout,
        background: MockupBackgroundPreset,
        aspectPreset: AspectPreset = .xiaohongshu
    ) -> UIImage? {
        let valid = images.compactMap { ImageUtilities.normalizedCGImage(from: $0) }
        guard !valid.isEmpty else { return nil }

        let canvasW: CGFloat = 1800
        let ratio = aspectPreset.aspectRatio ?? (layout == .sideBySide || layout == .threeUp ? 4.0 / 3.0 : 3.0 / 4.0)
        let canvasH: CGFloat = (canvasW / ratio).rounded()
        let outSize = CGSize(width: canvasW, height: canvasH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let blurredBG = background == .blurredSelf ? makeBlurredBackground(from: valid[0]) : nil
        let renderer = UIGraphicsImageRenderer(size: outSize, format: format)

        return renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            drawBackground(background, blurredSelf: blurredBG, in: ctx, size: outSize)

            let pad: CGFloat = canvasW * 0.065
            let gap: CGFloat = canvasW * 0.032
            let content = CGRect(x: pad, y: pad, width: canvasW - pad * 2, height: canvasH - pad * 2)

            let slots: [CGRect]
            switch layout {
            case .sideBySide:
                let items = Array(valid.prefix(2))
                let w = (content.width - gap) / 2
                slots = items.indices.map { i in
                    CGRect(x: content.minX + CGFloat(i) * (w + gap), y: content.minY, width: w, height: content.height)
                }
            case .threeUp:
                let items = Array(valid.prefix(3))
                let count = max(1, items.count)
                let w = (content.width - gap * CGFloat(count - 1)) / CGFloat(count)
                slots = items.indices.map { i in
                    CGRect(x: content.minX + CGFloat(i) * (w + gap), y: content.minY, width: w, height: content.height)
                }
            case .grid2x2:
                let w = (content.width - gap) / 2
                let h = (content.height - gap) / 2
                slots = [
                    CGRect(x: content.minX, y: content.minY, width: w, height: h),
                    CGRect(x: content.minX + w + gap, y: content.minY, width: w, height: h),
                    CGRect(x: content.minX, y: content.minY + h + gap, width: w, height: h),
                    CGRect(x: content.minX + w + gap, y: content.minY + h + gap, width: w, height: h)
                ]
            case .cascadeStack:
                let count = min(3, valid.count)
                let cardW = content.width * 0.56
                let cardH = content.height * 0.78
                let stepX = count > 1 ? (content.width - cardW) / CGFloat(count - 1) : 0
                let stepY = count > 1 ? (content.height - cardH) / CGFloat(count - 1) : 0
                slots = (0..<count).map { i in
                    CGRect(
                        x: content.minX + CGFloat(i) * stepX,
                        y: content.minY + CGFloat(i) * stepY,
                        width: cardW,
                        height: cardH
                    )
                }
            }

            for (idx, slot) in slots.enumerated() where idx < valid.count {
                let cg = valid[idx]
                let imgSize = CGSize(width: cg.width, height: cg.height)
                let fitted = aspectFitRect(imageSize: imgSize, in: slot)
                let corner = min(fitted.width, fitted.height) * 0.055

                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 36, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30))
                ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                ctx.addPath(UIBezierPath(roundedRect: fitted, cornerRadius: corner).cgPath)
                ctx.fillPath()
                ctx.restoreGState()

                ctx.saveGState()
                ctx.addPath(UIBezierPath(roundedRect: fitted, cornerRadius: corner).cgPath)
                ctx.clip()
                UIImage(cgImage: cg).draw(in: fitted)
                ctx.restoreGState()
            }
        }
    }

    // MARK: - Helpers

    private static func drawBackground(
        _ preset: MockupBackgroundPreset,
        blurredSelf: UIImage?,
        in ctx: CGContext,
        size: CGSize
    ) {
        let rect = CGRect(origin: .zero, size: size)
        if preset == .blurredSelf, let blurredSelf {
            let fill = aspectFillRect(imageSize: blurredSelf.size, in: rect)
            blurredSelf.draw(in: fill)
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.14))
            ctx.fill(rect)
            return
        }

        let colors = preset.gradientColors.map(\.cgColor) as CFArray
        let space = CGColorSpaceCreateDeviceRGB()
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: size.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }

    private static func makeBlurredBackground(from cgImage: CGImage) -> UIImage? {
        let thumb = ImageUtilities.resize(cgImage, to: CGSize(width: 220, height: 220)) ?? cgImage
        let ciInput = CIImage(cgImage: thumb)
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = ciInput.clampedToExtent()
        filter.radius = 28
        guard let out = filter.outputImage?.cropped(to: ciInput.extent) else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let outCG = context.createCGImage(out, from: ciInput.extent) else { return nil }
        return UIImage(cgImage: outCG)
    }

    private static func aspectFitRect(imageSize: CGSize, in container: CGRect) -> CGRect {
        let scale = min(container.width / max(1, imageSize.width), container.height / max(1, imageSize.height))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: container.midX - w / 2,
            y: container.midY - h / 2,
            width: w,
            height: h
        )
    }

    private static func aspectFillRect(imageSize: CGSize, in container: CGRect) -> CGRect {
        let scale = max(container.width / max(1, imageSize.width), container.height / max(1, imageSize.height))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: container.midX - w / 2,
            y: container.midY - h / 2,
            width: w,
            height: h
        )
    }
}
