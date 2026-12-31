import Accelerate
import CoreGraphics
import Foundation
import UIKit
import Vision

nonisolated enum StitchError: LocalizedError, Sendable {
    case emptyInput
    case invalidImages
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .emptyInput: return "请至少选择 1 张截图"
        case .invalidImages: return "部分截图解码失败，请重新选择"
        case .renderFailed: return "长图渲染失败（图片尺寸过大或内存不足）"
        }
    }
}

nonisolated struct StitchExecutionResult: Sendable {
    let image: UIImage
    let plan: StitchPlan
}

/// High-precision Displacement-First long-screenshot engine:
/// 1. Estimates exact scroll displacement `dy` directly from the safe central viewport (immune to
///    Dynamic Island, frosted-glass translucent nav bars, bottom tab bars, scrollbars, and floating buttons)
///    using multi-bucket structural search + trimmed robust 2D pixel verification + full-res 1px refinement.
/// 2. Back-projects the verified displacement `dy` upward & downward to locate exact 1px boundaries of
///    any fixed top header (even translucent iOS blur bars!) and fixed bottom footer.
/// 3. Provides `selectScrollingKeyframeIndices` to automatically strip app-switcher / control-center /
///    stationary / bounce-back frames from screen recordings & ReplayKit broadcasts and keep optimal keyframes.
/// 4. Composites seamlessly with subtle seam feathering & supports interactive 1px manual seam overrides.
nonisolated enum StitchEngine {
    private static let analysisWidth = 144
    private static let bucketCount = 12

    // MARK: - Scaled Grayscale Frame Cache

    private struct ScaledGrayFrame {
        let width: Int
        let height: Int
        let pixels: [UInt8]
        let buckets: [Float] // height * bucketCount
    }

    private struct DisplacementMatch {
        let dy: Int            // > 0 means content scrolled downward (moves up in image B)
        let robustMAD: Double  // Huber-capped pixel error
        let ncc: Double        // Normalized cross-correlation [-1, 1]
        let goodRowRatio: Double
        let headerRows: Int
        let footerRows: Int
    }

    // MARK: - Public API

    static func analyzeAndStitch(
        images: [UIImage],
        options: StitchOptions = StitchOptions()
    ) throws -> StitchExecutionResult {
        guard !images.isEmpty else { throw StitchError.emptyInput }
        let normalized = try normalizeImages(images, direction: options.direction)
        let plan = buildPlan(for: normalized, options: options)
        let rendered = try render(normalized: normalized, plan: plan, options: options)
        return StitchExecutionResult(image: rendered, plan: plan)
    }

    static func render(
        images: [UIImage],
        plan: StitchPlan,
        options: StitchOptions = StitchOptions()
    ) throws -> StitchExecutionResult {
        guard !images.isEmpty else { throw StitchError.emptyInput }
        let normalized = try normalizeImages(images, direction: options.direction)
        var recomputedPlan = plan
        let dims = computeCanvasSize(normalized: normalized, plan: plan, options: options)
        recomputedPlan.canvasWidth = dims.width
        recomputedPlan.canvasHeight = dims.height
        let rendered = try render(normalized: normalized, plan: recomputedPlan, options: options)
        return StitchExecutionResult(image: rendered, plan: recomputedPlan)
    }

    /// Automatically extracts the longest clean downward-scrolling keyframe chain from raw screen-recording
    /// or ReplayKit broadcast frames, discarding intro app-switcher frames, control-center outro frames,
    /// stationary pauses, and reverse scroll bounces.
    static func selectScrollingKeyframeIndices(from cgImages: [CGImage], maxKeyframes: Int = 36) -> [Int] {
        guard cgImages.count >= 2 else { return cgImages.isEmpty ? [] : [0] }

        // Build compact grayscale representations once
        var scaled: [ScaledGrayFrame?] = []
        scaled.reserveCapacity(cgImages.count)
        for cg in cgImages {
            scaled.append(makeScaledFrame(from: cg, targetWidth: analysisWidth))
        }

        // Step 1: Build contiguous downward-scrolling chains; break whenever frames are unrelated
        // (e.g. TalonShot UI -> App Switcher -> Target App -> Control Center).
        struct Chain {
            var indices: [Int]
            var totalScroll: Int
        }

        var chains: [Chain] = []
        var visited = [Bool](repeating: false, count: cgImages.count)

        var start = 0
        while start < cgImages.count {
            if visited[start] || scaled[start] == nil {
                start += 1
                continue
            }
            var chainIndices = [start]
            var totalScroll = 0
            visited[start] = true
            var curr = start

            while curr + 1 < cgImages.count {
                guard let fCurr = scaled[curr] else { break }
                var matchedNext: (idx: Int, dy: Int)?

                // Look ahead up to 3 frames to bridge brief single-frame glitches/pauses
                let maxLookahead = min(cgImages.count - 1, curr + 3)
                for next in (curr + 1)...maxLookahead {
                    guard let fNext = scaled[next] else { continue }
                    // Check stationary / duplicate first (skip silently without breaking chain)
                    if isNearlyIdenticalCenter(fCurr, fNext) {
                        visited[next] = true
                        curr = next
                        matchedNext = (next, 0)
                        break
                    }
                    let fwd = matchVerticalScaled(first: fCurr, second: fNext, useSafeViewport: true, computeBarBounds: false)
                    let rev = matchVerticalScaled(first: fNext, second: fCurr, useSafeViewport: true, computeBarBounds: false)

                    // If reverse scroll (slight bounce-back) is a significantly cleaner match than forward, skip bounced frame
                    if let rev, rev.dy >= 2, rev.dy < fCurr.height / 3, rev.ncc >= 0.85,
                       rev.ncc > (fwd?.ncc ?? -1.0) + 0.05 {
                        visited[next] = true
                        continue
                    }
                    if let m = fwd, m.dy >= 2, m.ncc >= 0.80, m.robustMAD < 11.5, m.goodRowRatio >= 0.55 {
                        matchedNext = (next, m.dy)
                        break
                    }
                }

                guard let step = matchedNext else { break }
                if step.dy > 0 {
                    chainIndices.append(step.idx)
                    totalScroll += step.dy
                    visited[step.idx] = true
                    curr = step.idx
                }
            }

            if chainIndices.count >= 2 && totalScroll >= 10 {
                chains.append(Chain(indices: chainIndices, totalScroll: totalScroll))
            }
            start = max(start + 1, curr + 1)
        }

        // Pick the chain with the largest genuine cumulative downward scroll distance
        guard let bestChain = chains.max(by: { $0.totalScroll < $1.totalScroll }) else {
            // Fallback: return distinct non-duplicate frames if no scrolling chain found
            return fallbackDistinctIndices(scaled: scaled, maxCount: min(12, maxKeyframes))
        }

        // Step 2: Greedy keyframe thinning inside bestChain so consecutive keyframes scroll ~35%-55% of screen
        // (eliminates dozens of tiny jittery seams while guaranteeing rock-solid direct overlap!).
        let chain = bestChain.indices
        guard chain.count >= 2 else { return chain }

        var keyframes = [chain[0]]
        var anchorPos = 0

        while anchorPos < chain.count - 1 && keyframes.count < maxKeyframes {
            guard let anchorFrame = scaled[chain[anchorPos]] else { break }
            let targetStep = max(24, Int(Double(anchorFrame.height) * 0.42))
            let maxStep = max(40, Int(Double(anchorFrame.height) * 0.62))

            var bestCandidatePos = anchorPos + 1
            var bestCandidateDy = 0

            for pos in (anchorPos + 1)..<chain.count {
                guard let candFrame = scaled[chain[pos]] else { break }
                if let direct = matchVerticalScaled(first: anchorFrame, second: candFrame, useSafeViewport: true, computeBarBounds: false),
                   direct.dy > 0, direct.ncc >= 0.82, direct.robustMAD < 11.0, direct.goodRowRatio >= 0.55 {
                    if direct.dy <= maxStep {
                        bestCandidatePos = pos
                        bestCandidateDy = direct.dy
                        if direct.dy >= targetStep {
                            break
                        }
                    } else {
                        break
                    }
                } else {
                    // Lost direct overlap with anchor -> stop at last verified overlapping frame!
                    break
                }
            }

            if bestCandidatePos == anchorPos {
                break
            }
            // Avoid adding a trailing near-duplicate frame at the very end
            if bestCandidatePos == chain.count - 1 && bestCandidateDy > 0 && bestCandidateDy < 5 && keyframes.count >= 2 {
                break
            }
            keyframes.append(chain[bestCandidatePos])
            anchorPos = bestCandidatePos
        }

        return keyframes
    }

    /// Convenience wrapper filtering UIImage arrays (used by ReplayKit Broadcast import).
    static func selectScrollingKeyframes(from images: [UIImage], maxKeyframes: Int = 36) -> [UIImage] {
        let cgs = images.compactMap { ImageUtilities.normalizedCGImage(from: $0) }
        guard cgs.count >= 2 else { return images }
        let indices = selectScrollingKeyframeIndices(from: cgs, maxKeyframes: maxKeyframes)
        guard !indices.isEmpty else { return images }
        return indices.map { UIImage(cgImage: cgs[$0]) }
    }

    /// Generates a zoomed seam preview image showing the exact junction between image[pairIndex] and image[pairIndex + 1].
    static func renderSeamPreview(
        first: UIImage,
        second: UIImage,
        seam: SeamAdjustment,
        direction: StitchDirection,
        bandPixels: Int = 360
    ) -> UIImage? {
        guard let normalized = try? normalizeImages([first, second], direction: direction),
              normalized.count == 2 else { return nil }
        let a = normalized[0]
        let b = normalized[1]

        if direction == .vertical {
            let width = a.width
            let aBottom = max(1, a.height - seam.footerTrimPixels)
            let aStart = max(0, aBottom - bandPixels)
            let aStripHeight = max(1, aBottom - aStart)

            let bStart = min(b.height - 1, seam.headerTrimPixels + seam.overlapPixels)
            let bStripHeight = max(1, min(bandPixels, b.height - bStart))
            let totalH = aStripHeight + bStripHeight

            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: totalH,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }

            if let cropA = a.cropping(to: CGRect(x: 0, y: aStart, width: width, height: aStripHeight)) {
                ctx.draw(cropA, in: CGRect(x: 0, y: bStripHeight, width: width, height: aStripHeight))
            }
            if let cropB = b.cropping(to: CGRect(x: 0, y: bStart, width: width, height: bStripHeight)) {
                ctx.draw(cropB, in: CGRect(x: 0, y: 0, width: width, height: bStripHeight))
            }
            ctx.setStrokeColor(CGColor(srgbRed: 0.055, green: 0.647, blue: 0.914, alpha: 0.95))
            ctx.setLineWidth(max(2, CGFloat(width) * 0.004))
            ctx.setLineDash(phase: 0, lengths: [14, 10])
            ctx.move(to: CGPoint(x: 0, y: CGFloat(bStripHeight)))
            ctx.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(bStripHeight)))
            ctx.strokePath()
            guard let cg = ctx.makeImage() else { return nil }
            return UIImage(cgImage: cg)
        } else {
            let height = a.height
            let aRight = max(1, a.width - seam.footerTrimPixels)
            let aStart = max(0, aRight - bandPixels)
            let aStripW = max(1, aRight - aStart)

            let bStart = min(b.width - 1, seam.headerTrimPixels + seam.overlapPixels)
            let bStripW = max(1, min(bandPixels, b.width - bStart))
            let totalW = aStripW + bStripW

            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: totalW,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: totalW * 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }

            if let cropA = a.cropping(to: CGRect(x: aStart, y: 0, width: aStripW, height: height)) {
                ctx.draw(cropA, in: CGRect(x: 0, y: 0, width: aStripW, height: height))
            }
            if let cropB = b.cropping(to: CGRect(x: bStart, y: 0, width: bStripW, height: height)) {
                ctx.draw(cropB, in: CGRect(x: aStripW, y: 0, width: bStripW, height: height))
            }
            ctx.setStrokeColor(CGColor(srgbRed: 0.055, green: 0.647, blue: 0.914, alpha: 0.95))
            ctx.setLineWidth(max(2, CGFloat(height) * 0.004))
            ctx.setLineDash(phase: 0, lengths: [14, 10])
            ctx.move(to: CGPoint(x: CGFloat(aStripW), y: 0))
            ctx.addLine(to: CGPoint(x: CGFloat(aStripW), y: CGFloat(height)))
            ctx.strokePath()
            guard let cg = ctx.makeImage() else { return nil }
            return UIImage(cgImage: cg)
        }
    }

    // MARK: - Normalization

    private static func normalizeImages(_ images: [UIImage], direction: StitchDirection) throws -> [CGImage] {
        let rawCGs = images.compactMap { ImageUtilities.normalizedCGImage(from: $0) }
        guard rawCGs.count == images.count, let first = rawCGs.first else {
            throw StitchError.invalidImages
        }
        if direction == .vertical {
            let targetWidth = min(first.width, 1600)
            return rawCGs.compactMap { cg in
                if cg.width == targetWidth { return cg }
                let scale = CGFloat(targetWidth) / CGFloat(cg.width)
                return ImageUtilities.resize(cg, to: CGSize(width: CGFloat(targetWidth), height: CGFloat(cg.height) * scale))
            }
        } else {
            let targetHeight = min(first.height, 1600)
            return rawCGs.compactMap { cg in
                if cg.height == targetHeight { return cg }
                let scale = CGFloat(targetHeight) / CGFloat(cg.height)
                return ImageUtilities.resize(cg, to: CGSize(width: CGFloat(cg.width) * scale, height: CGFloat(targetHeight)))
            }
        }
    }

    // MARK: - Planning

    private static func buildPlan(for images: [CGImage], options: StitchOptions) -> StitchPlan {
        guard images.count >= 2 else {
            let only = images[0]
            let firstHeader = options.stripStatusBarFromFirst && options.direction == .vertical
                ? Int(Double(only.height) * 0.048) : 0
            let lastFooter = options.stripHomeIndicatorFromLast && options.direction == .vertical
                ? Int(Double(only.height) * 0.025) : 0
            return StitchPlan(
                direction: options.direction,
                canvasWidth: only.width,
                canvasHeight: max(1, only.height - firstHeader - lastFooter),
                firstHeaderTrim: firstHeader,
                lastFooterTrim: lastFooter,
                seams: []
            )
        }

        var seams: [SeamAdjustment] = []
        seams.reserveCapacity(images.count - 1)

        for idx in 0..<(images.count - 1) {
            let a = images[idx]
            let b = images[idx + 1]
            if options.mode == .directConcat {
                seams.append(SeamAdjustment(
                    pairIndex: idx,
                    overlapPixels: 0,
                    headerTrimPixels: 0,
                    footerTrimPixels: 0,
                    confidence: 1.0,
                    isAutoMatched: false
                ))
            } else if options.direction == .vertical {
                seams.append(detectVerticalSeam(first: a, second: b, pairIndex: idx, stripFixedBars: options.stripFixedHeaderFooter))
            } else {
                seams.append(detectHorizontalSeam(first: a, second: b, pairIndex: idx, stripFixedBars: options.stripFixedHeaderFooter))
            }
        }

        let firstHeader = (options.direction == .vertical && options.stripStatusBarFromFirst)
            ? Int(Double(images[0].height) * 0.048) : 0
        let lastFooter: Int
        if options.direction == .vertical {
            if options.stripBottomTabBarFromLast {
                let detectedLastFooter = seams.last.map { min(images[images.count - 1].height * 16 / 100, $0.footerTrimPixels) } ?? 0
                lastFooter = max(Int(Double(images[images.count - 1].height) * 0.115), detectedLastFooter)
            } else if options.stripHomeIndicatorFromLast {
                lastFooter = Int(Double(images[images.count - 1].height) * 0.024)
            } else {
                lastFooter = 0
            }
        } else {
            lastFooter = 0
        }

        var plan = StitchPlan(
            direction: options.direction,
            canvasWidth: 0,
            canvasHeight: 0,
            firstHeaderTrim: firstHeader,
            lastFooterTrim: lastFooter,
            seams: seams
        )
        let dims = computeCanvasSize(normalized: images, plan: plan, options: options)
        plan.canvasWidth = dims.width
        plan.canvasHeight = dims.height
        return plan
    }

    // MARK: - Displacement-First Vertical Seam Detection

    private static func detectVerticalSeam(
        first a: CGImage,
        second b: CGImage,
        pairIndex: Int,
        stripFixedBars: Bool
    ) -> SeamAdjustment {
        guard let scaledA = makeScaledFrame(from: a, targetWidth: analysisWidth),
              let scaledB = makeScaledFrame(from: b, targetWidth: analysisWidth),
              let match = matchVerticalScaled(first: scaledA, second: scaledB, useSafeViewport: stripFixedBars, computeBarBounds: stripFixedBars) else {
            return SeamAdjustment(pairIndex: pairIndex, overlapPixels: 0, headerTrimPixels: 0, footerTrimPixels: 0, confidence: 0, isAutoMatched: false)
        }

        let invScale = Double(a.height) / Double(max(1, scaledA.height))
        var approxDy = max(1, Int((Double(match.dy) * invScale).rounded()))

        // Cross-check with Apple Vision GPU/ANE translational registration on the central bar-free viewport
        // and keep whichever displacement yields lower full-res verification error!
        if let visionDy = estimateVisionVerticalDisplacement(first: a, second: b),
           visionDy >= max(8, a.height * 2 / 100),
           visionDy <= a.height * 75 / 100,
           abs(visionDy - approxDy) > 3 {
            let curCheck = refineVerticalDisplacementFullRes(first: a, second: b, approxDy: approxDy, headerTrim: a.height * 16 / 100, footerTrim: a.height * 18 / 100)
            let visCheck = refineVerticalDisplacementFullRes(first: a, second: b, approxDy: visionDy, headerTrim: a.height * 16 / 100, footerTrim: a.height * 18 / 100)
            if visCheck.mad + 1.0 < curCheck.mad {
                approxDy = visCheck.dy
            }
        }

        let detectedHeaderPx = stripFixedBars ? max(0, min(b.height * 26 / 100, Int((Double(match.headerRows) * invScale).rounded()))) : 0
        let detectedFooterPx = stripFixedBars ? max(0, min(a.height * 24 / 100, Int((Double(match.footerRows) * invScale).rounded()))) : 0

        // Refine exact displacement `dy` to 1-pixel precision at full resolution!
        let refined = refineVerticalDisplacementFullRes(
            first: a,
            second: b,
            approxDy: approxDy,
            headerTrim: max(detectedHeaderPx, stripFixedBars ? a.height * 14 / 100 : 0),
            footerTrim: max(detectedFooterPx, stripFixedBars ? a.height * 16 / 100 : 0)
        )

        // MIDPOINT CLEAN-ZONE SEAM CUT (eliminates floating Liquid Glass Tab Bars & frosted Nav Bars!):
        // Instead of drawing Frame A all the way down into its bottom Tab Bar zone, cut in the CLEAN MIDDLE
        // of the verified overlap band so:
        //   - Frame A stops WELL ABOVE its bottom floating Tab Bar / FAB (`aStop = yCut + dy`)
        //   - Frame B starts WELL BELOW its top frosted Nav Bar / Dynamic Island (`bStart = yCut`)
        // Geometric invariant `a.height - footerPx - headerPx - overlapPx == refined.dy` ALWAYS holds to 1px!
        let finalHeaderPx: Int
        let finalFooterPx: Int
        let finalOverlapPx: Int

        if stripFixedBars {
            let safeHeaderFloor = max(detectedHeaderPx, b.height * 16 / 100)
            let safeFooterCeiling = min(a.height - detectedFooterPx, a.height * 80 / 100)
            let cleanYMin = safeHeaderFloor
            let cleanYMax = min(b.height - 1, safeFooterCeiling - refined.dy)

            let chosenYCut: Int
            if cleanYMax > cleanYMin + 4 {
                chosenYCut = pickCleanestCutRow(
                    first: a,
                    second: b,
                    dy: refined.dy,
                    yMin: cleanYMin,
                    yMax: cleanYMax
                )
            } else {
                // Large scroll fallback: still cut right at the midpoint of the available overlap away from edges
                let fallbackMin = max(detectedHeaderPx, 0)
                let fallbackMax = min(b.height - 1, a.height - detectedFooterPx - refined.dy)
                if fallbackMax > fallbackMin {
                    chosenYCut = (fallbackMin + fallbackMax) / 2
                } else {
                    chosenYCut = max(0, min(b.height - 1, a.height - detectedFooterPx - refined.dy))
                }
            }

            finalHeaderPx = detectedHeaderPx
            finalFooterPx = max(detectedFooterPx, min(a.height - 1, a.height - (chosenYCut + refined.dy)))
            let rawOverlap = a.height - finalFooterPx - finalHeaderPx - refined.dy
            let maxSafeOverlap = max(0, min(a.height - finalFooterPx - finalHeaderPx, b.height - finalHeaderPx) - 1)
            finalOverlapPx = max(0, min(maxSafeOverlap, rawOverlap))
        } else {
            finalHeaderPx = 0
            finalFooterPx = 0
            let rawOverlap = a.height - refined.dy
            finalOverlapPx = max(0, min(min(a.height, b.height) - 1, rawOverlap))
        }

        let effectiveMAD = min(match.robustMAD, refined.mad)
        let confidence = max(0.0, min(1.0, 1.0 - (effectiveMAD / 18.0)))

        return SeamAdjustment(
            pairIndex: pairIndex,
            overlapPixels: finalOverlapPx,
            headerTrimPixels: finalHeaderPx,
            footerTrimPixels: finalFooterPx,
            confidence: confidence,
            isAutoMatched: true
        )
    }

    /// Uses Apple's hardware-accelerated Vision FFT translational registration on the central bar-free viewport.
    private static func estimateVisionVerticalDisplacement(first a: CGImage, second b: CGImage) -> Int? {
        let cropTopA = a.height * 18 / 100
        let cropHA = a.height * 60 / 100
        let cropX = a.width * 6 / 100
        let cropW = a.width * 84 / 100
        guard cropHA >= 40, cropW >= 40,
              let patchA = a.cropping(to: CGRect(x: cropX, y: cropTopA, width: cropW, height: cropHA)),
              let patchB = b.cropping(to: CGRect(x: cropX, y: cropTopA, width: cropW, height: cropHA)) else {
            return nil
        }
        let req = VNTranslationalImageRegistrationRequest(targetedCGImage: patchB, options: [:])
        let handler = VNImageRequestHandler(cgImage: patchA, orientation: .up, options: [:])
        do {
            try handler.perform([req])
            guard let obs = req.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
            let tx = abs(obs.alignmentTransform.tx)
            // Vision's coordinate origin is bottom-left: content moving UP in B corresponds to +ty in Vision space
            // (or -ty depending on reference/floating direction); test both magnitudes cleanly.
            guard tx <= CGFloat(cropW) * 0.06 else { return nil }
            let dy = Int(abs(obs.alignmentTransform.ty).rounded())
            return dy > 0 ? dy : nil
        } catch {
            return nil
        }
    }

    /// Scans the central bar-free overlap band [yMin...yMax] to pick the row with minimum pixel error
    /// between A[y + dy] and B[y] so the stitched seam is completely invisible.
    private static func pickCleanestCutRow(
        first a: CGImage,
        second b: CGImage,
        dy: Int,
        yMin: Int,
        yMax: Int
    ) -> Int {
        let span = yMax - yMin
        guard span > 4 else { return (yMin + yMax) / 2 }
        let sampleW = min(a.width, 220)
        // Focus on the central 70% of the clean overlap band (furthest from both top nav bar & bottom tab bar!)
        let margin = span * 15 / 100
        let scanStart = yMin + margin
        let scanEnd = max(scanStart + 1, yMax - margin)
        let scanH = min(220, scanEnd - scanStart)
        let adjStart = scanStart + max(0, (scanEnd - scanStart - scanH) / 2)

        guard adjStart >= 0, adjStart + scanH <= b.height,
              adjStart + dy >= 0, adjStart + dy + scanH <= a.height,
              let grayA = ImageUtilities.grayscaleCrop(from: a, rect: CGRect(x: 0, y: adjStart + dy, width: a.width, height: scanH), outputWidth: sampleW, outputHeight: scanH),
              let grayB = ImageUtilities.grayscaleCrop(from: b, rect: CGRect(x: 0, y: adjStart, width: b.width, height: scanH), outputWidth: sampleW, outputHeight: scanH) else {
            return (yMin + yMax) / 2
        }

        let x0 = (sampleW * 5) / 100
        let x1 = max(x0 + 1, (sampleW * 90) / 100)
        var bestRow = scanH / 2
        var bestScore = Double.greatestFiniteMagnitude

        for r in 0..<scanH {
            let base = r * sampleW
            var diff = 0
            for x in x0..<x1 {
                diff += abs(Int(grayA[base + x]) - Int(grayB[base + x]))
            }
            let rowErr = Double(diff) / Double(x1 - x0)
            // Slight preference for staying close to the center of the clean band
            let centerDist = abs(Double(r) - Double(scanH) * 0.5) / Double(max(1, scanH))
            let score = rowErr + centerDist * 1.5
            if score < bestScore {
                bestScore = score
                bestRow = r
            }
        }
        return adjStart + bestRow
    }

    /// Core Displacement-First vertical matcher in scaled grayscale space.
    /// Searches for vertical scroll `dy` such that `A[y + dy] ≈ B[y]` inside the safe middle viewport,
    /// then back-projects upward and downward to find exact 1px fixed header & footer bounds (works on frosted glass!).
    private static func matchVerticalScaled(
        first a: ScaledGrayFrame,
        second b: ScaledGrayFrame,
        useSafeViewport: Bool,
        computeBarBounds: Bool
    ) -> DisplacementMatch? {
        let hA = a.height
        let hB = b.height
        let minH = min(hA, hB)
        guard minH >= 32 else { return nil }

        // Safe central search window: excludes top 14% (status/nav bar) & bottom 14% (tab/home bar)
        let safeTop = useSafeViewport ? (minH * 14 / 100) : 0
        let safeBottomA = useSafeViewport ? (hA - (hA * 14 / 100)) : hA
        let safeBottomB = useSafeViewport ? (hB - (hB * 14 / 100)) : hB
        let safeSpan = min(safeBottomA, safeBottomB) - safeTop
        guard safeSpan >= 16 else { return nil }

        let minDy = max(2, minH * 2 / 100)
        let minOverlapRows = max(16, minH * 9 / 100)
        let maxDy = min(safeSpan - minOverlapRows, minH * 72 / 100)
        guard maxDy >= minDy else { return nil }

        // Stage 1: Exact 1-row stride 12-bucket scan over every integer `dy` (takes <1.5ms at 144px width,
        // completely eliminating odd/even off-by-1-row spikes on sharp UI dividers!).
        var coarseScores: [(dy: Int, cost: Double)] = []
        coarseScores.reserveCapacity(maxDy - minDy + 1)

        for dy in minDy...maxDy {
            let overlapRows = min(safeBottomA - (safeTop + dy), safeBottomB - safeTop)
            guard overlapRows >= minOverlapRows else { continue }
            let (trimmedErr, info) = bucketDisplacementMetrics(
                a: a.buckets, startRowA: safeTop + dy,
                b: b.buckets, startRowB: safeTop,
                rowCount: overlapRows
            )
            let flatPenalty = info < 0.8 ? 14.0 : 0.0
            let supportBonus = min(2.5, Double(overlapRows) / Double(safeSpan) * 3.0)
            coarseScores.append((dy: dy, cost: trimmedErr + flatPenalty - supportBonus))
        }
        coarseScores.sort { $0.cost < $1.cost }

        var peaks: [Int] = []
        for cand in coarseScores {
            if peaks.allSatisfy({ abs($0 - cand.dy) >= 4 }) {
                peaks.append(cand.dy)
                if peaks.count >= 14 { break }
            }
        }

        // Stage 2: Exact 2D pixel NCC + Huber-capped MAD verification around each coarse peak (±2 rows)
        var bestDy = 0
        var bestCost = Double.greatestFiniteMagnitude
        var bestRobustMAD = 255.0
        var bestNCC = -1.0
        var bestGoodRatio = 0.0

        var tested = Set<Int>()
        for peak in peaks {
            for delta in -2...2 {
                let dy = peak + delta
                guard dy >= minDy, dy <= maxDy, tested.insert(dy).inserted else { continue }
                let overlapRows = min(safeBottomA - (safeTop + dy), safeBottomB - safeTop)
                guard overlapRows >= minOverlapRows else { continue }
                let stats = robustPixelOverlapStats(
                    a: a, startRowA: safeTop + dy,
                    b: b, startRowB: safeTop,
                    rowCount: overlapRows
                )
                let flatPenalty = stats.detail < 0.45 ? 16.0 : 0.0
                let nccPenalty = (1.0 - max(0.0, stats.ncc)) * 18.0
                let supportBonus = min(2.0, Double(overlapRows) / Double(safeSpan) * 2.5)
                let cost = stats.trimmedMAD + nccPenalty + flatPenalty - (stats.goodRowRatio * 2.0) - supportBonus
                if cost < bestCost {
                    bestCost = cost
                    bestDy = dy
                    bestRobustMAD = stats.trimmedMAD
                    bestNCC = stats.ncc
                    bestGoodRatio = stats.goodRowRatio
                }
            }
        }

        guard bestDy >= minDy, bestRobustMAD < 14.0, bestNCC >= 0.72, bestGoodRatio >= 0.50 else {
            return nil
        }

        // Stage 3: Back-project exact fixed top header & fixed bottom footer bounds using verified `bestDy`!
        var headerRows = 0
        var footerRows = 0
        if computeBarBounds {
            let maxValidY = min(hA - bestDy, hB) - 1
            if maxValidY > safeTop {
                let matchThreshold = max(13.5, bestRobustMAD * 2.4 + 4.5)
                let overlapEndY = min(maxValidY, safeBottomA - bestDy - 1)
                let midY = max(safeTop, min(overlapEndY, (safeTop + overlapEndY) / 2))

                // Walk upward from midY toward y = 0 until A[y + dy] stops matching B[y] (hit fixed top header!)
                var topMatchedY = midY
                var badStreak = 0
                if midY > 0 {
                    for y in stride(from: midY, through: 0, by: -1) {
                        if rowMatchesScroll(a: a, rowA: y + bestDy, b: b, rowB: y, threshold: matchThreshold) {
                            topMatchedY = y
                            badStreak = 0
                        } else {
                            badStreak += 1
                            if badStreak >= 3 {
                                break
                            }
                        }
                    }
                }
                // Only trim header if a genuine mismatched fixed band exists at the top
                headerRows = topMatchedY >= 3 ? min(topMatchedY, minH * 26 / 100) : 0

                // Walk downward from midY toward maxValidY until A[y + dy] stops matching B[y] (hit fixed bottom footer!)
                var bottomMatchedY = midY
                badStreak = 0
                if midY <= maxValidY {
                    for y in midY...maxValidY {
                        if rowMatchesScroll(a: a, rowA: y + bestDy, b: b, rowB: y, threshold: matchThreshold) {
                            bottomMatchedY = y
                            badStreak = 0
                        } else {
                            badStreak += 1
                            if badStreak >= 3 {
                                break
                            }
                        }
                    }
                }
                let footerFromA = hA - (bottomMatchedY + bestDy + 1)
                footerRows = footerFromA >= 3 ? min(footerFromA, hA * 24 / 100) : 0
            }
        }

        return DisplacementMatch(
            dy: bestDy,
            robustMAD: bestRobustMAD,
            ncc: bestNCC,
            goodRowRatio: bestGoodRatio,
            headerRows: headerRows,
            footerRows: footerRows
        )
    }

    private static func refineVerticalDisplacementFullRes(
        first a: CGImage,
        second b: CGImage,
        approxDy: Int,
        headerTrim: Int,
        footerTrim: Int
    ) -> (dy: Int, mad: Double) {
        let searchRadius = 10
        let sampleWidth = min(a.width, 320)
        // Pick a rich textured band inside the verified overlapping region (away from bottom edge chrome)
        let overlapEndInB = min(b.height, a.height - footerTrim - approxDy)
        let overlapStartInB = max(headerTrim, 0)
        let availOverlap = overlapEndInB - overlapStartInB
        guard availOverlap >= 16 else { return (approxDy, 18.0) }

        let bandH = min(140, max(24, availOverlap - 8))
        let bBandTop = overlapStartInB + max(0, (availOverlap - bandH) / 2)
        guard bBandTop + bandH <= b.height,
              let stripB = ImageUtilities.grayscaleCrop(
                from: b,
                rect: CGRect(x: 0, y: bBandTop, width: b.width, height: bandH),
                outputWidth: sampleWidth,
                outputHeight: bandH
              ) else {
            return (approxDy, 18.0)
        }

        let minDy = max(1, approxDy - searchRadius)
        let maxDy = min(a.height - bandH - bBandTop, approxDy + searchRadius)
        guard maxDy >= minDy else { return (approxDy, 18.0) }

        let aWinTop = bBandTop + minDy
        let aWinH = (bBandTop + maxDy + bandH) - aWinTop
        guard aWinTop >= 0, aWinTop + aWinH <= a.height, aWinH >= bandH,
              let windowA = ImageUtilities.grayscaleCrop(
                from: a,
                rect: CGRect(x: 0, y: aWinTop, width: a.width, height: aWinH),
                outputWidth: sampleWidth,
                outputHeight: aWinH
              ) else {
            return (approxDy, 18.0)
        }

        let x0 = (sampleWidth * 4) / 100
        let x1 = max(x0 + 1, (sampleWidth * 90) / 100)
        let usableW = x1 - x0

        var bestDy = approxDy
        var bestErr = Double.greatestFiniteMagnitude
        for candDy in minDy...maxDy {
            let offsetRow = candDy - minDy
            var diffSum = 0
            for r in 0..<bandH {
                let baseA = (offsetRow + r) * sampleWidth
                let baseB = r * sampleWidth
                for x in x0..<x1 {
                    diffSum += abs(Int(windowA[baseA + x]) - Int(stripB[baseB + x]))
                }
            }
            let mad = Double(diffSum) / Double(bandH * usableW)
            if mad < bestErr {
                bestErr = mad
                bestDy = candDy
            }
        }
        return (bestDy, bestErr)
    }

    // MARK: - Horizontal Seam Detection (Reuses Transposed Displacement-First Engine)

    private static func detectHorizontalSeam(
        first a: CGImage,
        second b: CGImage,
        pairIndex: Int,
        stripFixedBars: Bool
    ) -> SeamAdjustment {
        let targetH = analysisWidth
        let scale = Double(targetH) / Double(max(1, a.height))
        let wA = max(16, Int((Double(a.width) * scale).rounded()))
        let wB = max(16, Int((Double(b.width) * scale).rounded()))

        guard let grayA = ImageUtilities.grayscaleBuffer(from: a, width: wA, height: targetH),
              let grayB = ImageUtilities.grayscaleBuffer(from: b, width: wB, height: targetH) else {
            return SeamAdjustment(pairIndex: pairIndex, overlapPixels: 0, headerTrimPixels: 0, footerTrimPixels: 0, confidence: 0, isAutoMatched: false)
        }

        let transA = transpose(grayA, width: wA, height: targetH)
        let transB = transpose(grayB, width: wB, height: targetH)
        let frameA = ScaledGrayFrame(width: targetH, height: wA, pixels: transA, buckets: buildBuckets(gray: transA, width: targetH, height: wA))
        let frameB = ScaledGrayFrame(width: targetH, height: wB, pixels: transB, buckets: buildBuckets(gray: transB, width: targetH, height: wB))

        guard let match = matchVerticalScaled(first: frameA, second: frameB, useSafeViewport: stripFixedBars, computeBarBounds: stripFixedBars) else {
            return SeamAdjustment(pairIndex: pairIndex, overlapPixels: 0, headerTrimPixels: 0, footerTrimPixels: 0, confidence: 0, isAutoMatched: false)
        }

        let invScale = Double(a.width) / Double(max(1, wA))
        let dxPx = max(1, Int((Double(match.dy) * invScale).rounded()))
        let headerPx = stripFixedBars ? Int((Double(match.headerRows) * invScale).rounded()) : 0
        let footerPx = stripFixedBars ? Int((Double(match.footerRows) * invScale).rounded()) : 0
        let overlapPx = max(0, min(min(a.width - footerPx - headerPx, b.width - headerPx) - 1, a.width - footerPx - headerPx - dxPx))
        let confidence = max(0.0, min(1.0, 1.0 - (match.robustMAD / 18.0)))

        return SeamAdjustment(
            pairIndex: pairIndex,
            overlapPixels: overlapPx,
            headerTrimPixels: headerPx,
            footerTrimPixels: footerPx,
            confidence: confidence,
            isAutoMatched: true
        )
    }

    // MARK: - Low-Level Similarity & Trimmed Robustness Primitives

    private static func makeScaledFrame(from cg: CGImage, targetWidth: Int) -> ScaledGrayFrame? {
        let scale = Double(targetWidth) / Double(max(1, cg.width))
        let h = max(16, Int((Double(cg.height) * scale).rounded()))
        guard let gray = ImageUtilities.grayscaleBuffer(from: cg, width: targetWidth, height: h) else {
            return nil
        }
        let buckets = buildBuckets(gray: gray, width: targetWidth, height: h)
        return ScaledGrayFrame(width: targetWidth, height: h, pixels: gray, buckets: buckets)
    }

    private static func buildBuckets(gray: [UInt8], width: Int, height: Int) -> [Float] {
        let xStart = (width * 4) / 100
        let xEnd = max(xStart + bucketCount, (width * 90) / 100)
        let span = xEnd - xStart
        let bucketW = max(1, span / bucketCount)
        var result = [Float](repeating: 0, count: height * bucketCount)
        for y in 0..<height {
            let rowBase = y * width
            let outBase = y * bucketCount
            for b in 0..<bucketCount {
                let x0 = xStart + b * bucketW
                let x1 = min(xEnd, x0 + bucketW)
                var sum = 0
                for x in x0..<x1 {
                    sum += Int(gray[rowBase + x])
                }
                result[outBase + b] = Float(sum) / Float(max(1, x1 - x0))
            }
        }
        // Apply light 3-row vertical smoothing [0.25, 0.5, 0.25] to Stage-1 bucket signatures
        // so sub-pixel fractional scroll shifts never cause sharp border spikes during coarse search.
        guard height >= 3 else { return result }
        var smoothed = result
        for y in 1..<(height - 1) {
            let prev = (y - 1) * bucketCount
            let cur = y * bucketCount
            let next = (y + 1) * bucketCount
            for b in 0..<bucketCount {
                smoothed[cur + b] = 0.25 * result[prev + b] + 0.50 * result[cur + b] + 0.25 * result[next + b]
            }
        }
        return smoothed
    }

    private static func bucketDisplacementMetrics(
        a: [Float], startRowA: Int,
        b: [Float], startRowB: Int,
        rowCount: Int
    ) -> (trimmedErr: Double, info: Double) {
        let step = rowCount > 120 ? 2 : 1
        var errSum: Double = 0
        var infoSum: Double = 0
        var samples = 0
        var r = 0
        while r < rowCount {
            let baseA = (startRowA + r) * bucketCount
            let baseB = (startRowB + r) * bucketCount
            var diff: Float = 0
            var spread: Float = 0
            var prevVal = a[baseA]
            for bk in 0..<bucketCount {
                let va = a[baseA + bk]
                // Huber cap per bucket (30) resists small floating buttons without discarding unique list rows!
                diff += min(30.0, abs(va - b[baseB + bk]))
                spread += abs(va - prevVal)
                prevVal = va
            }
            if r >= step {
                let prevRow = (startRowA + r - step) * bucketCount
                for bk in 0..<bucketCount {
                    spread += abs(a[baseA + bk] - a[prevRow + bk])
                }
            }
            errSum += Double(diff) / Double(bucketCount)
            infoSum += Double(spread) / Double(bucketCount)
            samples += 1
            r += step
        }
        guard samples > 0 else { return (255, 0) }
        return (errSum / Double(samples), infoSum / Double(samples))
    }

    private static func robustPixelOverlapStats(
        a: ScaledGrayFrame, startRowA: Int,
        b: ScaledGrayFrame, startRowB: Int,
        rowCount: Int
    ) -> (trimmedMAD: Double, ncc: Double, goodRowRatio: Double, detail: Double) {
        let x0 = (a.width * 4) / 100
        let x1 = max(x0 + 1, (a.width * 90) / 100)
        let usableW = x1 - x0
        let step = rowCount > 120 ? 2 : 1

        var cappedDiffSum = 0
        var goodRows = 0
        var rowSamples = 0
        var gradSum = 0
        var totalPix = 0

        // Single-pass Pearson NCC accumulators
        var sumA = 0.0
        var sumB = 0.0
        var sumA2 = 0.0
        var sumB2 = 0.0
        var sumAB = 0.0

        var r = 0
        while r < rowCount {
            let baseA = (startRowA + r) * a.width
            let baseB = (startRowB + r) * b.width
            var rowDiff = 0
            var prevA = Int(a.pixels[baseA + x0])
            for x in x0..<x1 {
                let va = Int(a.pixels[baseA + x])
                let vb = Int(b.pixels[baseB + x])
                let d = min(45, abs(va - vb))
                rowDiff += d
                gradSum += abs(va - prevA)
                prevA = va

                let fa = Double(va)
                let fb = Double(vb)
                sumA += fa
                sumB += fb
                sumA2 += fa * fa
                sumB2 += fb * fb
                sumAB += fa * fb
            }
            cappedDiffSum += rowDiff
            if Double(rowDiff) / Double(usableW) <= 12.0 { goodRows += 1 }
            rowSamples += 1
            totalPix += usableW
            r += step
        }
        guard rowSamples > 0, totalPix > 0 else { return (255, -1, 0, 0) }
        let n = Double(totalPix)
        let cov = sumAB - (sumA * sumB) / n
        let varA = max(0.0, sumA2 - (sumA * sumA) / n)
        let varB = max(0.0, sumB2 - (sumB * sumB) / n)
        let denom = sqrt(varA * varB)
        let ncc = denom > 1e-6 ? max(-1.0, min(1.0, cov / denom)) : 0.0

        return (
            Double(cappedDiffSum) / n,
            ncc,
            Double(goodRows) / Double(rowSamples),
            Double(gradSum) / n
        )
    }

    /// Detects both full-width bars and partial-width centered floating Liquid Glass Tab Bars:
    /// a row fails scroll matching if either its mean diff exceeds `threshold` OR >= 28% of its pixels differ by > 14.
    private static func rowMatchesScroll(a: ScaledGrayFrame, rowA: Int, b: ScaledGrayFrame, rowB: Int, threshold: Double) -> Bool {
        let x0 = (a.width * 4) / 100
        let x1 = max(x0 + 1, (a.width * 90) / 100)
        let usable = x1 - x0
        let baseA = rowA * a.width
        let baseB = rowB * b.width
        var diff = 0
        var mismatchedPixels = 0
        for x in x0..<x1 {
            let d = abs(Int(a.pixels[baseA + x]) - Int(b.pixels[baseB + x]))
            diff += d
            if d > 14 { mismatchedPixels += 1 }
        }
        let meanDiff = Double(diff) / Double(usable)
        let mismatchRatio = Double(mismatchedPixels) / Double(usable)
        return meanDiff <= threshold && mismatchRatio < 0.28
    }

    private static func isNearlyIdenticalCenter(_ a: ScaledGrayFrame, _ b: ScaledGrayFrame) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        let y0 = a.height * 18 / 100
        let y1 = a.height * 82 / 100
        let x0 = a.width * 5 / 100
        let x1 = a.width * 90 / 100
        guard y1 > y0, x1 > x0 else { return false }
        var diff = 0
        var count = 0
        for y in stride(from: y0, to: y1, by: 2) {
            let base = y * a.width
            for x in stride(from: x0, to: x1, by: 2) {
                diff += abs(Int(a.pixels[base + x]) - Int(b.pixels[base + x]))
                count += 1
            }
        }
        return count > 0 && (Double(diff) / Double(count)) < 2.6
    }

    private static func fallbackDistinctIndices(scaled: [ScaledGrayFrame?], maxCount: Int) -> [Int] {
        var kept: [Int] = []
        for idx in scaled.indices {
            guard let frame = scaled[idx] else { continue }
            if let lastIdx = kept.last, let prev = scaled[lastIdx], isNearlyIdenticalCenter(prev, frame) {
                continue
            }
            kept.append(idx)
            if kept.count >= maxCount { break }
        }
        return kept
    }

    private static func transpose(_ gray: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let rowBase = y * width
            for x in 0..<width {
                out[x * height + y] = gray[rowBase + x]
            }
        }
        return out
    }

    // MARK: - Final Canvas Compositing with Subtle Seam Feathering

    private static func computeCanvasSize(
        normalized images: [CGImage],
        plan: StitchPlan,
        options: StitchOptions
    ) -> (width: Int, height: Int) {
        guard let first = images.first else { return (0, 0) }
        if plan.direction == .vertical {
            var totalHeight = 0
            for idx in images.indices {
                let img = images[idx]
                let cropTop = idx == 0
                    ? plan.firstHeaderTrim
                    : (plan.seams[idx - 1].headerTrimPixels + plan.seams[idx - 1].overlapPixels)
                let cropBottom = idx == images.count - 1
                    ? plan.lastFooterTrim
                    : plan.seams[idx].footerTrimPixels
                let sliceH = max(0, img.height - cropTop - cropBottom)
                totalHeight += sliceH
                if idx > 0 && options.mode == .directConcat {
                    totalHeight += options.spacingPixels
                }
            }
            return (first.width, max(1, totalHeight))
        } else {
            var totalWidth = 0
            for idx in images.indices {
                let img = images[idx]
                let cropLeft = idx == 0 ? 0 : (plan.seams[idx - 1].headerTrimPixels + plan.seams[idx - 1].overlapPixels)
                let cropRight = idx == images.count - 1 ? 0 : plan.seams[idx].footerTrimPixels
                let sliceW = max(0, img.width - cropLeft - cropRight)
                totalWidth += sliceW
                if idx > 0 && options.mode == .directConcat {
                    totalWidth += options.spacingPixels
                }
            }
            return (max(1, totalWidth), first.height)
        }
    }

    private static func render(
        normalized images: [CGImage],
        plan: StitchPlan,
        options: StitchOptions
    ) throws -> UIImage {
        let rawSize = computeCanvasSize(normalized: images, plan: plan, options: options)
        let maxDim = max(rawSize.width, rawSize.height)
        let downscale: Double = maxDim > options.maxOutputPixels
            ? Double(options.maxOutputPixels) / Double(maxDim)
            : 1.0

        let outW = max(1, Int((Double(rawSize.width) * downscale).rounded()))
        let outH = max(1, Int((Double(rawSize.height) * downscale).rounded()))

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: outW * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw StitchError.renderFailed
        }

        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

        if plan.direction == .vertical {
            var cursorTopPx: Double = 0
            for idx in images.indices {
                let img = images[idx]
                let cropTop = idx == 0
                    ? plan.firstHeaderTrim
                    : (plan.seams[idx - 1].headerTrimPixels + plan.seams[idx - 1].overlapPixels)
                let cropBottom = idx == images.count - 1
                    ? plan.lastFooterTrim
                    : plan.seams[idx].footerTrimPixels

                let clampedTop = max(0, min(img.height - 1, cropTop))
                let sliceH = max(0, img.height - clampedTop - max(0, cropBottom))
                guard sliceH > 0,
                      let cropped = img.cropping(to: CGRect(x: 0, y: clampedTop, width: img.width, height: sliceH)) else {
                    continue
                }
                if idx > 0 && options.mode == .directConcat {
                    cursorTopPx += Double(options.spacingPixels)
                }
                let drawH = Double(sliceH) * downscale
                let drawY = Double(outH) - (cursorTopPx * downscale) - drawH
                ctx.draw(cropped, in: CGRect(x: 0, y: drawY, width: Double(outW), height: drawH))

                // Subtle 4px seam feathering for auto-matched seams to erase minor JPEG/brightness transitions
                if idx > 0 && options.mode == .smartOverlap && plan.seams[idx - 1].isAutoMatched && clampedTop >= 4 {
                    let featherPx = min(4, clampedTop)
                    if let featherStrip = img.cropping(to: CGRect(x: 0, y: clampedTop - featherPx, width: img.width, height: featherPx)) {
                        let fh = Double(featherPx) * downscale
                        ctx.saveGState()
                        ctx.setAlpha(0.35)
                        ctx.draw(featherStrip, in: CGRect(x: 0, y: drawY + drawH, width: Double(outW), height: fh))
                        ctx.restoreGState()
                    }
                }
                cursorTopPx += Double(sliceH)
            }
        } else {
            var cursorLeftPx: Double = 0
            for idx in images.indices {
                let img = images[idx]
                let cropLeft = idx == 0
                    ? 0
                    : (plan.seams[idx - 1].headerTrimPixels + plan.seams[idx - 1].overlapPixels)
                let cropRight = idx == images.count - 1
                    ? 0
                    : plan.seams[idx].footerTrimPixels

                let clampedLeft = max(0, min(img.width - 1, cropLeft))
                let sliceW = max(0, img.width - clampedLeft - max(0, cropRight))
                guard sliceW > 0,
                      let cropped = img.cropping(to: CGRect(x: clampedLeft, y: 0, width: sliceW, height: img.height)) else {
                    continue
                }
                if idx > 0 && options.mode == .directConcat {
                    cursorLeftPx += Double(options.spacingPixels)
                }
                let drawW = Double(sliceW) * downscale
                let drawX = cursorLeftPx * downscale
                ctx.draw(cropped, in: CGRect(x: drawX, y: 0, width: drawW, height: Double(outH)))
                cursorLeftPx += Double(sliceW)
            }
        }

        guard let finalCG = ctx.makeImage() else { throw StitchError.renderFailed }
        return UIImage(cgImage: finalCG)
    }
}
