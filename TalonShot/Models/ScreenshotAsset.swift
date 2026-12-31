import Foundation
import Photos
import UIKit

nonisolated struct ScreenshotAssetItem: Identifiable, Hashable, Sendable {
    let id: String // PHAsset.localIdentifier
    let creationDate: Date
    let pixelWidth: Int
    let pixelHeight: Int
    let isVideo: Bool
    let duration: TimeInterval

    var resolutionLabel: String {
        "\(pixelWidth)×\(pixelHeight)"
    }

    var durationLabel: String {
        guard isVideo else { return "" }
        let secs = Int(duration.rounded())
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }
}

/// Group of screenshots taken within a tight burst window (likely a manual long-screenshot sequence).
nonisolated struct ScreenshotBurstGroup: Identifiable, Equatable, Sendable {
    let id: String
    let createdAt: Date
    let items: [ScreenshotAssetItem]
}
