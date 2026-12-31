import AVFoundation
import CoreGraphics
import Foundation
import UIKit

nonisolated enum VideoStitchError: LocalizedError, Sendable {
    case unreadableVideo
    case insufficientFrames

    var errorDescription: String? {
        switch self {
        case .unreadableVideo: return "无法读取录屏视频"
        case .insufficientFrames: return "录屏中未检测到有效的连续向下滚动画面，请保持匀速向下滑动录制"
        }
    }
}

/// 2-pass screen-recording long-screenshot extractor:
/// Pass 1: Scans video at ~5 fps in tiny low-memory resolution, automatically detects the longest
///         contiguous downward-scrolling sequence (dropping Control Center / App Switcher / stop overlays),
///         and picks optimal keyframes spaced by 30%–55% viewport scroll.
/// Pass 2: Extracts full-resolution crisp frames ONLY for those winning timestamps.
nonisolated enum VideoScrollStitchEngine {
    static func extractDistinctFrames(
        from asset: AVAsset,
        sampleInterval: Double = 0.20,
        maxFrames: Int = 36,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [UIImage] {
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0.15 else {
            throw VideoStitchError.unreadableVideo
        }

        // Pass 1: Low-res fast scan (~5 fps, capped at 140 probes)
        let effectiveInterval = max(sampleInterval, seconds / 140.0)
        let probeSteps = max(2, Int(ceil(seconds / effectiveInterval)))

        let fastGen = AVAssetImageGenerator(asset: asset)
        fastGen.appliesPreferredTrackTransform = true
        fastGen.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        fastGen.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        fastGen.maximumSize = CGSize(width: 240, height: 520)

        var sampledTimes: [CMTime] = []
        var sampledCGs: [CGImage] = []
        sampledTimes.reserveCapacity(probeSteps + 1)
        sampledCGs.reserveCapacity(probeSteps + 1)

        for step in 0...probeSteps {
            let t = min(seconds - 0.02, Double(step) * effectiveInterval)
            guard t >= 0 else { continue }
            let cmTime = CMTime(seconds: t, preferredTimescale: 600)
            if let (cg, _) = try? await fastGen.image(at: cmTime) {
                sampledTimes.append(cmTime)
                sampledCGs.append(cg)
            }
            progress?(0.55 * Double(step + 1) / Double(probeSteps + 1))
        }

        guard sampledCGs.count >= 2 else {
            throw VideoStitchError.insufficientFrames
        }

        // Use StitchEngine's scroll-chain filter to drop non-scrolling intro/outro & pick clean keyframes!
        let selectedIndices = StitchEngine.selectScrollingKeyframeIndices(from: sampledCGs, maxKeyframes: maxFrames)
        guard !selectedIndices.isEmpty else {
            throw VideoStitchError.insufficientFrames
        }

        // Pass 2: Extract crisp full-resolution frames ONLY at winning keyframe timestamps
        let hiresGen = AVAssetImageGenerator(asset: asset)
        hiresGen.appliesPreferredTrackTransform = true
        hiresGen.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
        hiresGen.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
        hiresGen.maximumSize = CGSize(width: 1400, height: 3000)

        var hiresImages: [UIImage] = []
        hiresImages.reserveCapacity(selectedIndices.count)
        for (i, idx) in selectedIndices.enumerated() {
            let cmTime = sampledTimes[idx]
            if let (cg, _) = try? await hiresGen.image(at: cmTime) {
                hiresImages.append(UIImage(cgImage: cg))
            }
            progress?(0.55 + 0.45 * Double(i + 1) / Double(selectedIndices.count))
        }

        guard !hiresImages.isEmpty else {
            throw VideoStitchError.insufficientFrames
        }
        return hiresImages
    }
}
