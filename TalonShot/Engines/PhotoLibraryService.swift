import AVFoundation
import Foundation
import Photos
import UIKit

nonisolated enum PhotoServiceError: LocalizedError, Sendable {
    case permissionDenied
    case saveFailed
    case assetNotFound

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "需要相册访问权限才能读取或保存截图，请在系统设置中开启"
        case .saveFailed: return "保存到相册失败"
        case .assetNotFound: return "未找到对应的相册资源"
        }
    }
}

/// Manages PhotoKit screenshots & screen recordings discovery, lossless export, and post-stitch raw screenshot cleanup.
enum PhotoLibraryService {
    static func requestAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited {
            return current
        }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    nonisolated static func fetchRecentScreenshots(limit: Int = 80) -> [ScreenshotAssetItem] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "(mediaType == %d AND (mediaSubtype & %d) != 0)",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit

        let result = PHAsset.fetchAssets(with: options)
        var items: [ScreenshotAssetItem] = []
        items.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            items.append(ScreenshotAssetItem(
                id: asset.localIdentifier,
                creationDate: asset.creationDate ?? .distantPast,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                isVideo: false,
                duration: 0
            ))
        }
        return items
    }

    nonisolated static func fetchRecentScreenRecordings(limit: Int = 25) -> [ScreenshotAssetItem] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit

        let result = PHAsset.fetchAssets(with: options)
        var items: [ScreenshotAssetItem] = []
        result.enumerateObjects { asset, _, _ in
            // Screen recordings are typically vertical or exact screen resolution and <= 5 minutes
            if asset.duration > 0.5 && asset.duration <= 300 {
                items.append(ScreenshotAssetItem(
                    id: asset.localIdentifier,
                    creationDate: asset.creationDate ?? .distantPast,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    isVideo: true,
                    duration: asset.duration
                ))
            }
        }
        return items
    }

    /// Groups consecutive screenshots taken within `maxGapSeconds` (default 45s) — ideal one-tap candidates for long stitching.
    nonisolated static func detectScreenshotBursts(
        from items: [ScreenshotAssetItem],
        maxGapSeconds: TimeInterval = 45
    ) -> [ScreenshotBurstGroup] {
        let sorted = items.filter { !$0.isVideo }.sorted { $0.creationDate < $1.creationDate }
        guard sorted.count >= 2 else { return [] }

        var groups: [[ScreenshotAssetItem]] = []
        var current: [ScreenshotAssetItem] = [sorted[0]]

        for item in sorted.dropFirst() {
            let prev = current[current.count - 1]
            let sameSize = prev.pixelWidth == item.pixelWidth && prev.pixelHeight == item.pixelHeight
            let gap = abs(item.creationDate.timeIntervalSince(prev.creationDate))
            if sameSize && gap <= maxGapSeconds {
                current.append(item)
            } else {
                if current.count >= 2 { groups.append(current) }
                current = [item]
            }
        }
        if current.count >= 2 { groups.append(current) }

        return groups.reversed().map { seq in
            ScreenshotBurstGroup(
                id: seq.first?.id ?? UUID().uuidString,
                createdAt: seq.last?.creationDate ?? .distantPast,
                items: seq
            )
        }
    }

    static func loadThumbnail(for localIdentifier: String, targetSize: CGSize) async -> UIImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            var resumed = false
            PHCachingImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded, !resumed {
                    resumed = true
                    continuation.resume(returning: image)
                }
            }
        }
    }

    static func loadFullImage(for localIdentifier: String) async -> UIImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.version = .current
            var resumed = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                if let data, let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    static func loadAVAsset(for localIdentifier: String) async -> AVAsset? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            var resumed = false
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: avAsset)
            }
        }
    }

    static func saveLosslessPNG(_ image: UIImage) async throws {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            throw PhotoServiceError.permissionDenied
        }
        guard let pngData = await Task.detached(priority: .userInitiated, operation: {
            ImageUtilities.pngData(for: image)
        }).value else {
            throw PhotoServiceError.saveFailed
        }

        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.uniformTypeIdentifier = "public.png"
            req.addResource(with: .photo, data: pngData, options: opts)
        }
    }

    static func deleteAssets(localIdentifiers: [String]) async throws {
        guard !localIdentifiers.isEmpty else { return }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
        guard fetched.count > 0 else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(fetched)
        }
    }

    @MainActor
    static func copyToPasteboard(_ image: UIImage) {
        if let png = ImageUtilities.pngData(for: image) {
            UIPasteboard.general.setData(png, forPasteboardType: "public.png")
        } else {
            UIPasteboard.general.image = image
        }
    }
}
