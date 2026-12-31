import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Stitch Models

nonisolated enum StitchDirection: String, CaseIterable, Identifiable, Codable, Sendable {
    case vertical = "竖向长图"
    case horizontal = "横向拼接"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .vertical: return "rectangle.split.1x2"
        case .horizontal: return "rectangle.split.2x1"
        }
    }
}

nonisolated enum StitchMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case smartOverlap = "智能无缝去重"
    case directConcat = "直接无重叠拼合"

    var id: String { rawValue }
}

nonisolated struct StitchOptions: Equatable, Sendable {
    var direction: StitchDirection = .vertical
    var mode: StitchMode = .smartOverlap
    var stripFixedHeaderFooter: Bool = true
    var stripStatusBarFromFirst: Bool = false
    var stripHomeIndicatorFromLast: Bool = true
    var stripBottomTabBarFromLast: Bool = false
    var spacingPixels: Int = 0
    var maxOutputPixels: Int = 18_000

    init(
        direction: StitchDirection = .vertical,
        mode: StitchMode = .smartOverlap,
        stripFixedHeaderFooter: Bool = true,
        stripStatusBarFromFirst: Bool = false,
        stripHomeIndicatorFromLast: Bool = true,
        stripBottomTabBarFromLast: Bool = false,
        spacingPixels: Int = 0,
        maxOutputPixels: Int = 18_000
    ) {
        self.direction = direction
        self.mode = mode
        self.stripFixedHeaderFooter = stripFixedHeaderFooter
        self.stripStatusBarFromFirst = stripStatusBarFromFirst
        self.stripHomeIndicatorFromLast = stripHomeIndicatorFromLast
        self.stripBottomTabBarFromLast = stripBottomTabBarFromLast
        self.spacingPixels = spacingPixels
        self.maxOutputPixels = maxOutputPixels
    }
}

/// Adjustable seam parameters between image[pairIndex] and image[pairIndex + 1].
nonisolated struct SeamAdjustment: Identifiable, Equatable, Sendable {
    let pairIndex: Int
    var overlapPixels: Int
    var headerTrimPixels: Int
    var footerTrimPixels: Int
    var confidence: Double
    var isAutoMatched: Bool

    var id: Int { pairIndex }
}

nonisolated struct StitchPlan: Equatable, Sendable {
    var direction: StitchDirection
    var canvasWidth: Int
    var canvasHeight: Int
    var firstHeaderTrim: Int
    var lastFooterTrim: Int
    var seams: [SeamAdjustment]
}

// MARK: - Privacy Redaction Models

nonisolated enum PrivacyCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case phone = "手机号"
    case idOrCard = "卡号/证件"
    case money = "金额数字"
    case email = "邮箱地址"
    case handle = "账号/微信"
    case face = "人脸"
    case customText = "文本块"

    var id: String { rawValue }

    var isSensitiveByDefault: Bool {
        self != .customText
    }

    var systemImage: String {
        switch self {
        case .phone: return "phone.fill"
        case .idOrCard: return "creditcard.fill"
        case .money: return "yensign.circle.fill"
        case .email: return "envelope.fill"
        case .handle: return "at"
        case .face: return "face.smiling"
        case .customText: return "text.viewfinder"
        }
    }
}

nonisolated enum RedactionStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case gaussianBlur = "高斯模糊"
    case pixelate = "马赛克"
    case solidBlack = "纯色遮挡"

    var id: String { rawValue }
}

/// Coordinates are normalized in top-left origin [0, 1] x [0, 1].
nonisolated struct PrivacyDetection: Identifiable, Equatable, Sendable {
    let id: UUID
    let category: PrivacyCategory
    let matchedText: String
    let normalizedRect: CGRect
    var isRedacted: Bool

    init(
        id: UUID = UUID(),
        category: PrivacyCategory,
        matchedText: String,
        normalizedRect: CGRect,
        isRedacted: Bool
    ) {
        self.id = id
        self.category = category
        self.matchedText = matchedText
        self.normalizedRect = normalizedRect
        self.isRedacted = isRedacted
    }
}

// MARK: - Annotation Models

nonisolated enum AnnotationKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case spotlight = "聚光灯"
    case loupe = "放大镜"
    case arrow = "箭头"
    case rectangle = "方框"
    case ellipse = "圆框"
    case stepBadge = "序号"
    case highlighter = "荧光笔"
    case mosaicBrush = "涂抹码"
    case text = "文字"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .spotlight: return "flashlight.on.fill"
        case .loupe: return "magnifyingglass.circle.fill"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .stepBadge: return "1.circle.fill"
        case .highlighter: return "highlighter"
        case .mosaicBrush: return "checkerboard.rectangle"
        case .text: return "textformat"
        }
    }
}

nonisolated struct RGBAColor: Equatable, Codable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    static let red = RGBAColor(r: 0.94, g: 0.27, b: 0.27, a: 1)
    static let sky = RGBAColor(r: 0.055, g: 0.647, blue: 0.914, a: 1)
    static let emerald = RGBAColor(r: 0.063, g: 0.725, b: 0.506, a: 1)
    static let amber = RGBAColor(r: 0.96, g: 0.68, b: 0.05, a: 1)
    static let white = RGBAColor(r: 1, g: 1, b: 1, a: 1)
    static let ink = RGBAColor(r: 0.09, g: 0.11, b: 0.15, a: 1)

    init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(r: Double, g: Double, blue: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = blue
        self.a = a
    }

    var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// All points and rects are normalized to [0, 1] in top-left origin so annotations stay crisp at any resolution.
nonisolated struct AnnotationItem: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint]
    var color: RGBAColor
    var lineWidthRatio: Double
    var label: String
    var badgeNumber: Int
    var loupeZoom: Double

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint] = [],
        color: RGBAColor = .red,
        lineWidthRatio: Double = 0.008,
        label: String = "",
        badgeNumber: Int = 1,
        loupeZoom: Double = 2.2
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.points = points
        self.color = color
        self.lineWidthRatio = lineWidthRatio
        self.label = label
        self.badgeNumber = badgeNumber
        self.loupeZoom = loupeZoom
    }

    var normalizedRect: CGRect {
        let minX = min(start.x, end.x)
        let minY = min(start.y, end.y)
        let w = abs(end.x - start.x)
        let h = abs(end.y - start.y)
        return CGRect(x: minX, y: minY, width: w, height: h)
    }
}

nonisolated enum WatermarkLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "无水印"
    case tiled = "全屏防盗平铺"
    case bottomRight = "右下角标"

    var id: String { rawValue }
}

nonisolated struct WatermarkConfig: Equatable, Codable, Sendable {
    var layout: WatermarkLayout = .none
    var text: String = "TalonShot"
    var opacity: Double = 0.24
    var color: RGBAColor = .white

    init(
        layout: WatermarkLayout = .none,
        text: String = "TalonShot",
        opacity: Double = 0.24,
        color: RGBAColor = .white
    ) {
        self.layout = layout
        self.text = text
        self.opacity = opacity
        self.color = color
    }
}

// MARK: - Mockup & Collage Models

nonisolated enum MockupBackgroundPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case ocean = "深海蓝"
    case aurora = "极光紫"
    case sunset = "晚霞橙"
    case mint = "薄荷青"
    case graphite = "暗夜钛"
    case paper = "极简白"
    case blurredSelf = "主色毛玻璃"

    var id: String { rawValue }

    var gradientColors: [RGBAColor] {
        switch self {
        case .ocean:
            return [RGBAColor(r: 0.06, g: 0.16, b: 0.36), RGBAColor(r: 0.05, g: 0.56, b: 0.78)]
        case .aurora:
            return [RGBAColor(r: 0.18, g: 0.10, b: 0.42), RGBAColor(r: 0.58, g: 0.24, b: 0.88)]
        case .sunset:
            return [RGBAColor(r: 0.88, g: 0.34, b: 0.28), RGBAColor(r: 0.96, g: 0.69, b: 0.26)]
        case .mint:
            return [RGBAColor(r: 0.05, g: 0.46, b: 0.44), RGBAColor(r: 0.20, g: 0.82, b: 0.66)]
        case .graphite:
            return [RGBAColor(r: 0.09, g: 0.10, b: 0.13), RGBAColor(r: 0.22, g: 0.24, b: 0.30)]
        case .paper:
            return [RGBAColor(r: 0.96, g: 0.97, b: 0.99), RGBAColor(r: 0.89, g: 0.92, b: 0.96)]
        case .blurredSelf:
            return [RGBAColor(r: 0.15, g: 0.20, b: 0.28), RGBAColor(r: 0.25, g: 0.32, b: 0.42)]
        }
    }
}

nonisolated enum AspectPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "自适应"
    case xiaohongshu = "小红书 3:4"
    case square = "朋友圈 1:1"
    case widescreen = "横屏 16:9"
    case story = "竖屏 9:16"

    var id: String { rawValue }

    var aspectRatio: CGFloat? {
        switch self {
        case .auto: return nil
        case .xiaohongshu: return 3.0 / 4.0
        case .square: return 1.0
        case .widescreen: return 16.0 / 9.0
        case .story: return 9.0 / 16.0
        }
    }
}

nonisolated enum DeviceFrameStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "无边框"
    case cleanCard = "圆角投影"
    case iPhoneTitanium = "iPhone 钛金属套壳"
    case iPhoneMidnight = "iPhone 午夜黑套壳"

    var id: String { rawValue }
}

nonisolated struct MockupConfig: Equatable, Codable, Sendable {
    var enabled: Bool = false
    var background: MockupBackgroundPreset = .ocean
    var frameStyle: DeviceFrameStyle = .iPhoneTitanium
    var aspectPreset: AspectPreset = .auto
    var paddingRatio: Double = 0.08
    var cornerRadiusRatio: Double = 0.055
    var shadowStrength: Double = 0.35
    var showDynamicIsland: Bool = true
    var captionTitle: String = ""

    init(
        enabled: Bool = false,
        background: MockupBackgroundPreset = .ocean,
        frameStyle: DeviceFrameStyle = .iPhoneTitanium,
        aspectPreset: AspectPreset = .auto,
        paddingRatio: Double = 0.08,
        cornerRadiusRatio: Double = 0.055,
        shadowStrength: Double = 0.35,
        showDynamicIsland: Bool = true,
        captionTitle: String = ""
    ) {
        self.enabled = enabled
        self.background = background
        self.frameStyle = frameStyle
        self.aspectPreset = aspectPreset
        self.paddingRatio = paddingRatio
        self.cornerRadiusRatio = cornerRadiusRatio
        self.shadowStrength = shadowStrength
        self.showDynamicIsland = showDynamicIsland
        self.captionTitle = captionTitle
    }
}

nonisolated enum CollageLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case sideBySide = "双图并排"
    case threeUp = "三图横排"
    case grid2x2 = "四宫格"
    case cascadeStack = "错落叠放"

    var id: String { rawValue }
}

// MARK: - OCR Models

nonisolated struct OCRTextLine: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let confidence: Float
    let normalizedRect: CGRect

    init(id: UUID = UUID(), text: String, confidence: Float, normalizedRect: CGRect) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.normalizedRect = normalizedRect
    }
}
