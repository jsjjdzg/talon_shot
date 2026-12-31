import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

nonisolated enum ImageUtilities {
    /// Returns an upright 1x-pixel-backed CGImage with canonical sRGB RGBA pixel format.
    static func normalizedCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let pixelWidth = Int((image.size.width * image.scale).rounded())
        let pixelHeight = Int((image.size.height * image.scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return image.cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelWidth, height: pixelHeight), format: format)
        let redrawn = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        }
        return redrawn.cgImage
    }

    static func resize(_ cgImage: CGImage, to size: CGSize) -> CGImage? {
        let w = max(1, Int(size.width.rounded()))
        let h = max(1, Int(size.height.rounded()))
        if cgImage.width == w && cgImage.height == h {
            return cgImage
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Extract a fast 8-bit grayscale pixel buffer resized to (targetWidth, targetHeight).
    static func grayscaleBuffer(from cgImage: CGImage, width: Int, height: Int) -> [UInt8]? {
        let w = max(1, width)
        let h = max(1, height)
        var pixels = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? pixels : nil
    }

    /// Extract a grayscale crop directly from a specific region in top-left pixel coordinates.
    static func grayscaleCrop(from cgImage: CGImage, rect: CGRect, outputWidth: Int, outputHeight: Int) -> [UInt8]? {
        let clamped = rect.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard clamped.width >= 1, clamped.height >= 1,
              let cropped = cgImage.cropping(to: clamped) else {
            return nil
        }
        return grayscaleBuffer(from: cropped, width: outputWidth, height: outputHeight)
    }

    static func downsampledImage(at url: URL, maxPixelDimension: Int = 2800) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        return UIImage(cgImage: cg)
    }

    static func pngData(for image: UIImage) -> Data? {
        image.pngData()
    }

    static func jpegData(for image: UIImage, quality: CGFloat = 0.94) -> Data? {
        image.jpegData(compressionQuality: quality)
    }

    /// Builds a quick preview-sized image for smooth interactive editing on screen.
    static func previewImage(from image: UIImage, maxDimension: CGFloat = 1800) -> UIImage {
        guard let cg = normalizedCGImage(from: image) else { return image }
        let maxSide = max(CGFloat(cg.width), CGFloat(cg.height))
        guard maxSide > maxDimension else { return UIImage(cgImage: cg) }
        let scale = maxDimension / maxSide
        let target = CGSize(width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        guard let resized = resize(cg, to: target) else { return image }
        return UIImage(cgImage: resized)
    }
}
