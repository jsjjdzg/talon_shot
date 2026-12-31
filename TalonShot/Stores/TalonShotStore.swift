import AVFoundation
import Foundation
import Observation
import Photos
import SwiftUI
import UIKit

enum TalonTab: String, CaseIterable, Hashable {
    case stitch = "长截图"
    case studio = "打码美化"
    case web = "网页长图"
    case vault = "截图库"

    var systemImage: String {
        switch self {
        case .stitch: return "rectangle.stack.badge.plus"
        case .studio: return "wand.and.stars"
        case .web: return "globe"
        case .vault: return "photo.on.rectangle.angled"
        }
    }
}

@MainActor
@Observable
final class TalonShotStore {
    // MARK: - Navigation & Feedback
    var selectedTab: TalonTab = .stitch
    var toastMessage: String?
    var toastIsError = false
    private var toastTask: Task<Void, Never>?

    // MARK: - Long Screenshot Stitch Workspace
    var sourceImages: [UIImage] = []
    var sourceAssetIDs: [String] = []
    var stitchOptions = StitchOptions()
    var stitchPlan: StitchPlan?
    var stitchedImage: UIImage?
    var isStitching = false
    var stitchStatusText: String = ""
    var stitchProgress: Double = 0
    var pendingBroadcastSession: ScrollBroadcastManifest?

    // MARK: - Studio Editor (Privacy + Pro Markup + Mockup + Watermark)
    var editorBaseImage: UIImage?
    var editorPreviewBase: UIImage?
    var editorRenderedImage: UIImage?
    var isScanningPrivacy = false
    var isRenderingStudio = false
    var detections: [PrivacyDetection] = []
    var ocrLines: [OCRTextLine] = []
    var redactionStyle: RedactionStyle = .gaussianBlur
    var annotations: [AnnotationItem] = []
    var watermark = WatermarkConfig()
    var mockupConfig = MockupConfig()
    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []
    private var renderTask: Task<Void, Never>?

    // MARK: - Photo Library Vault
    var photoAuthStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    var screenshots: [ScreenshotAssetItem] = []
    var screenRecordings: [ScreenshotAssetItem] = []
    var burstGroups: [ScreenshotBurstGroup] = []
    var dismissedBurstID: String?
    var isLoadingVault = false
    var isExporting = false

    /// Most recent burst of >=2 screenshots taken within the last 5 minutes (ready for 1-tap lossless stitch).
    var freshScreenshotBurst: ScreenshotBurstGroup? {
        guard let latest = burstGroups.first,
              latest.id != dismissedBurstID,
              Date().timeIntervalSince(latest.createdAt) <= 300 else {
            return nil
        }
        return latest
    }

    func checkFreshScreenshotBurstOnResume() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photoAuthStatus = status
        guard status == .authorized || status == .limited else { return }
        let result = await Task.detached(priority: .userInitiated) {
            let shots = PhotoLibraryService.fetchRecentScreenshots(limit: 40)
            let bursts = PhotoLibraryService.detectScreenshotBursts(from: shots, maxGapSeconds: 60)
            return (shots, bursts)
        }.value
        if !result.0.isEmpty {
            screenshots = result.0
        }
        burstGroups = result.1
    }

    private let broadcastStore = SharedScrollSessionStore()

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - Toast Helper

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Broadcast Scroll Session Handling

    func refreshPendingBroadcastSession() {
        pendingBroadcastSession = broadcastStore.latestReadySession()
    }

    func importPendingBroadcastSession() async {
        guard let session = pendingBroadcastSession ?? broadcastStore.latestReadySession() else {
            showToast("暂未发现已完成的滚动录屏会话", isError: true)
            return
        }
        let urls = broadcastStore.frameURLs(for: session)
        guard !urls.isEmpty else {
            broadcastStore.deleteSession(id: session.id)
            pendingBroadcastSession = nil
            showToast("录屏帧文件不存在", isError: true)
            return
        }

        isStitching = true
        stitchStatusText = "正在从 \(urls.count) 帧滚动录屏中提纯有效画面…"
        let result: (rawCount: Int, keyframes: [UIImage]) = await Task.detached(priority: .userInitiated) {
            let loaded = urls.compactMap { ImageUtilities.downsampledImage(at: $0, maxPixelDimension: 1800) }
            let filtered = StitchEngine.selectScrollingKeyframes(from: loaded, maxKeyframes: 36)
            return (loaded.count, filtered)
        }.value

        guard !result.keyframes.isEmpty else {
            isStitching = false
            showToast("未检测到有效向下滚动画面，请切到目标页匀速下滑后重试", isError: true)
            return
        }

        sourceImages = result.keyframes
        sourceAssetIDs = []
        stitchOptions.direction = .vertical
        stitchOptions.mode = .smartOverlap
        stitchOptions.stripFixedHeaderFooter = true
        broadcastStore.deleteSession(id: session.id)
        pendingBroadcastSession = nil

        await runStitch()
        showToast("已从 \(result.rawCount) 帧录屏中自动过滤首尾杂帧，提纯 \(result.keyframes.count) 帧拼接")
    }

    func dismissPendingBroadcastSession() {
        if let session = pendingBroadcastSession {
            broadcastStore.deleteSession(id: session.id)
        }
        pendingBroadcastSession = nil
    }

    // MARK: - Stitch Pipeline

    func setSourceImages(_ images: [UIImage], assetIDs: [String] = [], autoStitch: Bool = true) async {
        sourceImages = images
        sourceAssetIDs = assetIDs
        stitchPlan = nil
        stitchedImage = nil
        if autoStitch && !images.isEmpty {
            await runStitch()
        }
    }

    func appendSourceImages(_ images: [UIImage], assetIDs: [String] = []) async {
        sourceImages.append(contentsOf: images)
        sourceAssetIDs.append(contentsOf: assetIDs)
        if !sourceImages.isEmpty {
            await runStitch()
        }
    }

    func removeSourceImage(at index: Int) async {
        guard sourceImages.indices.contains(index) else { return }
        sourceImages.remove(at: index)
        if sourceAssetIDs.indices.contains(index) {
            sourceAssetIDs.remove(at: index)
        }
        if sourceImages.isEmpty {
            stitchedImage = nil
            stitchPlan = nil
        } else {
            await runStitch()
        }
    }

    func moveSourceImage(from sourceIndex: Int, to destinationIndex: Int) async {
        guard sourceImages.indices.contains(sourceIndex),
              sourceImages.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let img = sourceImages.remove(at: sourceIndex)
        sourceImages.insert(img, at: destinationIndex)
        if sourceAssetIDs.count == sourceImages.count {
            let aid = sourceAssetIDs.remove(at: sourceIndex)
            sourceAssetIDs.insert(aid, at: destinationIndex)
        }
        await runStitch()
    }

    func clearStitchWorkspace() {
        sourceImages = []
        sourceAssetIDs = []
        stitchPlan = nil
        stitchedImage = nil
        stitchStatusText = ""
    }

    func runStitch() async {
        guard !sourceImages.isEmpty else {
            stitchedImage = nil
            stitchPlan = nil
            return
        }
        isStitching = true
        stitchStatusText = "正在智能识别重叠区与状态栏…"
        let imgs = sourceImages
        let opts = stitchOptions
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try StitchEngine.analyzeAndStitch(images: imgs, options: opts)
            }.value
            stitchedImage = result.image
            stitchPlan = result.plan
            let autoCount = result.plan.seams.filter(\.isAutoMatched).count
            let totalSeams = result.plan.seams.count
            if totalSeams > 0 {
                stitchStatusText = "已拼接 \(imgs.count) 张 · 自动对齐 \(autoCount)/\(totalSeams) 处接缝 · \(result.plan.canvasWidth)×\(result.plan.canvasHeight)"
            } else {
                stitchStatusText = "\(result.plan.canvasWidth)×\(result.plan.canvasHeight)"
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
            stitchStatusText = ""
        }
        isStitching = false
    }

    func applyUpdatedPlan(_ newPlan: StitchPlan) async {
        guard !sourceImages.isEmpty else { return }
        isStitching = true
        stitchStatusText = "正在按微调接缝重新渲染…"
        let imgs = sourceImages
        let opts = stitchOptions
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try StitchEngine.render(images: imgs, plan: newPlan, options: opts)
            }.value
            stitchedImage = result.image
            stitchPlan = result.plan
            stitchStatusText = "接缝已微调 · \(result.plan.canvasWidth)×\(result.plan.canvasHeight)"
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
        isStitching = false
    }

    func stitchScreenRecording(asset: AVAsset) async {
        isStitching = true
        stitchProgress = 0
        stitchStatusText = "正在从录屏中智能抽帧去重…"
        do {
            let onProgress: @MainActor @Sendable (Double) -> Void = { [weak self] prog in
                self?.stitchProgress = prog
            }
            let frames = try await VideoScrollStitchEngine.extractDistinctFrames(
                from: asset,
                sampleInterval: 0.20,
                maxFrames: 36
            ) { prog in
                Task { await onProgress(prog) }
            }
            sourceImages = frames
            sourceAssetIDs = []
            stitchOptions.direction = .vertical
            stitchOptions.mode = .smartOverlap
            stitchOptions.stripFixedHeaderFooter = true
            await runStitch()
            showToast("已从录屏提纯 \(frames.count) 帧有效滚动并完成无缝拼接")
        } catch {
            isStitching = false
            showToast(error.localizedDescription, isError: true)
        }
    }

    func deleteOriginalSourceScreenshots() async {
        guard !sourceAssetIDs.isEmpty else {
            showToast("当前图片来源不含可清理的相册原图", isError: true)
            return
        }
        do {
            try await PhotoLibraryService.deleteAssets(localIdentifiers: sourceAssetIDs)
            let count = sourceAssetIDs.count
            sourceAssetIDs = []
            showToast("已清理 \(count) 张原始碎片截图")
            await reloadVault()
        } catch {
            showToast("未删除原图：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Studio Editor Pipeline

    func openInStudio(_ image: UIImage, autoScanPrivacy: Bool = false) {
        editorBaseImage = image
        editorPreviewBase = ImageUtilities.previewImage(from: image, maxDimension: 1800)
        editorRenderedImage = editorPreviewBase
        detections = []
        ocrLines = []
        annotations = []
        undoStack = []
        redoStack = []
        watermark = WatermarkConfig()
        mockupConfig = MockupConfig()
        selectedTab = .studio
        if autoScanPrivacy {
            Task { await scanPrivacyInEditor() }
        }
    }

    func scanPrivacyInEditor() async {
        guard let target = editorBaseImage else { return }
        isScanningPrivacy = true
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try PrivacyRedactionEngine.detectPrivacyItems(in: target)
            }.value
            detections = result.detections
            ocrLines = result.ocrLines
            let sensitiveCount = result.detections.filter(\.isRedacted).count
            scheduleStudioPreviewRender()
            if sensitiveCount > 0 {
                showToast("AI 已自动识别并打码 \(sensitiveCount) 处隐私信息")
            } else {
                showToast("识别到 \(result.detections.count) 处文本/区域，可点击任意框手动打码")
            }
        } catch {
            showToast("隐私识别失败：\(error.localizedDescription)", isError: true)
        }
        isScanningPrivacy = false
    }

    func toggleDetection(id: UUID) {
        guard let idx = detections.firstIndex(where: { $0.id == id }) else { return }
        detections[idx].isRedacted.toggle()
        scheduleStudioPreviewRender()
    }

    func setCategoryRedacted(_ category: PrivacyCategory, redacted: Bool) {
        var changed = false
        for idx in detections.indices where detections[idx].category == category {
            if detections[idx].isRedacted != redacted {
                detections[idx].isRedacted = redacted
                changed = true
            }
        }
        if changed {
            scheduleStudioPreviewRender()
        }
    }

    func clearAllRedactions() {
        for idx in detections.indices {
            detections[idx].isRedacted = false
        }
        scheduleStudioPreviewRender()
    }

    func addAnnotation(_ item: AnnotationItem) {
        undoStack.append(annotations)
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        annotations.append(item)
        scheduleStudioPreviewRender()
    }

    func undoAnnotation() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = prev
        scheduleStudioPreviewRender()
    }

    func redoAnnotation() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        scheduleStudioPreviewRender()
    }

    func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        undoStack.append(annotations)
        redoStack.removeAll()
        annotations = []
        scheduleStudioPreviewRender()
    }

    func scheduleStudioPreviewRender() {
        guard let previewBase = editorPreviewBase else { return }
        let currentDetections = detections
        let currentStyle = redactionStyle
        let currentAnnotations = annotations
        let currentWatermark = watermark
        let currentMockup = mockupConfig

        renderTask?.cancel()
        isRenderingStudio = true
        renderTask = Task { [weak self] in
            let output = await Task.detached(priority: .userInitiated) {
                Self.composeImage(
                    base: previewBase,
                    detections: currentDetections,
                    redactionStyle: currentStyle,
                    annotations: currentAnnotations,
                    watermark: currentWatermark,
                    mockup: currentMockup
                )
            }.value
            guard !Task.isCancelled else { return }
            self?.editorRenderedImage = output
            self?.isRenderingStudio = false
        }
    }

    func renderFullResolutionStudioImage() async -> UIImage? {
        guard let base = editorBaseImage else { return nil }
        let currentDetections = detections
        let currentStyle = redactionStyle
        let currentAnnotations = annotations
        let currentWatermark = watermark
        let currentMockup = mockupConfig
        return await Task.detached(priority: .userInitiated) {
            Self.composeImage(
                base: base,
                detections: currentDetections,
                redactionStyle: currentStyle,
                annotations: currentAnnotations,
                watermark: currentWatermark,
                mockup: currentMockup
            )
        }.value
    }

    nonisolated static func composeImage(
        base: UIImage,
        detections: [PrivacyDetection],
        redactionStyle: RedactionStyle,
        annotations: [AnnotationItem],
        watermark: WatermarkConfig,
        mockup: MockupConfig
    ) -> UIImage {
        let step1 = PrivacyRedactionEngine.applyRedactions(to: base, detections: detections, style: redactionStyle)
        let step2 = AnnotationRenderer.render(base: step1, annotations: annotations, watermark: watermark)
        let step3 = MockupRenderer.renderMockup(image: step2, config: mockup)
        return step3
    }

    // MARK: - Export Helpers

    func saveToPhotos(_ image: UIImage) async {
        isExporting = true
        defer { isExporting = false }
        do {
            try await PhotoLibraryService.saveLosslessPNG(image)
            showToast("已无损保存到系统相册")
            await reloadVault()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func copyToClipboard(_ image: UIImage) {
        PhotoLibraryService.copyToPasteboard(image)
        showToast("已复制到剪贴板，可直接粘贴发送")
    }

    // MARK: - Photo Vault

    func reloadVault() async {
        let status = await PhotoLibraryService.requestAuthorization()
        photoAuthStatus = status
        guard status == .authorized || status == .limited else { return }
        isLoadingVault = true
        let result = await Task.detached(priority: .userInitiated) {
            let shots = PhotoLibraryService.fetchRecentScreenshots(limit: 80)
            let videos = PhotoLibraryService.fetchRecentScreenRecordings(limit: 24)
            let bursts = PhotoLibraryService.detectScreenshotBursts(from: shots)
            return (shots, videos, bursts)
        }.value
        screenshots = result.0
        screenRecordings = result.1
        burstGroups = result.2
        isLoadingVault = false
    }

    func loadBurstIntoStitch(_ burst: ScreenshotBurstGroup) async {
        isStitching = true
        stitchStatusText = "正在加载 \(burst.items.count) 张连续截图…"
        var images: [UIImage] = []
        var ids: [String] = []
        for item in burst.items {
            if let img = await PhotoLibraryService.loadFullImage(for: item.id) {
                images.append(img)
                ids.append(item.id)
            }
        }
        isStitching = false
        guard !images.isEmpty else {
            showToast("读取连续截图失败", isError: true)
            return
        }
        selectedTab = .stitch
        await setSourceImages(images, assetIDs: ids, autoStitch: true)
    }
}
