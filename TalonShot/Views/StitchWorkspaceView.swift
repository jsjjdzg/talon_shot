import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct StitchWorkspaceView: View {
    @Environment(TalonShotStore.self) private var store
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var videoPickerItem: PhotosPickerItem?
    @State private var showLiveScrollSheet = false
    @State private var showSeamAdjuster = false
    @State private var showFullPreview = false
    @State private var showDeleteOriginalsConfirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let pending = store.pendingBroadcastSession {
                        pendingBroadcastBanner(pending)
                    }

                    if let freshBurst = store.freshScreenshotBurst {
                        freshBurstHeroBanner(freshBurst)
                    }

                    quickEntryGrid

                    if !store.burstGroups.isEmpty {
                        recentBurstsStrip
                    }

                    if !store.sourceImages.isEmpty {
                        sourceSequenceCard
                        stitchOptionsCard
                        stitchedPreviewCard
                    } else {
                        emptyGuideCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(TalonTheme.canvas)
            .navigationTitle("TalonShot 长截图")
            .toolbar {
                if !store.sourceImages.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空") {
                            store.clearStitchWorkspace()
                        }
                        .foregroundStyle(TalonTheme.accentRed)
                    }
                }
            }
            .sheet(isPresented: $showLiveScrollSheet) {
                LiveScrollCaptureSheet()
            }
            .sheet(isPresented: $showSeamAdjuster) {
                if let plan = store.stitchPlan {
                    SeamAdjusterView(images: store.sourceImages, plan: plan) { updated in
                        Task { await store.applyUpdatedPlan(updated) }
                    }
                }
            }
            .fullScreenCover(isPresented: $showFullPreview) {
                if let img = store.stitchedImage {
                    ZoomableImageSheet(image: img, title: "长图高清预览")
                }
            }
            .confirmationDialog(
                "清理 \(store.sourceAssetIDs.count) 张原始碎片截图？",
                isPresented: $showDeleteOriginalsConfirm,
                titleVisibility: .visible
            ) {
                Button("移至相册「最近删除」", role: .destructive) {
                    Task { await store.deleteOriginalSourceScreenshots() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("系统会弹出二次确认，删除后的截图仍可在系统相册「最近删除」中恢复。")
            }
            .onChange(of: photoPickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await loadPickedPhotos(items)
                    photoPickerItems = []
                }
            }
            .onChange(of: videoPickerItem) { _, item in
                guard let item else { return }
                Task {
                    await loadPickedVideo(item)
                    videoPickerItem = nil
                }
            }
            .task {
                store.refreshPendingBroadcastSession()
                if store.screenshots.isEmpty && (store.photoAuthStatus == .authorized || store.photoAuthStatus == .limited) {
                    await store.reloadVault()
                }
            }
        }
    }

    // MARK: - Subviews

    private func freshBurstHeroBanner(_ burst: ScreenshotBurstGroup) -> some View {
        TalonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("刚截了 \(burst.items.count) 张连续截图", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(TalonTheme.brand)
                    Spacer()
                    TalonBadge(text: "无损推荐", color: TalonTheme.brand)
                }
                Text("系统原生截图画质最高、零录屏模糊与毛玻璃残影，点一下立刻自动拼好并支持清理碎片原图。")
                    .font(.caption)
                    .foregroundStyle(TalonTheme.muted)
                HStack(spacing: 10) {
                    Button {
                        store.dismissedBurstID = burst.id
                        Task { await store.loadBurstIntoStitch(burst) }
                    } label: {
                        Label("一键无损秒拼", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("忽略") {
                        store.dismissedBurstID = burst.id
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func pendingBroadcastBanner(_ session: ScrollBroadcastManifest) -> some View {
        TalonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("检测到新滚动录屏", systemImage: "record.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(TalonTheme.accentGreen)
                    Spacer()
                    TalonBadge(text: "\(session.frameFilenames.count) 帧就绪", color: TalonTheme.accentGreen)
                }
                Text("刚从控制中心完成的滚动截屏已缓存，点击立即智能去重拼成长图。")
                    .font(.caption)
                    .foregroundStyle(TalonTheme.muted)
                HStack(spacing: 10) {
                    Button {
                        Task { await store.importPendingBroadcastSession() }
                    } label: {
                        Label("一键拼接", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("忽略") {
                        store.dismissPendingBroadcastSession()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var quickEntryGrid: some View {
        HStack(spacing: 10) {
            PhotosPicker(
                selection: $photoPickerItems,
                maxSelectionCount: 30,
                matching: .images,
                photoLibrary: .shared()
            ) {
                entryTile(
                    title: "相册拼长图",
                    subtitle: "多图自动去重",
                    icon: "photo.stack.fill",
                    color: TalonTheme.brand
                )
            }
            .buttonStyle(.plain)

            Button {
                showLiveScrollSheet = true
            } label: {
                entryTile(
                    title: "滚动录屏",
                    subtitle: "控制中心边滑边拼",
                    icon: "record.circle.fill",
                    color: TalonTheme.accentPurple
                )
            }
            .buttonStyle(.plain)

            PhotosPicker(
                selection: $videoPickerItem,
                matching: .videos,
                photoLibrary: .shared()
            ) {
                entryTile(
                    title: "录屏转长图",
                    subtitle: "视频智能抽帧",
                    icon: "film.stack.fill",
                    color: TalonTheme.accentGreen
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func entryTile(title: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.14)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TalonTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(TalonTheme.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(TalonTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(TalonTheme.separator.opacity(0.28), lineWidth: 0.6)
        )
    }

    private var recentBurstsStrip: some View {
        TalonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("自动发现连续截图", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TalonTheme.text)
                    Spacer()
                    Text("一键拼合")
                        .font(.caption2)
                        .foregroundStyle(TalonTheme.muted)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.burstGroups.prefix(6)) { burst in
                            Button {
                                Task { await store.loadBurstIntoStitch(burst) }
                            } label: {
                                HStack(spacing: 8) {
                                    if let first = burst.items.first {
                                        PhotoAssetThumbnail(assetID: first.id, size: CGSize(width: 40, height: 54))
                                            .frame(width: 34, height: 46)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(burst.items.count) 张连续截图")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(TalonTheme.text)
                                        Text(burst.createdAt, format: .dateTime.month().day().hour().minute())
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(TalonTheme.muted)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(TalonTheme.elevated))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var sourceSequenceCard: some View {
        TalonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("已选截图顺序（\(store.sourceImages.count) 张）")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if store.sourceImages.count > 2 {
                        Button("去首张") {
                            Task { await store.removeSourceImage(at: 0) }
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("去尾张") {
                            Task { await store.removeSourceImage(at: store.sourceImages.count - 1) }
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: 20,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        Label("追加", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(store.sourceImages.enumerated()), id: \.offset) { idx, img in
                            VStack(spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 68, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(alignment: .topLeading) {
                                            Text("\(idx + 1)")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Color.black.opacity(0.68)))
                                                .padding(4)
                                        }

                                    Button {
                                        Task { await store.removeSourceImage(at: idx) }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.callout)
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.black.opacity(0.7))
                                    }
                                    .offset(x: 4, y: -4)
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        Task { await store.moveSourceImage(from: idx, to: idx - 1) }
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .disabled(idx == 0)

                                    Button {
                                        Task { await store.moveSourceImage(from: idx, to: idx + 1) }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .disabled(idx == store.sourceImages.count - 1)
                                }
                                .foregroundStyle(TalonTheme.muted)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var stitchOptionsCard: some View {
        @Bindable var bindableStore = store
        return TalonCard(padding: 14) {
            VStack(spacing: 12) {
                Picker("方向", selection: $bindableStore.stitchOptions.direction) {
                    ForEach(StitchDirection.allCases) { dir in
                        Text(dir.rawValue).tag(dir)
                    }
                }
                .pickerStyle(.segmented)

                Picker("拼接方式", selection: $bindableStore.stitchOptions.mode) {
                    ForEach(StitchMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if store.stitchOptions.direction == .vertical {
                    VStack(spacing: 8) {
                        Toggle("自动去除中间毛玻璃导航栏 / 悬浮 Tab 栏", isOn: $bindableStore.stitchOptions.stripFixedHeaderFooter)
                            .font(.footnote)
                        Toggle("顺便裁掉末图底部 Tab 栏（纯内容长图）", isOn: $bindableStore.stitchOptions.stripBottomTabBarFromLast)
                            .font(.caption)
                        HStack(spacing: 14) {
                            Toggle("去首图状态栏", isOn: $bindableStore.stitchOptions.stripStatusBarFromFirst)
                                .font(.caption)
                            Toggle("去末图小白条", isOn: $bindableStore.stitchOptions.stripHomeIndicatorFromLast)
                                .font(.caption)
                        }
                    }
                }
            }
            .onChange(of: store.stitchOptions) { _, _ in
                Task { await store.runStitch() }
            }
        }
    }

    private var stitchedPreviewCard: some View {
        TalonCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("长图预览")
                            .font(.headline)
                        if !store.stitchStatusText.isEmpty {
                            Text(store.stitchStatusText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(TalonTheme.muted)
                        }
                    }
                    Spacer()
                    if let plan = store.stitchPlan, !plan.seams.isEmpty {
                        Button {
                            showSeamAdjuster = true
                        } label: {
                            Label("微调接缝", systemImage: "slider.horizontal.3")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(TalonTheme.elevated)
                        .frame(minHeight: 280, maxHeight: 460)

                    if store.isStitching {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(store.stitchStatusText.isEmpty ? "正在智能拼接…" : store.stitchStatusText)
                                .font(.caption)
                                .foregroundStyle(TalonTheme.muted)
                        }
                    } else if let img = store.stitchedImage {
                        ScrollView([.vertical, .horizontal], showsIndicators: true) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(
                                    maxWidth: store.stitchOptions.direction == .vertical ? 340 : 1200,
                                    maxHeight: store.stitchOptions.direction == .horizontal ? 320 : .infinity
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .padding(10)
                                .onTapGesture { showFullPreview = true }
                        }
                        .frame(maxHeight: 440)
                        .overlay(alignment: .bottomTrailing) {
                            Button {
                                showFullPreview = true
                            } label: {
                                Label("全屏查看", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .padding(10)
                        }
                    }
                }

                if let img = store.stitchedImage {
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.saveToPhotos(img) }
                        } label: {
                            Label("无损保存", systemImage: "square.and.arrow.down.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isExporting)

                        Button {
                            store.openInStudio(img, autoScanPrivacy: false)
                        } label: {
                            Label("打码 / 套壳", systemImage: "wand.and.stars")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: 10) {
                        Button {
                            store.copyToClipboard(img)
                        } label: {
                            Label("复制图片", systemImage: "doc.on.doc")
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        ShareLink(
                            item: Image(uiImage: img),
                            preview: SharePreview("TalonShot 长截图", image: Image(uiImage: img))
                        ) {
                            Label("系统分享", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if !store.sourceAssetIDs.isEmpty {
                            Button(role: .destructive) {
                                showDeleteOriginalsConfirm = true
                            } label: {
                                Label("清原图", systemImage: "trash")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private var emptyGuideCard: some View {
        TalonCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.title2)
                        .foregroundStyle(TalonTheme.brand)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("4 种方式，轻松搞定任何长截图")
                            .font(.headline)
                        Text("100% 端侧本地处理，画质无损、不上传云端")
                            .font(.caption)
                            .foregroundStyle(TalonTheme.muted)
                    }
                }

                Divider()

                guideItem(icon: "photo.stack", title: "相册多图智能拼长图", desc: "支持聊天记录、长文档、商品详情；自动找重叠区并裁掉重复状态栏/底部黑条，接缝支持 1px 手动微调。")
                guideItem(icon: "record.circle", title: "控制中心实时滚动长截图", desc: "无需反复按截屏键，开启滚动截屏后切到任意 App 匀速下滑即可。")
                guideItem(icon: "film", title: "录屏视频抽帧长截图", desc: "直接导入系统录屏视频，自动剔除静止帧并无缝拼成高清长图。")
                guideItem(icon: "globe", title: "整页网页长截图", desc: "切换到「网页长图」Tab，输入链接一键导出完整高清网页。")
            }
        }
    }

    private func guideItem(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TalonTheme.brand)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(TalonTheme.muted)
            }
        }
    }

    // MARK: - Pickers Loading

    private func loadPickedPhotos(_ items: [PhotosPickerItem]) async {
        var loaded: [UIImage] = []
        var assetIDs: [String] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                loaded.append(img)
                if let id = item.itemIdentifier {
                    assetIDs.append(id)
                }
            }
        }
        guard !loaded.isEmpty else {
            store.showToast("未能读取所选图片", isError: true)
            return
        }
        if store.sourceImages.isEmpty {
            await store.setSourceImages(loaded, assetIDs: assetIDs.count == loaded.count ? assetIDs : [], autoStitch: true)
        } else {
            await store.appendSourceImages(loaded, assetIDs: assetIDs.count == loaded.count ? assetIDs : [])
        }
    }

    private func loadPickedVideo(_ item: PhotosPickerItem) async {
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovieFile.self) else {
                store.showToast("无法读取所选视频", isError: true)
                return
            }
            let asset = AVURLAsset(url: movie.url)
            await store.stitchScreenRecording(asset: asset)
            try? FileManager.default.removeItem(at: movie.url)
        } catch {
            store.showToast("读取录屏视频失败：\(error.localizedDescription)", isError: true)
        }
    }
}

nonisolated struct PickedMovieFile: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent("talon-video-\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: dst)
            return Self(url: dst)
        }
    }
}

struct ZoomableImageSheet: View {
    let image: UIImage
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: UIScreen.main.bounds.width * zoom)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { val in
                                zoom = max(1.0, min(4.0, val.magnification))
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            zoom = zoom > 1.2 ? 1.0 : 2.2
                        }
                    }
            }
            .background(Color.black)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
    }
}
