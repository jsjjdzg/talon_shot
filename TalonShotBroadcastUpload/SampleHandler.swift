import CoreImage
import CoreMedia
import Foundation
import ReplayKit
import UIKit

/// Low-memory (<30MB) ReplayKit Broadcast Upload handler that samples scrolling frames at ~6 fps
/// into the shared App Group container. The main app then runs scroll-chain filtering to automatically
/// discard app-switcher/control-center frames and pick optimal keyframes for seamless stitching.
nonisolated final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    private let store = SharedScrollSessionStore()
    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false,
        .priorityRequestLow: true
    ])

    private var manifest: ScrollBroadcastManifest?
    private var lastCaptureTime: CFAbsoluteTime = 0
    private var lastLumaSignature: [UInt8]?
    private var frameIndex = 0
    /// ~6.2 fps catches brisk thumb scrolling without overlap gaps while keeping peak RAM <25MB on Pro Max.
    private let minSampleInterval: CFAbsoluteTime = 0.16
    private let maxOutputWidth: CGFloat = 880

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        store.pruneOldSessions(keepingMostRecent: 3)
        do {
            manifest = try store.createSession()
            lastCaptureTime = 0
            lastLumaSignature = nil
            frameIndex = 0
        } catch {
            finishBroadcastWithError(error)
        }
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {
        lastCaptureTime = 0
    }

    override func broadcastFinished() {
        guard var current = manifest else { return }
        current.finishedAt = Date()
        current.status = current.frameFilenames.isEmpty ? .failed : .ready
        if current.frameFilenames.isEmpty {
            current.note = "未捕获到有效滚动画面"
        }
        try? store.saveManifest(current)
        manifest = current
        SharedScrollSessionStore.postBroadcastFinishedNotification()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video,
              var current = manifest,
              current.frameFilenames.count < TalonShotSharedConfig.maxFramesPerSession else {
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        if lastCaptureTime > 0, (now - lastCaptureTime) < minSampleInterval {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        autoreleasepool {
            // Fast 16x32 center-viewport luma fingerprint to skip stationary frames with zero CI allocation.
            let signature = computeLumaSignature(from: pixelBuffer)
            if let prev = lastLumaSignature, let sig = signature {
                let diff = meanAbsoluteDifference(prev, sig)
                if diff < 2.4 {
                    return
                }
            }

            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let extent = ciImage.extent
            guard extent.width > 0, extent.height > 0 else { return }

            let scale = min(1.0, maxOutputWidth / extent.width)
            let outputCI = scale < 0.999
                ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : ciImage

            guard let cgImage = ciContext.createCGImage(outputCI, from: outputCI.extent) else { return }
            let uiImage = UIImage(cgImage: cgImage)
            guard let jpegData = uiImage.jpegData(compressionQuality: 0.88) else { return }

            frameIndex += 1
            let filename = String(format: "frame_%04d.jpg", frameIndex)
            let destination = store.sessionDirectory(id: current.id).appendingPathComponent(filename)
            do {
                try jpegData.write(to: destination, options: .atomic)
                current.frameFilenames.append(filename)
                current.pixelWidth = cgImage.width
                current.pixelHeight = cgImage.height
                manifest = current
                lastCaptureTime = now
                lastLumaSignature = signature
                if current.frameFilenames.count % 5 == 0 {
                    try? store.saveManifest(current)
                }
            } catch {
                // Skip failed frame write and continue recording.
            }
        }
    }

    private func computeLumaSignature(from pixelBuffer: CVPixelBuffer) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let sampleCols = 16
        let sampleRows = 32
        var sig = [UInt8](repeating: 0, count: sampleCols * sampleRows)

        let planeCount = CVPixelBufferGetPlaneCount(pixelBuffer)
        if planeCount >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) {
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0 else { return nil }
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            // Sample central 58% vertically & 86% horizontally (completely ignores Dynamic Island, nav bar, tab bar, scrollbar).
            let yStart = Int(Double(height) * 0.20)
            let yEnd = max(yStart + 1, Int(Double(height) * 0.78))
            let xStart = Int(Double(width) * 0.05)
            let xEnd = max(xStart + 1, Int(Double(width) * 0.91))
            for r in 0..<sampleRows {
                let y = yStart + (r * (yEnd - yStart)) / sampleRows
                let rowPtr = ptr.advanced(by: y * bytesPerRow)
                for c in 0..<sampleCols {
                    let x = xStart + (c * (xEnd - xStart)) / sampleCols
                    sig[r * sampleCols + c] = rowPtr[x]
                }
            }
            return sig
        }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let yStart = Int(Double(height) * 0.20)
        let yEnd = max(yStart + 1, Int(Double(height) * 0.78))
        let xStart = Int(Double(width) * 0.05)
        let xEnd = max(xStart + 1, Int(Double(width) * 0.91))
        for r in 0..<sampleRows {
            let y = yStart + (r * (yEnd - yStart)) / sampleRows
            let rowPtr = ptr.advanced(by: y * bytesPerRow)
            for c in 0..<sampleCols {
                let x = xStart + (c * (xEnd - xStart)) / sampleCols
                let offset = x * 4
                let b = Int(rowPtr[offset])
                let g = Int(rowPtr[offset + 1])
                let red = Int(rowPtr[offset + 2])
                sig[r * sampleCols + c] = UInt8((299 * red + 587 * g + 114 * b) / 1000)
            }
        }
        return sig
    }

    private func meanAbsoluteDifference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        let count = min(lhs.count, rhs.count)
        guard count > 0 else { return 255 }
        var total = 0
        for i in 0..<count {
            total += abs(Int(lhs[i]) - Int(rhs[i]))
        }
        return Double(total) / Double(count)
    }
}
