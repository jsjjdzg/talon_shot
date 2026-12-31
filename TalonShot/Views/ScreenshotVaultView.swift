import Photos
import SwiftUI

enum VaultFilter: String, CaseIterable, Identifiable {
    case screenshots = "系统截图"
    case bursts = "连续组"
    case recordings = "屏幕录制"

    var id: String { rawValue }
}

struct ScreenshotVaultView: View {
    @Environment(TalonShotStore.self) private var store
    @State private var filter: VaultFilter = .screenshots
    @State private var isSelecting = false
    @State private var selectedIDs: [String] = []
    @State private var inspectingAsset: ScreenshotAssetItem?

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if store.photoAuthStatus == .authorized || store.photoAuthStatus == .limited {
                    vaultContent
                } else {
                    permissionEmptyState
                }
            }
            .background(TalonTheme.canvas)
            .navigationTitle("智能截图库 & OCR")
            .toolbar {
                if store.photoAuthStatus == .authorized || store.photoAuthStatus == .limited {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            Task { await store.reloadVault() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    if filter == .screenshots {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(isSelecting ? "完成" : "多选拼接") {
                                isSelecting.toggle()
                                if !isSelecting { selectedIDs.removeAll() }
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
            .sheet(item: $inspectingAsset) { item in
                ScreenshotOCRDetailSheet(item: item)
            }
            .task {
                if store.screenshots.isEmpty {
                    await store.reloadVault()
                }
            }
        }
    }

    private var permissionEmptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(TalonTheme.brand)
            Text("开启相册权限，自动整理你的截图与录屏")
                .font(.headline)
            Text("TalonShot 仅在设备本地扫描「截图」与「屏幕录制」相簿，支持一键发现连续截图组、端侧 OCR 识字和拼完清理碎片原图。")
                .font(.footnote)
                .foregroundStyle(TalonTheme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("授权访问相册") {
                Task { await store.reloadVault() }
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private var vaultContent: some View {
        VStack(spacing: 0) {
            Picker("分类", selection: $filter) {
                ForEach(VaultFilter.allCases) { f in
                    Text(f.rawValue).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                switch filter {
                case .screenshots:
                    screenshotsGrid
                case .bursts:
                    burstsList
                case .recordings:
                    recordingsList
                }
            }

            if isSelecting && !selectedIDs.isEmpty {
                HStack(spacing: 12) {
                    Text("已选 \(selectedIDs.count) 张（按选择顺序）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TalonTheme.muted)
                    Spacer()
                    Button {
                        Task { await stitchSelectedAssets() }
                    } label: {
                        Label("拼成长图", systemImage: "rectangle.stack.badge.plus")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(TalonTheme.surface)
                .overlay(alignment: .top) { Divider() }
            }
        }
    }

    private var screenshotsGrid: some View {
        Group {
            if store.screenshots.isEmpty {
                ContentUnavailableView("暂未找到系统截图", systemImage: "photo.stack")
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.screenshots) { item in
                        let selIdx = selectedIDs.firstIndex(of: item.id)
                        Button {
                            if isSelecting {
                                if let existing = selIdx {
                                    selectedIDs.remove(at: existing)
                                } else {
                                    selectedIDs.append(item.id)
                                }
                            } else {
                                inspectingAsset = item
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                PhotoAssetThumbnail(assetID: item.id, size: CGSize(width: 240, height: 340))
                                    .frame(height: 158)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(selIdx != nil ? TalonTheme.brand : Color.clear, lineWidth: 2.5)
                                    )

                                if isSelecting {
                                    ZStack {
                                        Circle()
                                            .fill(selIdx != nil ? TalonTheme.brand : Color.black.opacity(0.45))
                                            .frame(width: 24, height: 24)
                                        if let selIdx {
                                            Text("\(selIdx + 1)")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .padding(6)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
        }
    }

    private var burstsList: some View {
        LazyVStack(spacing: 12) {
            if store.burstGroups.isEmpty {
                ContentUnavailableView(
                    "暂无连续截图组",
                    systemImage: "bolt.slash",
                    description: Text("连续 45 秒内拍摄的同尺寸多张截图会自动聚合成一组，方便一键拼长图。")
                )
                .padding(.top, 50)
            } else {
                ForEach(store.burstGroups) { burst in
                    TalonCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(burst.items.count) 张连续截图")
                                        .font(.subheadline.weight(.semibold))
                                    Text(burst.createdAt, format: .dateTime.year().month().day().hour().minute())
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(TalonTheme.muted)
                                }
                                Spacer()
                                Button {
                                    Task { await store.loadBurstIntoStitch(burst) }
                                } label: {
                                    Label("一键拼长图", systemImage: "wand.and.stars")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(burst.items.prefix(8)) { shot in
                                        PhotoAssetThumbnail(assetID: shot.id, size: CGSize(width: 110, height: 180))
                                            .frame(width: 56, height: 92)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var recordingsList: some View {
        LazyVStack(spacing: 10) {
            if store.screenRecordings.isEmpty {
                ContentUnavailableView("暂未找到屏幕录制视频", systemImage: "video.slash")
                    .padding(.top, 50)
            } else {
                ForEach(store.screenRecordings) { rec in
                    TalonCard(padding: 12) {
                        HStack(spacing: 12) {
                            PhotoAssetThumbnail(assetID: rec.id, size: CGSize(width: 120, height: 160))
                                .frame(width: 54, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("录屏 · \(rec.durationLabel)")
                                    .font(.subheadline.weight(.semibold))
                                Text("\(rec.resolutionLabel) · \(rec.creationDate.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(TalonTheme.muted)
                            }
                            Spacer()

                            Button {
                                Task {
                                    if let asset = await PhotoLibraryService.loadAVAsset(for: rec.id) {
                                        store.selectedTab = .stitch
                                        await store.stitchScreenRecording(asset: asset)
                                    }
                                }
                            } label: {
                                Label("抽帧拼长图", systemImage: "film.stack")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func stitchSelectedAssets() async {
        let ids = selectedIDs
        isSelecting = false
        selectedIDs = []
        var images: [UIImage] = []
        var loadedIDs: [String] = []
        for id in ids {
            if let img = await PhotoLibraryService.loadFullImage(for: id) {
                images.append(img)
                loadedIDs.append(id)
            }
        }
        guard !images.isEmpty else { return }
        store.selectedTab = .stitch
        await store.setSourceImages(images, assetIDs: loadedIDs, autoStitch: true)
    }
}

// MARK: - Thumbnail View

struct PhotoAssetThumbnail: View {
    let assetID: String
    let size: CGSize
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(TalonTheme.elevated)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .task(id: assetID) {
            image = await PhotoLibraryService.loadThumbnail(for: assetID, targetSize: size)
        }
    }
}

// MARK: - Screenshot Detail & On-Device Vision OCR Sheet

struct ScreenshotOCRDetailSheet: View {
    let item: ScreenshotAssetItem
    @Environment(TalonShotStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var fullImage: UIImage?
    @State private var ocrLines: [OCRTextLine] = []
    @State private var isRunningOCR = false
    @State private var searchQuery = ""

    private var filteredLines: [OCRTextLine] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return ocrLines }
        return ocrLines.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let fullImage {
                        Image(uiImage: fullImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)

                        HStack(spacing: 10) {
                            Button {
                                dismiss()
                                store.openInStudio(fullImage, autoScanPrivacy: true)
                            } label: {
                                Label("AI 隐私打码", systemImage: "eye.slash.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                dismiss()
                                store.openInStudio(fullImage, autoScanPrivacy: false)
                            } label: {
                                Label("套壳 / 标注", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        ProgressView("加载原图…")
                            .frame(height: 220)
                    }

                    // On-Device Vision OCR Card
                    TalonCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("端侧 OCR 识字", systemImage: "text.viewfinder")
                                    .font(.headline)
                                Spacer()
                                if !ocrLines.isEmpty {
                                    Button("复制全部") {
                                        let all = ocrLines.map(\.text).joined(separator: "\n")
                                        UIPasteboard.general.string = all
                                        store.showToast("已复制全部 \(ocrLines.count) 行识别文字")
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }

                            if isRunningOCR {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Apple Vision 本地识别中…")
                                        .font(.caption)
                                        .foregroundStyle(TalonTheme.muted)
                                }
                            } else if ocrLines.isEmpty {
                                Text("未在截图中识别到文字")
                                    .font(.caption)
                                    .foregroundStyle(TalonTheme.muted)
                            } else {
                                TextField("搜索识别出的文字…", text: $searchQuery)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)

                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(filteredLines) { line in
                                        Button {
                                            UIPasteboard.general.string = line.text
                                            store.showToast("已复制：\(line.text.prefix(22))")
                                        } label: {
                                            HStack {
                                                Text(line.text)
                                                    .font(.footnote)
                                                    .foregroundStyle(TalonTheme.text)
                                                    .multilineTextAlignment(.leading)
                                                Spacer(minLength: 8)
                                                Image(systemName: "doc.on.doc")
                                                    .font(.caption2)
                                                    .foregroundStyle(TalonTheme.muted)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(TalonTheme.elevated))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(TalonTheme.canvas)
            .navigationTitle("截图详情 & 识字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                fullImage = await PhotoLibraryService.loadFullImage(for: item.id)
                if let img = fullImage {
                    isRunningOCR = true
                    let lines = (try? await Task.detached(priority: .userInitiated) {
                        try PrivacyRedactionEngine.recognizeTextOnly(in: img)
                    }.value) ?? []
                    ocrLines = lines
                    isRunningOCR = false
                }
            }
        }
    }
}
