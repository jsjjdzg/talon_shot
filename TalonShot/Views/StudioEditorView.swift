import PhotosUI
import SwiftUI

enum StudioToolMode: String, CaseIterable, Identifiable {
    case privacy = "AI 打码"
    case markup = "专业标注"
    case mockup = "套壳美化"
    case watermark = "水印"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .privacy: return "eye.slash.fill"
        case .markup: return "pencil.and.outline"
        case .mockup: return "iphone.gen3"
        case .watermark: return "drop.fill"
        }
    }
}

struct StudioEditorView: View {
    @Environment(TalonShotStore.self) private var store
    @State private var activeMode: StudioToolMode = .privacy
    @State private var selectedAnnotationKind: AnnotationKind = .spotlight
    @State private var selectedColor: RGBAColor = .red
    @State private var nextBadgeNumber = 1
    @State private var isComparingOriginal = false
    @State private var showDetectionOverlays = true
    @State private var draftAnnotation: AnnotationItem?
    @State private var textPromptAnchor: CGPoint?
    @State private var pendingLabelText = ""
    @State private var singlePickerItem: PhotosPickerItem?
    @State private var showCollageSheet = false
    @State private var exportedShareImage: UIImage?

    private let palette: [RGBAColor] = [.red, .sky, .emerald, .amber, .white, .ink]

    var body: some View {
        NavigationStack {
            Group {
                if store.editorBaseImage != nil {
                    editorContent
                } else {
                    emptyStudioView
                }
            }
            .background(TalonTheme.canvas)
            .navigationTitle("打码与套壳美化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if store.editorBaseImage != nil {
                        HStack(spacing: 12) {
                            Button {
                                store.undoAnnotation()
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .disabled(!store.canUndo)

                            Button {
                                store.redoAnnotation()
                            } label: {
                                Image(systemName: "arrow.uturn.forward")
                            }
                            .disabled(!store.canRedo)
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showCollageSheet = true
                        } label: {
                            Image(systemName: "square.grid.2x2")
                        }

                        if store.editorBaseImage != nil {
                            Menu {
                                Button {
                                    Task {
                                        if let full = await store.renderFullResolutionStudioImage() {
                                            await store.saveToPhotos(full)
                                        }
                                    }
                                } label: {
                                    Label("无损保存到相册", systemImage: "square.and.arrow.down")
                                }

                                Button {
                                    Task {
                                        if let full = await store.renderFullResolutionStudioImage() {
                                            store.copyToClipboard(full)
                                        }
                                    }
                                } label: {
                                    Label("复制高清图到剪贴板", systemImage: "doc.on.doc")
                                }

                                Button {
                                    Task {
                                        exportedShareImage = await store.renderFullResolutionStudioImage()
                                    }
                                } label: {
                                    Label("准备系统分享", systemImage: "square.and.arrow.up")
                                }
                            } label: {
                                Text("导出")
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showCollageSheet) {
                CollageBuilderSheet()
            }
            .sheet(item: Binding(
                get: { exportedShareImage.map(ShareableImageWrapper.init) },
                set: { if $0 == nil { exportedShareImage = nil } }
            )) { wrapper in
                ShareSheetActivityView(image: wrapper.image)
            }
            .alert("添加文字批注", isPresented: Binding(
                get: { textPromptAnchor != nil },
                set: { if !$0 { textPromptAnchor = nil } }
            )) {
                TextField("输入标注文字", text: $pendingLabelText)
                Button("添加") {
                    if let anchor = textPromptAnchor,
                       !pendingLabelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        store.addAnnotation(AnnotationItem(
                            kind: .text,
                            start: anchor,
                            end: anchor,
                            color: selectedColor,
                            label: pendingLabelText
                        ))
                    }
                    pendingLabelText = ""
                    textPromptAnchor = nil
                }
                Button("取消", role: .cancel) {
                    pendingLabelText = ""
                    textPromptAnchor = nil
                }
            }
            .onChange(of: singlePickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        store.openInStudio(img, autoScanPrivacy: false)
                    }
                    singlePickerItem = nil
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyStudioView: some View {
        ScrollView {
            VStack(spacing: 16) {
                TalonCard(padding: 20) {
                    VStack(spacing: 16) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 42))
                            .foregroundStyle(TalonTheme.brandGradient)

                        VStack(spacing: 6) {
                            Text("AI 隐私打码 · 专业标注 · 颜值套壳")
                                .font(.headline)
                            Text("选一张截图开始编辑，或直接从长截图一键流转过来。")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(TalonTheme.muted)
                        }

                        HStack(spacing: 10) {
                            PhotosPicker(selection: $singlePickerItem, matching: .images, photoLibrary: .shared()) {
                                Label("选一张截图", systemImage: "photo.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(TalonTheme.brand))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                showCollageSheet = true
                            } label: {
                                Label("多图拼版", systemImage: "square.grid.2x2.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(TalonTheme.elevated))
                                    .foregroundStyle(TalonTheme.text)
                            }
                            .buttonStyle(.plain)
                        }

                        if let stitched = store.stitchedImage {
                            Button {
                                store.openInStudio(stitched, autoScanPrivacy: false)
                            } label: {
                                Label("编辑刚才生成的长截图", systemImage: "arrow.right.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Main Editor Layout

    private var editorContent: some View {
        VStack(spacing: 0) {
            // Interactive Image Canvas
            ZStack {
                Color(uiColor: .systemFill).opacity(0.35)

                if let displayImg = isComparingOriginal ? store.editorPreviewBase : (store.editorRenderedImage ?? store.editorPreviewBase) {
                    interactiveCanvas(image: displayImg)
                        .padding(12)
                }

                // Floating compare & reload pills
                VStack {
                    HStack {
                        PhotosPicker(selection: $singlePickerItem, matching: .images, photoLibrary: .shared()) {
                            Label("换图", systemImage: "photo.badge.plus")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if store.isScanningPrivacy || store.isRenderingStudio {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(store.isScanningPrivacy ? "AI 识别隐私中…" : "渲染中…")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                        }

                        Button {} label: {
                            Label("长按对比原图", systemImage: "eye")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in isComparingOriginal = true }
                                .onEnded { _ in isComparingOriginal = false }
                        )
                    }
                    .padding(10)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom Mode Picker + Control Panel
            VStack(spacing: 10) {
                Picker("编辑工具", selection: $activeMode) {
                    ForEach(StudioToolMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.top, 10)

                ScrollView {
                    Group {
                        switch activeMode {
                        case .privacy:
                            privacyControls
                        case .markup:
                            markupControls
                        case .mockup:
                            mockupControls
                        case .watermark:
                            watermarkControls
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
                .frame(height: 225)
            }
            .background(TalonTheme.surface)
            .overlay(alignment: .top) {
                Divider()
            }
        }
    }

    // MARK: - Interactive Canvas Overlay

    private func interactiveCanvas(image: UIImage) -> some View {
        GeometryReader { geo in
            let fitted = aspectFitFrame(imageSize: image.size, container: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: fitted.width, height: fitted.height)
                    .position(x: fitted.midX, y: fitted.midY)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

                // Interactive tap boxes for Vision Privacy Detection (only when mockup framing is off so coordinates match 1:1)
                if activeMode == .privacy && showDetectionOverlays && !store.mockupConfig.enabled && !isComparingOriginal {
                    ForEach(store.detections) { det in
                        let rect = CGRect(
                            x: fitted.minX + det.normalizedRect.minX * fitted.width,
                            y: fitted.minY + det.normalizedRect.minY * fitted.height,
                            width: max(18, det.normalizedRect.width * fitted.width),
                            height: max(16, det.normalizedRect.height * fitted.height)
                        )
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(
                                det.isRedacted ? TalonTheme.accentRed : TalonTheme.brand.opacity(0.65),
                                style: StrokeStyle(lineWidth: det.isRedacted ? 1.8 : 1.1, dash: det.isRedacted ? [] : [4, 3])
                            )
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(det.isRedacted ? TalonTheme.accentRed.opacity(0.14) : TalonTheme.brand.opacity(0.06))
                            )
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .onTapGesture {
                                store.toggleDetection(id: det.id)
                            }
                    }
                }

                // Live draft preview while dragging an annotation
                if let draft = draftAnnotation {
                    draftOverlay(draft, in: fitted)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                activeMode == .markup && !store.mockupConfig.enabled
                    ? DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleMarkupDragChanged(value, in: fitted)
                        }
                        .onEnded { value in
                            handleMarkupDragEnded(value, in: fitted)
                        }
                    : nil
            )
        }
    }

    @ViewBuilder
    private func draftOverlay(_ item: AnnotationItem, in frame: CGRect) -> some View {
        let p1 = CGPoint(x: frame.minX + item.start.x * frame.width, y: frame.minY + item.start.y * frame.height)
        let p2 = CGPoint(x: frame.minX + item.end.x * frame.width, y: frame.minY + item.end.y * frame.height)
        let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))

        switch item.kind {
        case .rectangle, .spotlight, .highlighter:
            RoundedRectangle(cornerRadius: 6)
                .stroke(item.color.swiftUIColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .frame(width: max(4, rect.width), height: max(4, rect.height))
                .position(x: rect.midX, y: rect.midY)
        case .ellipse:
            Ellipse()
                .stroke(item.color.swiftUIColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .frame(width: max(4, rect.width), height: max(4, rect.height))
                .position(x: rect.midX, y: rect.midY)
        case .loupe:
            let r = max(24, hypot(p2.x - p1.x, p2.y - p1.y))
            Circle()
                .stroke(item.color.swiftUIColor, lineWidth: 2.5)
                .frame(width: r * 2, height: r * 2)
                .position(p1)
        case .arrow:
            Path { path in
                path.move(to: p1)
                path.addLine(to: p2)
            }
            .stroke(item.color.swiftUIColor, lineWidth: 3)
        case .mosaicBrush:
            Path { path in
                for (i, pt) in item.points.enumerated() {
                    let mapped = CGPoint(x: frame.minX + pt.x * frame.width, y: frame.minY + pt.y * frame.height)
                    if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
                }
            }
            .stroke(Color.gray.opacity(0.65), style: StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round))
        case .stepBadge, .text:
            EmptyView()
        }
    }

    private func normalizedPoint(_ pt: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(
            x: max(0, min(1, (pt.x - frame.minX) / max(1, frame.width))),
            y: max(0, min(1, (pt.y - frame.minY) / max(1, frame.height)))
        )
    }

    private func handleMarkupDragChanged(_ value: DragGesture.Value, in frame: CGRect) {
        let start = normalizedPoint(value.startLocation, in: frame)
        let current = normalizedPoint(value.location, in: frame)
        if selectedAnnotationKind == .stepBadge || selectedAnnotationKind == .text {
            return
        }
        if selectedAnnotationKind == .mosaicBrush {
            var pts = draftAnnotation?.points ?? [start]
            pts.append(current)
            draftAnnotation = AnnotationItem(kind: .mosaicBrush, start: start, end: current, points: pts, color: selectedColor)
        } else {
            draftAnnotation = AnnotationItem(kind: selectedAnnotationKind, start: start, end: current, color: selectedColor)
        }
    }

    private func handleMarkupDragEnded(_ value: DragGesture.Value, in frame: CGRect) {
        let start = normalizedPoint(value.startLocation, in: frame)
        let end = normalizedPoint(value.location, in: frame)
        defer { draftAnnotation = nil }

        switch selectedAnnotationKind {
        case .stepBadge:
            store.addAnnotation(AnnotationItem(
                kind: .stepBadge,
                start: end,
                end: end,
                color: selectedColor,
                badgeNumber: nextBadgeNumber
            ))
            nextBadgeNumber += 1
        case .text:
            textPromptAnchor = end
        case .mosaicBrush:
            let pts = draftAnnotation?.points ?? [start, end]
            store.addAnnotation(AnnotationItem(kind: .mosaicBrush, start: start, end: end, points: pts, color: selectedColor))
        case .loupe:
            let dist = hypot(end.x - start.x, end.y - start.y)
            let resolvedEnd = dist < 0.03 ? CGPoint(x: min(1, start.x + 0.14), y: start.y) : end
            store.addAnnotation(AnnotationItem(kind: .loupe, start: start, end: resolvedEnd, color: selectedColor))
        default:
            let dist = hypot(end.x - start.x, end.y - start.y)
            guard dist >= 0.015 else { return }
            store.addAnnotation(AnnotationItem(kind: selectedAnnotationKind, start: start, end: end, color: selectedColor))
        }
    }

    private func aspectFitFrame(imageSize: CGSize, container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return .zero
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    // MARK: - Tool Panels

    private var privacyControls: some View {
        @Bindable var bindableStore = store
        return VStack(alignment: .leading, spacing: 12) {
            if store.mockupConfig.enabled {
                Text("提示：请先在「套壳美化」关闭边框后再点击图片选区，或直接用下方分类按钮一键打码。")
                    .font(.caption2)
                    .foregroundStyle(TalonTheme.accentAmber)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await store.scanPrivacyInEditor() }
                } label: {
                    Label(store.detections.isEmpty ? "AI 一键扫描隐私" : "重新扫描", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isScanningPrivacy)

                Button {
                    store.clearAllRedactions()
                } label: {
                    Text("全取消")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .disabled(store.detections.isEmpty)
            }

            Picker("打码样式", selection: $bindableStore.redactionStyle) {
                ForEach(RedactionStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: store.redactionStyle) { _, _ in
                store.scheduleStudioPreviewRender()
            }

            if !store.detections.isEmpty {
                HStack {
                    Text("已打码 \(store.detections.filter(\.isRedacted).count)/\(store.detections.count) 项（点图中框可单独开关）")
                        .font(.caption2)
                        .foregroundStyle(TalonTheme.muted)
                    Spacer()
                    Toggle("显示框", isOn: $showDetectionOverlays)
                        .labelsHidden()
                        .scaleEffect(0.8)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(PrivacyCategory.allCases) { cat in
                            let matching = store.detections.filter { $0.category == cat }
                            if !matching.isEmpty {
                                let allRedacted = matching.allSatisfy(\.isRedacted)
                                Button {
                                    store.setCategoryRedacted(cat, redacted: !allRedacted)
                                } label: {
                                    Label("\(cat.rawValue) (\(matching.count))", systemImage: cat.systemImage)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(allRedacted ? TalonTheme.accentRed.opacity(0.18) : TalonTheme.elevated)
                                        )
                                        .foregroundStyle(allRedacted ? TalonTheme.accentRed : TalonTheme.text)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var markupControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.mockupConfig.enabled {
                Text("提示：请先临时关闭「套壳美化」开关以在原图上进行拖拽标注。")
                    .font(.caption2)
                    .foregroundStyle(TalonTheme.accentAmber)
            } else {
                Text(markupHintText)
                    .font(.caption2)
                    .foregroundStyle(TalonTheme.muted)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AnnotationKind.allCases) { kind in
                        Button {
                            selectedAnnotationKind = kind
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: kind.systemImage)
                                    .font(.callout)
                                Text(kind.rawValue)
                                    .font(.caption2.weight(.medium))
                            }
                            .frame(width: 58, height: 50)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selectedAnnotationKind == kind ? TalonTheme.brand.opacity(0.16) : TalonTheme.elevated)
                            )
                            .foregroundStyle(selectedAnnotationKind == kind ? TalonTheme.brand : TalonTheme.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 12) {
                Text("颜色")
                    .font(.caption)
                    .foregroundStyle(TalonTheme.muted)

                ForEach(Array(palette.enumerated()), id: \.offset) { _, color in
                    Button {
                        selectedColor = color
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(selectedColor == color ? TalonTheme.brand : TalonTheme.separator, lineWidth: selectedColor == color ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if !store.annotations.isEmpty {
                    Button("清空标注", role: .destructive) {
                        store.clearAnnotations()
                        nextBadgeNumber = 1
                    }
                    .font(.caption)
                }
            }
        }
    }

    private var markupHintText: String {
        switch selectedAnnotationKind {
        case .spotlight: return "在图上拖拽框选重点区域，其余画面自动压暗聚焦。"
        case .loupe: return "在目标细节处按住向外拖拽，生成高清圆形放大镜。"
        case .stepBadge: return "点击画面任意位置，按顺序放置 ① ② ③ 步骤标号。"
        case .text: return "点击画面任意位置弹出输入框添加胶囊文字标注。"
        case .mosaicBrush: return "手指直接在画面上自由涂抹马赛克遮挡。"
        default: return "在画面上按住拖拽绘制\(selectedAnnotationKind.rawValue)。"
        }
    }

    private var mockupControls: some View {
        @Bindable var bindableStore = store
        return VStack(alignment: .leading, spacing: 12) {
            Toggle("启用套壳与社媒美化背景", isOn: $bindableStore.mockupConfig.enabled)
                .font(.subheadline.weight(.semibold))

            if store.mockupConfig.enabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DeviceFrameStyle.allCases) { style in
                            Button {
                                store.mockupConfig.frameStyle = style
                            } label: {
                                Text(style.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(store.mockupConfig.frameStyle == style ? TalonTheme.brand.opacity(0.18) : TalonTheme.elevated)
                                    )
                                    .foregroundStyle(store.mockupConfig.frameStyle == style ? TalonTheme.brand : TalonTheme.text)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MockupBackgroundPreset.allCases) { bg in
                            Button {
                                store.mockupConfig.background = bg
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: bg.gradientColors.map(\.swiftUIColor),
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 16, height: 16)
                                    Text(bg.rawValue)
                                        .font(.caption2.weight(.medium))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(store.mockupConfig.background == bg ? TalonTheme.brand.opacity(0.16) : TalonTheme.elevated)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AspectPreset.allCases) { preset in
                            Button {
                                store.mockupConfig.aspectPreset = preset
                            } label: {
                                Text(preset.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(store.mockupConfig.aspectPreset == preset ? TalonTheme.accentPurple.opacity(0.18) : TalonTheme.elevated)
                                    )
                                    .foregroundStyle(store.mockupConfig.aspectPreset == preset ? TalonTheme.accentPurple : TalonTheme.text)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack {
                    Text("边距")
                        .font(.caption)
                        .foregroundStyle(TalonTheme.muted)
                    Slider(value: $bindableStore.mockupConfig.paddingRatio, in: 0.03...0.22)
                    Toggle("灵动岛", isOn: $bindableStore.mockupConfig.showDynamicIsland)
                        .font(.caption)
                        .fixedSize()
                }

                TextField("顶部展示标题（可选，如「年度功能更新」）", text: $bindableStore.mockupConfig.captionTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }
        }
        .onChange(of: store.mockupConfig) { _, _ in
            store.scheduleStudioPreviewRender()
        }
    }

    private var watermarkControls: some View {
        @Bindable var bindableStore = store
        return VStack(alignment: .leading, spacing: 12) {
            Picker("水印样式", selection: $bindableStore.watermark.layout) {
                ForEach(WatermarkLayout.allCases) { layout in
                    Text(layout.rawValue).tag(layout)
                }
            }
            .pickerStyle(.segmented)

            if store.watermark.layout != .none {
                TextField("水印文字（如「仅供审核使用」）", text: $bindableStore.watermark.text)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)

                HStack {
                    Text("透明度 \(Int(store.watermark.opacity * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TalonTheme.muted)
                    Slider(value: $bindableStore.watermark.opacity, in: 0.10...0.75)
                }

                HStack(spacing: 12) {
                    Text("水印颜色")
                        .font(.caption)
                        .foregroundStyle(TalonTheme.muted)
                    Button("白色") { store.watermark.color = .white }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("深灰") { store.watermark.color = .ink }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("天蓝") { store.watermark.color = .sky }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .onChange(of: store.watermark) { _, _ in
            store.scheduleStudioPreviewRender()
        }
    }
}

// MARK: - Multi-Shot Collage Builder Sheet

struct CollageBuilderSheet: View {
    @Environment(TalonShotStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var layout: CollageLayout = .sideBySide
    @State private var background: MockupBackgroundPreset = .ocean
    @State private var aspect: AspectPreset = .xiaohongshu
    @State private var rendered: UIImage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 4, matching: .images, photoLibrary: .shared()) {
                        Label(images.isEmpty ? "选择 2–4 张截图开始拼版" : "重选截图（已选 \(images.count) 张）", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(TalonTheme.brand.opacity(0.14)))
                            .foregroundStyle(TalonTheme.brand)
                    }
                    .buttonStyle(.plain)

                    if let rendered {
                        Image(uiImage: rendered)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: .black.opacity(0.15), radius: 12, y: 5)
                    }

                    TalonCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("拼版模板").font(.caption.weight(.semibold)).foregroundStyle(TalonTheme.muted)
                            Picker("模板", selection: $layout) {
                                ForEach(CollageLayout.allCases) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            Text("背景风格").font(.caption.weight(.semibold)).foregroundStyle(TalonTheme.muted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(MockupBackgroundPreset.allCases) { bg in
                                        Button(bg.rawValue) { background = bg }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(background == bg ? TalonTheme.brand.opacity(0.18) : TalonTheme.elevated))
                                            .foregroundStyle(background == bg ? TalonTheme.brand : TalonTheme.text)
                                            .buttonStyle(.plain)
                                    }
                                }
                            }

                            Text("画布比例").font(.caption.weight(.semibold)).foregroundStyle(TalonTheme.muted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(AspectPreset.allCases.filter { $0 != .auto }) { item in
                                        Button(item.rawValue) { aspect = item }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(aspect == item ? TalonTheme.accentPurple.opacity(0.18) : TalonTheme.elevated))
                                            .foregroundStyle(aspect == item ? TalonTheme.accentPurple : TalonTheme.text)
                                            .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    if let rendered {
                        HStack(spacing: 10) {
                            Button {
                                Task { await store.saveToPhotos(rendered) }
                            } label: {
                                Label("保存相册", systemImage: "square.and.arrow.down.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                store.openInStudio(rendered)
                                dismiss()
                            } label: {
                                Label("继续标注", systemImage: "pencil")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(16)
            }
            .background(TalonTheme.canvas)
            .navigationTitle("多图社媒拼版")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickerItems) { _, items in
                Task {
                    var loaded: [UIImage] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let img = UIImage(data: data) {
                            loaded.append(img)
                        }
                    }
                    images = loaded
                    rerender()
                }
            }
            .onChange(of: layout) { _, _ in rerender() }
            .onChange(of: background) { _, _ in rerender() }
            .onChange(of: aspect) { _, _ in rerender() }
        }
    }

    private func rerender() {
        guard !images.isEmpty else {
            rendered = nil
            return
        }
        let imgs = images
        let l = layout
        let b = background
        let a = aspect
        Task {
            rendered = await Task.detached(priority: .userInitiated) {
                MockupRenderer.renderCollage(images: imgs, layout: l, background: b, aspectPreset: a)
            }.value
        }
    }
}

private struct ShareableImageWrapper: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct ShareSheetActivityView: UIViewControllerRepresentable {
    let image: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
