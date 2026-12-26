import CoreGraphics
import Foundation
import ImageIO

/// Decides whether two image files show the same picture, ignoring metadata
/// and the tiny pixel differences left by encoding the same edit twice.
enum PictureComparer {
    /// Limits on the average per-channel difference, out of 255. The block limit
    /// catches a small change, such as a blink between burst frames, that would
    /// vanish in the whole-image average.
    private static let maxImageDifference = 0.5
    private static let maxBlockDifference = 3.0
    private static let blockSize = 32

    static func samePicture(_ first: Data, _ second: Data) -> Bool {
        if first == second { return true }
        return autoreleasepool {
            guard let a = Pixels(first), let b = Pixels(second),
                  a.width == b.width, a.height == b.height else { return false }
            return isClose(a, b)
        }
    }

    private static func isClose(_ a: Pixels, _ b: Pixels) -> Bool {
        let rowBytes = a.width * 4
        var imageTotal = 0
        for top in stride(from: 0, to: a.height, by: blockSize) {
            let bottom = min(top + blockSize, a.height)
            for left in stride(from: 0, to: rowBytes, by: blockSize * 4) {
                let right = min(left + blockSize * 4, rowBytes)
                var blockTotal: Int32 = 0
                for y in top..<bottom {
                    let rowA = a.bytes + y * rowBytes
                    let rowB = b.bytes + y * rowBytes
                    for x in left..<right {
                        blockTotal &+= abs(Int32(rowA[x]) &- Int32(rowB[x]))
                    }
                }
                // The fourth byte of each pixel is unused and always equal.
                let samples = Double((bottom - top) * (right - left)) * 0.75
                if Double(blockTotal) / samples > maxBlockDifference { return false }
                imageTotal += Int(blockTotal)
            }
        }
        return Double(imageTotal) / (Double(a.width * a.height) * 3) <= maxImageDifference
    }

    /// An image decoded to 8-bit sRGB, four bytes per pixel.
    private final class Pixels {
        let width: Int
        let height: Int
        let bytes: UnsafeMutablePointer<UInt8>

        init?(_ data: Data) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            width = image.width
            height = image.height
            let count = width * height * 4
            bytes = .allocate(capacity: count)
            bytes.initialize(repeating: 0, count: count)
            guard let context = CGContext(
                data: bytes, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        deinit { bytes.deallocate() }
    }
}
