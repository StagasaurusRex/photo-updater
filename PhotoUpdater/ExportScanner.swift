import Foundation
import ImageIO

/// An edited image exported from Lightroom, waiting to be matched to a library asset.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
    /// Filename without extension, lowercased, used for matching against the
    /// original filename of library assets.
    let baseName: String
    /// EXIF DateTimeOriginal, resolved to an absolute date.
    let captureDate: Date?
    let fileSize: Int64?
    let pixelWidth: Int?
    let pixelHeight: Int?

    var filename: String { url.lastPathComponent }

    var dimensionsText: String? {
        guard let pixelWidth, let pixelHeight else { return nil }
        return "\(pixelWidth) × \(pixelHeight)"
    }
}

enum ExportScanner {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]

    /// Accepts any mix of image files and folders; folders are scanned one
    /// level deep. Duplicates (same file dropped twice, or a file plus its
    /// containing folder) are collapsed.
    static func collectExports(from urls: [URL]) -> [ExportFile] {
        var imageURLs: [URL] = []
        var seenPaths = Set<String>()
        for url in urls {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let candidates = isDirectory ? filesIn(folder: url) : [url]
            for candidate in candidates
            where imageExtensions.contains(candidate.pathExtension.lowercased()) {
                if seenPaths.insert(candidate.standardizedFileURL.path).inserted {
                    imageURLs.append(candidate)
                }
            }
        }
        return imageURLs
            .map(exportFile(from:))
            .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
    }

    private static func filesIn(folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func exportFile(from url: URL) -> ExportFile {
        var captureDate: Date?
        var pixelWidth: Int?
        var pixelHeight: Int?
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int
            pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int
            captureDate = self.captureDate(from: properties)
        }
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return ExportFile(
            url: url,
            baseName: url.deletingPathExtension().lastPathComponent.lowercased(),
            captureDate: captureDate,
            fileSize: fileSize,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
    }

    private static func captureDate(from properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let dateString = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // EXIF dates are local time with no offset unless OffsetTimeOriginal is present.
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String,
           let timeZone = timeZone(fromOffset: offset) {
            formatter.timeZone = timeZone
        } else {
            formatter.timeZone = .current
        }
        return formatter.date(from: dateString)
    }

    /// Parses an EXIF offset string like "+02:00" or "-07:00".
    private static func timeZone(fromOffset offset: String) -> TimeZone? {
        let trimmed = offset.trimmingCharacters(in: .whitespaces)
        guard let sign = trimmed.first, sign == "+" || sign == "-" else { return nil }
        let parts = trimmed.dropFirst().split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]) else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}
