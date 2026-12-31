import CoreGraphics
import Foundation
import UIKit
import XCTest
@testable import TalonShot

final class TalonShotTests: XCTestCase {

    // MARK: - Synthetic Test Image Builders

    /// Creates a deterministic scrollable vertical canvas with rich varied horizontal bars, circles, and grids
    /// so any two overlapping slices simulate real scrolling app screenshots.
    private func makeRichVerticalMasterCanvas(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Soft light background
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw unique feed cards every 90 pixels with deterministic asymmetric geometry & colors
        var row = 0
        var y = 20
        while y < height - 60 {
            let r = CGFloat(((row * 67 + 29) % 180) + 40) / 255.0
            let g = CGFloat(((row * 113 + 53) % 180) + 40) / 255.0
            let b = CGFloat(((row * 151 + 83) % 180) + 40) / 255.0

            // Card container
            let cardMargin = CGFloat(18 + (row % 3) * 8)
            let cardW = CGFloat(width) - cardMargin * 2
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: cardMargin, y: CGFloat(y), width: cardW, height: 68))

            // Asymmetric avatar / accent stripe (varies left vs right)
            let accentX = (row % 2 == 0) ? (cardMargin + 12) : (cardMargin + cardW - 56)
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: accentX, y: CGFloat(y + 12), width: 42, height: 42))

            // Distinct width text lines
            let lineW1 = CGFloat(90 + (row * 37) % max(40, width - 220))
            let lineW2 = CGFloat(60 + (row * 53) % max(40, width - 240))
            let textX = (row % 2 == 0) ? (cardMargin + 68) : (cardMargin + 16)
            ctx.setFillColor(CGColor(srgbRed: 0.18, green: 0.22, blue: 0.28, alpha: 1))
            ctx.fill(CGRect(x: textX, y: CGFloat(y + 38), width: lineW1, height: 12))
            ctx.setFillColor(CGColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 1))
            ctx.fill(CGRect(x: textX, y: CGFloat(y + 18), width: lineW2, height: 9))

            y += 88
            row += 1
        }
        return ctx.makeImage()!
    }

    /// Wraps a scrolling body slice with an identical fixed top navigation header & fixed bottom tab bar.
    private func makeMockPhoneFrame(
        master: CGImage,
        scrollTopY: Int,
        bodyHeight: Int,
        headerHeight: Int,
        footerHeight: Int
    ) -> UIImage {
        let width = master.width
        let totalHeight = headerHeight + bodyHeight + footerHeight
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Draw body slice (CGImage.cropping uses top-left origin)
        let bodyCrop = master.cropping(to: CGRect(x: 0, y: scrollTopY, width: width, height: bodyHeight))!
        // In CGContext, y=0 is bottom
        ctx.draw(bodyCrop, in: CGRect(x: 0, y: footerHeight, width: width, height: bodyHeight))

        // Fixed top header (status bar + nav bar)
        if headerHeight > 0 {
            ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.14, blue: 0.22, alpha: 1))
            ctx.fill(CGRect(x: 0, y: totalHeight - headerHeight, width: width, height: headerHeight))
            ctx.setFillColor(CGColor(srgbRed: 0.92, green: 0.95, blue: 1.0, alpha: 1))
            ctx.fill(CGRect(x: width / 2 - 48, y: totalHeight - headerHeight + 16, width: 96, height: 14))
        }

        // Fixed bottom footer (tab bar + home indicator)
        if footerHeight > 0 {
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: footerHeight))
            ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.88, blue: 0.92, alpha: 1))
            ctx.fill(CGRect(x: width / 2 - 54, y: 8, width: 108, height: 6))
        }

        return UIImage(cgImage: ctx.makeImage()!)
    }

    // MARK: - StitchEngine Tests

    func testVerticalSmartStitchDetectsOverlapAndStripsFixedBars() throws {
        let width = 420
        let headerH = 60
        let footerH = 44
        let bodyH = 620
        let scrollStep = 400 // true overlap = bodyH - scrollStep = 220 px

        let master = makeRichVerticalMasterCanvas(width: width, height: 1800)
        let frame1 = makeMockPhoneFrame(master: master, scrollTopY: 0, bodyHeight: bodyH, headerHeight: headerH, footerHeight: footerH)
        let frame2 = makeMockPhoneFrame(master: master, scrollTopY: scrollStep, bodyHeight: bodyH, headerHeight: headerH, footerHeight: footerH)
        let frame3 = makeMockPhoneFrame(master: master, scrollTopY: scrollStep * 2, bodyHeight: bodyH, headerHeight: headerH, footerHeight: footerH)

        var opts = StitchOptions()
        opts.direction = .vertical
        opts.mode = .smartOverlap
        opts.stripFixedHeaderFooter = true
        opts.stripStatusBarFromFirst = false
        opts.stripHomeIndicatorFromLast = false

        let result = try StitchEngine.analyzeAndStitch(images: [frame1, frame2, frame3], options: opts)
        XCTAssertEqual(result.plan.seams.count, 2)

        let frameHeight = headerH + bodyH + footerH
        for seam in result.plan.seams {
            XCTAssertTrue(seam.isAutoMatched, "Seam \(seam.pairIndex) should auto-match")
            XCTAssertGreaterThan(seam.confidence, 0.85)
            XCTAssertEqual(seam.headerTrimPixels, headerH, accuracy: 8)
            // Midpoint clean-zone cut trims Frame A well above its bottom footer so zero footer chrome leaks!
            XCTAssertGreaterThanOrEqual(seam.footerTrimPixels, footerH - 4)
            // Exact geometric invariant: total discarded seam height equals frameHeight - scrollStep
            let effectiveStep = frameHeight - (seam.headerTrimPixels + seam.footerTrimPixels + seam.overlapPixels)
            XCTAssertEqual(effectiveStep, scrollStep, accuracy: 3)
        }

        // Expected total height = headerH + (scrollStep * 2 + bodyH) + footerH = 60 + 1420 + 44 = 1524
        let expectedTotal = headerH + scrollStep * 2 + bodyH + footerH
        XCTAssertEqual(result.plan.canvasHeight, expectedTotal, accuracy: 6)
        XCTAssertEqual(result.plan.canvasWidth, width)
    }

    /// Simulates a real modern iOS app with:
    /// - Translucent frosted-glass top nav bar whose brightness shifts with scrolling content + changing clock
    /// - Floating circular FAB button in the bottom-right corner
    /// - Moving right-edge scroll indicator bar
    /// - Translucent bottom tab bar
    func testVerticalStitchHandlesFrostedGlassHeaderFloatingButtonAndScrollbar() throws {
        let width = 420
        let headerH = 72
        let footerH = 52
        let bodyH = 620
        let scrollStep = 360

        let master = makeRichVerticalMasterCanvas(width: width, height: 1800)

        func makeRealisticIOSFrame(scrollTopY: Int, frameIdx: Int) -> UIImage {
            let totalH = headerH + bodyH + footerH
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: nil, width: width, height: totalH, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let bodyCrop = master.cropping(to: CGRect(x: 0, y: scrollTopY, width: width, height: bodyH))!
            ctx.draw(bodyCrop, in: CGRect(x: 0, y: footerH, width: width, height: bodyH))

            // Translucent frosted-glass top nav bar (shifts brightness across frames!)
            let tintShift = CGFloat(frameIdx) * 0.08
            ctx.setFillColor(CGColor(srgbRed: 0.85 - tintShift, green: 0.88 - tintShift * 0.5, blue: 0.94, alpha: 0.86))
            ctx.fill(CGRect(x: 0, y: totalH - headerH, width: width, height: headerH))
            // Changing status bar clock box
            ctx.setFillColor(CGColor(srgbRed: 0.1 + tintShift, green: 0.1, blue: 0.12, alpha: 1))
            ctx.fill(CGRect(x: 24 + frameIdx * 4, y: totalH - 28, width: 46, height: 14))

            // Fixed floating FAB button in lower-right inside scrollable body!
            ctx.setFillColor(CGColor(srgbRed: 0.055, green: 0.647, blue: 0.914, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: width - 78, y: footerH + 26, width: 46, height: 46))

            // Moving right-edge scrollbar
            let barY = totalH - headerH - 90 - frameIdx * 80
            ctx.setFillColor(CGColor(srgbRed: 0.35, green: 0.35, blue: 0.38, alpha: 0.8))
            ctx.fill(CGRect(x: width - 8, y: max(footerH + 10, barY), width: 4, height: 70))

            // Translucent bottom tab bar (also shifts brightness slightly)
            ctx.setFillColor(CGColor(srgbRed: 0.90 - tintShift * 0.6, green: 0.91 - tintShift * 0.4, blue: 0.93, alpha: 0.92))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: footerH))

            return UIImage(cgImage: ctx.makeImage()!)
        }

        let frames = (0..<3).map { makeRealisticIOSFrame(scrollTopY: $0 * scrollStep, frameIdx: $0) }
        var opts = StitchOptions()
        opts.direction = .vertical
        opts.mode = .smartOverlap
        opts.stripFixedHeaderFooter = true
        opts.stripStatusBarFromFirst = false
        opts.stripHomeIndicatorFromLast = false

        let result = try StitchEngine.analyzeAndStitch(images: frames, options: opts)
        XCTAssertEqual(result.plan.seams.count, 2)
        let frameH = headerH + bodyH + footerH
        for seam in result.plan.seams {
            XCTAssertTrue(seam.isAutoMatched, "Frosted-glass seam \(seam.pairIndex) must auto-match")
            XCTAssertGreaterThan(seam.confidence, 0.78)
            let effectiveStep = frameH - (seam.headerTrimPixels + seam.footerTrimPixels + seam.overlapPixels)
            XCTAssertEqual(effectiveStep, scrollStep, accuracy: 4)
        }
        let expectedH = headerH + scrollStep * 2 + bodyH + footerH
        XCTAssertEqual(result.plan.canvasHeight, expectedH, accuracy: 8)
    }

    /// Pixel-level proof that iOS floating Liquid Glass Pill Tab Bars (centered, partial-width, floating above bottom)
    /// NEVER leak even a single pixel into the middle seams of a stitched long screenshot!
    func testVerticalStitchEliminatesFloatingLiquidGlassTabBarFromMiddleSeams() throws {
        let width = 420
        let totalH = 840
        let scrollStep = 340
        let master = makeRichVerticalMasterCanvas(width: width, height: 1800)

        func makeFloatingLiquidGlassFrame(scrollTopY: Int) -> UIImage {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: nil, width: width, height: totalH, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let bodyCrop = master.cropping(to: CGRect(x: 0, y: scrollTopY, width: width, height: totalH))!
            ctx.draw(bodyCrop, in: CGRect(x: 0, y: 0, width: width, height: totalH))

            // Paint a bright neon-magenta floating Liquid Glass Pill Tab Bar (65% wide, floating 24..108px above bottom)
            // so ANY pixel leakage into middle seams is trivially detected!
            let pillW = CGFloat(width) * 0.65
            let pillX = (CGFloat(width) - pillW) / 2.0
            let pillRect = CGRect(x: pillX, y: 24, width: pillW, height: 84)
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.0, blue: 0.86, alpha: 1.0))
            ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 42, cornerHeight: 42, transform: nil))
            ctx.fillPath()

            return UIImage(cgImage: ctx.makeImage()!)
        }

        let frames = (0..<3).map { makeFloatingLiquidGlassFrame(scrollTopY: $0 * scrollStep) }
        var opts = StitchOptions()
        opts.direction = .vertical
        opts.mode = .smartOverlap
        opts.stripFixedHeaderFooter = true
        opts.stripStatusBarFromFirst = false
        opts.stripHomeIndicatorFromLast = false
        opts.stripBottomTabBarFromLast = true

        let result = try StitchEngine.analyzeAndStitch(images: frames, options: opts)
        XCTAssertTrue(result.plan.seams.allSatisfy(\.isAutoMatched))

        // Inspect EVERY pixel of the entire stitched output — with stripBottomTabBarFromLast = true,
        // ZERO neon-magenta Tab Bar pixels should exist anywhere in the entire stitched image!
        let cg = try XCTUnwrap(result.image.cgImage)
        let outW = cg.width
        let outH = cg.height
        var rgba = [UInt8](repeating: 0, count: outW * outH * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        rgba.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: outW * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        }

        var leakedMagentaPixels = 0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            if r > 220 && g < 40 && b > 180 {
                leakedMagentaPixels += 1
            }
        }
        XCTAssertEqual(leakedMagentaPixels, 0, "Floating Liquid Glass Tab Bar leaked \(leakedMagentaPixels) pixels into stitched output!")
    }

    /// Simulates a messy ReplayKit / Screen Recording capture containing:
    /// [TalonShot intro UI, App Switcher noise, Scroll frames with duplicates & bounce-back, Control Center outro]
    func testScrollChainFilterStripsIntroAppSwitcherDuplicatesBouncesAndControlCenterOutro() throws {
        let width = 360
        let headerH = 48
        let footerH = 36
        let bodyH = 540
        let master = makeRichVerticalMasterCanvas(width: width, height: 2200)

        func makeSolidNoiseFrame(seed: Int) -> UIImage {
            let totalH = headerH + bodyH + footerH
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: nil, width: width, height: totalH, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(CGColor(srgbRed: 0.08 * CGFloat(seed % 5 + 1), green: 0.12, blue: 0.25, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalH))
            ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.95, alpha: 1))
            ctx.fill(CGRect(x: 40 + seed * 17, y: 120 + seed * 23, width: 160, height: 180))
            return UIImage(cgImage: ctx.makeImage()!)
        }

        let introTalonShot = makeSolidNoiseFrame(seed: 1)
        let appSwitcher = makeSolidNoiseFrame(seed: 3)
        let controlCenterOutro = makeSolidNoiseFrame(seed: 4)

        // Genuine downward scroll from y=0 to y=1200 with a duplicate at y=0, tiny step at y=60, and bounce-back at y=420!
        let scrollOffsets = [0, 0, 60, 220, 480, 420, 680, 920, 1180]
        let scrollFrames = scrollOffsets.map {
            makeMockPhoneFrame(master: master, scrollTopY: $0, bodyHeight: bodyH, headerHeight: headerH, footerHeight: footerH)
        }

        let rawRecording = [introTalonShot, appSwitcher] + scrollFrames + [controlCenterOutro]
        let keyframes = StitchEngine.selectScrollingKeyframes(from: rawRecording, maxKeyframes: 20)

        // Must have dropped intro, app switcher, duplicate, bounce-back, and control center outro!
        XCTAssertGreaterThanOrEqual(keyframes.count, 4)
        XCTAssertLessThanOrEqual(keyframes.count, 7)

        var opts = StitchOptions()
        opts.direction = .vertical
        opts.mode = .smartOverlap
        opts.stripFixedHeaderFooter = true
        opts.stripStatusBarFromFirst = false
        opts.stripHomeIndicatorFromLast = false

        let stitched = try StitchEngine.analyzeAndStitch(images: keyframes, options: opts)
        XCTAssertTrue(stitched.plan.seams.allSatisfy(\.isAutoMatched), "Every purified keyframe seam must align")
        // Total true scroll span = 1180 + bodyH (540) + headerH (48) + footerH (36) = 1804
        let expectedH = headerH + 1180 + bodyH + footerH
        XCTAssertEqual(stitched.plan.canvasHeight, expectedH, accuracy: 18)
    }

    func testHorizontalSmartStitchDetectsOverlap() throws {
        // Build a rich wide canvas by rotating our vertical master 90°
        let height = 360
        let width = 1200
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for col in 0..<14 {
            let x = col * 84 + 14
            let r = CGFloat(((col * 59 + 41) % 180) + 40) / 255.0
            let g = CGFloat(((col * 97 + 61) % 180) + 40) / 255.0
            let b = CGFloat(((col * 131 + 23) % 180) + 40) / 255.0
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            let barH = CGFloat(90 + (col * 47) % 210)
            let barY = CGFloat(25 + (col * 31) % 90)
            ctx.fill(CGRect(x: CGFloat(x), y: barY, width: 58, height: barH))
        }
        let master = ctx.makeImage()!

        let sliceW = 540
        let stepX = 360 // true overlap = 180 px
        let left = UIImage(cgImage: master.cropping(to: CGRect(x: 0, y: 0, width: sliceW, height: height))!)
        let right = UIImage(cgImage: master.cropping(to: CGRect(x: stepX, y: 0, width: sliceW, height: height))!)

        var opts = StitchOptions()
        opts.direction = .horizontal
        opts.mode = .smartOverlap
        opts.stripFixedHeaderFooter = false

        let res = try StitchEngine.analyzeAndStitch(images: [left, right], options: opts)
        XCTAssertEqual(res.plan.seams.count, 1)
        XCTAssertTrue(res.plan.seams[0].isAutoMatched)
        XCTAssertEqual(res.plan.seams[0].overlapPixels, sliceW - stepX, accuracy: 10)
        XCTAssertEqual(res.plan.canvasWidth, stepX + sliceW, accuracy: 12)
    }

    func testManualSeamOverrideAndPreviewRendering() throws {
        let master = makeRichVerticalMasterCanvas(width: 320, height: 1000)
        let imgA = UIImage(cgImage: master.cropping(to: CGRect(x: 0, y: 0, width: 320, height: 500))!)
        let imgB = UIImage(cgImage: master.cropping(to: CGRect(x: 0, y: 350, width: 320, height: 500))!)

        var opts = StitchOptions()
        opts.mode = .directConcat
        opts.spacingPixels = 10
        opts.stripStatusBarFromFirst = false
        opts.stripHomeIndicatorFromLast = false

        let direct = try StitchEngine.analyzeAndStitch(images: [imgA, imgB], options: opts)
        XCTAssertEqual(direct.plan.canvasHeight, 500 + 500 + 10)

        var customPlan = direct.plan
        customPlan.seams[0].overlapPixels = 150
        opts.mode = .smartOverlap
        let refined = try StitchEngine.render(images: [imgA, imgB], plan: customPlan, options: opts)
        XCTAssertEqual(refined.plan.canvasHeight, 850)

        let seamPreview = StitchEngine.renderSeamPreview(
            first: imgA,
            second: imgB,
            seam: customPlan.seams[0],
            direction: .vertical
        )
        XCTAssertNotNil(seamPreview)
    }

    // MARK: - PrivacyRedactionEngine Tests

    func testSensitivePIIPatternClassification() {
        let sample = "联系人手机号 13812345678，备用 186****9900，邮箱 alice.dev@example.com，转账 ¥12,580.50，微信号：talon_user99，卡号 6222 0210 0112 3456 789"
        let matches = PrivacyRedactionEngine.classifySensitiveSubstrings(in: sample)
        let categories = Set(matches.map(\.0))

        XCTAssertTrue(categories.contains(.phone))
        XCTAssertTrue(categories.contains(.email))
        XCTAssertTrue(categories.contains(.money))
        XCTAssertTrue(categories.contains(.handle))
        XCTAssertTrue(categories.contains(.idOrCard))

        let plain = PrivacyRedactionEngine.classifySensitiveSubstrings(in: "今天天气不错，适合出门散步")
        XCTAssertTrue(plain.isEmpty)
    }

    func testRedactionStylesModifyTargetPixels() {
        let master = makeRichVerticalMasterCanvas(width: 300, height: 300)
        let base = UIImage(cgImage: master)
        let det = PrivacyDetection(
            category: .phone,
            matchedText: "13800138000",
            normalizedRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.3),
            isRedacted: true
        )

        for style in RedactionStyle.allCases {
            let output = PrivacyRedactionEngine.applyRedactions(to: base, detections: [det], style: style)
            XCTAssertEqual(output.cgImage?.width, 300)
            XCTAssertEqual(output.cgImage?.height, 300)
            XCTAssertNotEqual(output.pngData(), base.pngData(), "Redaction style \(style.rawValue) should modify pixels")
        }
    }

    // MARK: - AnnotationRenderer & MockupRenderer Tests

    func testAnnotationRendererCoversAllPrimitivesAndWatermarks() {
        let base = UIImage(cgImage: makeRichVerticalMasterCanvas(width: 400, height: 600))
        let annotations: [AnnotationItem] = [
            AnnotationItem(kind: .spotlight, start: CGPoint(x: 0.15, y: 0.15), end: CGPoint(x: 0.85, y: 0.45)),
            AnnotationItem(kind: .loupe, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.68, y: 0.5), color: .sky),
            AnnotationItem(kind: .arrow, start: CGPoint(x: 0.2, y: 0.7), end: CGPoint(x: 0.7, y: 0.6), color: .red),
            AnnotationItem(kind: .stepBadge, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.2, y: 0.2), color: .emerald, badgeNumber: 1),
            AnnotationItem(kind: .text, start: CGPoint(x: 0.5, y: 0.85), end: CGPoint(x: 0.5, y: 0.85), color: .ink, label: "核心重点"),
            AnnotationItem(kind: .mosaicBrush, start: CGPoint(x: 0.1, y: 0.9), end: CGPoint(x: 0.4, y: 0.9), points: [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.4, y: 0.9)])
        ]
        let wm = WatermarkConfig(layout: .tiled, text: "TalonShot 测试", opacity: 0.28, color: .white)
        let out = AnnotationRenderer.render(base: base, annotations: annotations, watermark: wm)

        XCTAssertEqual(out.cgImage?.width, 400)
        XCTAssertEqual(out.cgImage?.height, 600)
        XCTAssertNotEqual(out.pngData(), base.pngData())
    }

    func testMockupAndCollageAspectRatios() {
        let shot1 = UIImage(cgImage: makeRichVerticalMasterCanvas(width: 390, height: 844))
        let shot2 = UIImage(cgImage: makeRichVerticalMasterCanvas(width: 390, height: 844))

        let mockupCfg = MockupConfig(
            enabled: true,
            background: .blurredSelf,
            frameStyle: .iPhoneTitanium,
            aspectPreset: .xiaohongshu,
            paddingRatio: 0.08,
            showDynamicIsland: true,
            captionTitle: "长截图神器"
        )
        let mocked = MockupRenderer.renderMockup(image: shot1, config: mockupCfg)
        let ratio = CGFloat(mocked.cgImage!.width) / CGFloat(mocked.cgImage!.height)
        XCTAssertEqual(ratio, 3.0 / 4.0, accuracy: 0.015)

        let collage = MockupRenderer.renderCollage(
            images: [shot1, shot2],
            layout: .sideBySide,
            background: .ocean,
            aspectPreset: .square
        )
        XCTAssertNotNil(collage)
        XCTAssertEqual(collage?.cgImage?.width, collage?.cgImage?.height)
    }

    // MARK: - Burst Detection & SharedScrollSessionStore Tests

    func testBurstDetectionGroupsCloseSameSizeScreenshots() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let items = [
            ScreenshotAssetItem(id: "a", creationDate: t0, pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0),
            ScreenshotAssetItem(id: "b", creationDate: t0.addingTimeInterval(10), pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0),
            ScreenshotAssetItem(id: "c", creationDate: t0.addingTimeInterval(25), pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0),
            // Gap > 45s starts a new solo item (should not form a burst)
            ScreenshotAssetItem(id: "d", creationDate: t0.addingTimeInterval(200), pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0),
            // Second burst of 2 items
            ScreenshotAssetItem(id: "e", creationDate: t0.addingTimeInterval(400), pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0),
            ScreenshotAssetItem(id: "f", creationDate: t0.addingTimeInterval(415), pixelWidth: 1179, pixelHeight: 2556, isVideo: false, duration: 0)
        ]

        let bursts = PhotoLibraryService.detectScreenshotBursts(from: items, maxGapSeconds: 45)
        XCTAssertEqual(bursts.count, 2)
        XCTAssertEqual(bursts[0].items.map(\.id), ["e", "f"])
        XCTAssertEqual(bursts[1].items.map(\.id), ["a", "b", "c"])
    }

    func testSharedScrollSessionManifestLifecycle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("talon-shot-session-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SharedScrollSessionStore(baseDirectory: tempDir)
        var manifest = try store.createSession(id: "sess-1")
        let frame1 = store.sessionDirectory(id: "sess-1").appendingPathComponent("frame_0001.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: frame1)

        manifest.frameFilenames = ["frame_0001.jpg"]
        manifest.status = .ready
        manifest.finishedAt = Date()
        manifest.pixelWidth = 1170
        manifest.pixelHeight = 2532
        try store.saveManifest(manifest)

        let latest = store.latestReadySession()
        XCTAssertEqual(latest?.id, "sess-1")
        XCTAssertEqual(store.frameURLs(for: latest!).count, 1)

        store.deleteSession(id: "sess-1")
        XCTAssertNil(store.latestReadySession())
    }
}
