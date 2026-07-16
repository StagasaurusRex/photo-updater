import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

enum EditCommitterError: LocalizedError {
    case noEditingInput(String)
    case unreadableImage
    case jpegEncodingFailed

    var errorDescription: String? {
        switch self {
        case .noEditingInput(let reason):
            return "Photos would not provide an editing session: \(reason)"
        case .unreadableImage:
            return "The exported file could not be read as an image"
        case .jpegEncodingFailed:
            return "The exported file could not be converted to JPEG"
        }
    }
}

/// Applies an exported image onto an existing asset as a Photos edit.
/// The asset keeps its identity — favorites, albums, dates, and shared-library
/// state are untouched, and the original remains available via Revert to Original.
enum EditCommitter {
    static let formatIdentifier = "com.symplany.photoupdater"
    static let formatVersion = "1.0"

    static func apply(exportURL: URL, to asset: PHAsset) async throws {
        let input = try await requestEditingInput(for: asset)
        let output = PHContentEditingOutput(contentEditingInput: input)
        try writeRenderedJPEG(from: exportURL, to: output.renderedContentURL)

        let payload = ["sourceFile": exportURL.lastPathComponent]
        output.adjustmentData = PHAdjustmentData(
            formatIdentifier: formatIdentifier,
            formatVersion: formatVersion,
            data: try JSONEncoder().encode(payload)
        )

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest(for: asset)
            request.contentEditingOutput = output
        }
    }

    private static func requestEditingInput(for asset: PHAsset) async throws -> PHContentEditingInput {
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        // We replace the rendered image wholesale, so we never build on prior
        // adjustment data.
        options.canHandleAdjustmentData = { _ in false }
        return try await withCheckedThrowingContinuation { continuation in
            asset.requestContentEditingInput(with: options) { input, info in
                if let input {
                    continuation.resume(returning: input)
                } else {
                    let reason = (info[PHContentEditingInputErrorKey] as? NSError)?
                        .localizedDescription ?? "unknown error"
                    continuation.resume(throwing: EditCommitterError.noEditingInput(reason))
                }
            }
        }
    }

    /// PhotoKit requires the rendered content to be a JPEG. Copy JPEG exports
    /// through untouched; transcode anything else at high quality.
    private static func writeRenderedJPEG(from sourceURL: URL, to destinationURL: URL) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw EditCommitterError.unreadableImage
        }

        if let type = CGImageSourceGetType(source) as String?, type == UTType.jpeg.identifier {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            return
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else {
            throw EditCommitterError.jpegEncodingFailed
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
        CGImageDestinationAddImageFromSource(destination, source, 0, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw EditCommitterError.jpegEncodingFailed
        }
    }
}
