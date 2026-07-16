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

    var filename: String { url.lastPathComponent }
}

enum ExportScanner {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]

    static func scan(folder: URL) -> [ExportFile] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .map { url in
                ExportFile(
                    url: url,
                    baseName: url.deletingPathExtension().lastPathComponent.lowercased(),
                    captureDate: captureDate(of: url)
                )
            }
            .sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
    }

    static func captureDate(of url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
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
