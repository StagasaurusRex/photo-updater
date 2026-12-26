import Foundation
import Photos

/// An existing photo that shows the same picture as an export.
struct Duplicate {
    enum Kind {
        /// The library already has this picture.
        case inLibrary
        /// Another file in the same batch has this picture.
        case inBatch
        /// A likely copy in the library couldn't be read, such as when offline.
        case unverified
    }

    let filename: String
    let kind: Kind
}

/// Finds exports whose picture is already in the library or earlier in the
/// batch. Exporting twice from Lightroom gives files that differ in metadata,
/// so pictures are compared, not bytes. Dimensions, file size, and capture time
/// narrow the candidates first, which keeps iCloud downloads to likely copies.
struct DuplicateFinder {
    private struct Candidate {
        let resource: PHAssetResource
        let filename: String
        let size: Int64
        let creationDate: Date?
    }

    private struct Dimensions: Hashable {
        let short: Int
        let long: Int

        init(_ width: Int, _ height: Int) {
            short = min(width, height)
            long = max(width, height)
        }

        init?(_ export: ExportFile) {
            guard let width = export.pixelWidth, let height = export.pixelHeight else { return nil }
            self.init(width, height)
        }
    }

    /// Library files by image dimensions, built on demand because reading an
    /// asset's resources is slow.
    private var libraryIndex: [Dimensions: [Candidate]] = [:]
    private var checkedExports: [Dimensions: [ExportFile]] = [:]

    /// Compares an export with what its matched asset currently displays.
    static func duplicate(of export: ExportFile, in asset: PHAsset) async -> Duplicate? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard Dimensions(export) == Dimensions(asset.pixelWidth, asset.pixelHeight),
              let current = currentResource(in: resources),
              let size = fileSize(of: current),
              let exportSize = export.fileSize, sizesAreClose(size, exportSize)
        else { return nil }
        return await firstDuplicate(of: export, among: [Candidate(
            resource: current,
            filename: displayName(in: resources),
            size: size,
            creationDate: asset.creationDate
        )])
    }

    /// Looks for an export's picture anywhere in the library, under any name,
    /// then among the exports already passed to `remember`.
    mutating func duplicate(of export: ExportFile) async -> Duplicate? {
        guard let size = export.fileSize, let dimensions = Dimensions(export) else { return nil }
        if libraryIndex[dimensions] == nil {
            libraryIndex[dimensions] = Self.buildIndex(for: dimensions)
        }
        let candidates = (libraryIndex[dimensions] ?? []).filter {
            $0.size == size
                || (Self.sizesAreClose($0.size, size)
                    && Self.timesAgree($0.creationDate, export.captureDate))
        }
        let inLibrary = await Self.firstDuplicate(of: export, among: candidates)
        if let inLibrary, inLibrary.kind == .inLibrary { return inLibrary }
        return duplicateInBatch(of: export, dimensions: dimensions) ?? inLibrary
    }

    /// Makes an export available for comparison with later ones in the batch.
    mutating func remember(_ export: ExportFile) {
        guard let dimensions = Dimensions(export) else { return }
        checkedExports[dimensions, default: []].append(export)
    }

    private func duplicateInBatch(of export: ExportFile, dimensions: Dimensions) -> Duplicate? {
        let candidates = (checkedExports[dimensions] ?? []).filter {
            guard let size = export.fileSize, let otherSize = $0.fileSize else { return false }
            return $0.captureDate == export.captureDate && Self.sizesAreClose(size, otherSize)
        }
        guard !candidates.isEmpty,
              let exportData = try? Data(contentsOf: export.url, options: .mappedIfSafe)
        else { return nil }
        for candidate in candidates {
            if let data = try? Data(contentsOf: candidate.url, options: .mappedIfSafe),
               PictureComparer.samePicture(data, exportData) {
                return Duplicate(filename: candidate.filename, kind: .inBatch)
            }
        }
        return nil
    }

    /// Exports of the same edit differ in size only by metadata and slight
    /// encoding variation.
    private static func sizesAreClose(_ a: Int64, _ b: Int64) -> Bool {
        abs(a - b) <= max(128 * 1024, max(a, b) / 20)
    }

    /// Capture times agree if they differ by a possible time-zone offset, which
    /// is always a multiple of 15 minutes.
    private static func timesAgree(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return false }
        let delta = abs(a.timeIntervalSince(b))
        let quarterHour: TimeInterval = 15 * 60
        return delta <= 26 * 3600
            && abs(delta - (delta / quarterHour).rounded() * quarterHour) <= 1.5
    }

    /// The edited rendition if one exists, otherwise the original.
    static func currentResource(in resources: [PHAssetResource]) -> PHAssetResource? {
        resources.first { $0.type == .fullSizePhoto }
            ?? resources.first { $0.type == .photo }
            ?? resources.first
    }

    /// PHAssetResource has no public size accessor, so this reads the
    /// (long-stable, widely used) `fileSize` key and degrades to nil if it
    /// ever disappears.
    static func fileSize(of resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return nil }
        return resource.value(forKey: "fileSize") as? Int64
    }

    private static func buildIndex(for dimensions: Dimensions) -> [Candidate] {
        // A file's stored dimensions ignore its EXIF rotation, so accept either
        // orientation.
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType == %d AND ((pixelWidth == %d AND pixelHeight == %d) OR (pixelWidth == %d AND pixelHeight == %d))",
            PHAssetMediaType.image.rawValue,
            dimensions.short, dimensions.long, dimensions.long, dimensions.short
        )
        var candidates: [Candidate] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            autoreleasepool {
                let resources = PHAssetResource.assetResources(for: asset)
                let filename = displayName(in: resources)
                for resource in resources where resource.type == .photo || resource.type == .fullSizePhoto {
                    guard let size = fileSize(of: resource) else { continue }
                    candidates.append(Candidate(
                        resource: resource,
                        filename: filename,
                        size: size,
                        creationDate: asset.creationDate
                    ))
                }
            }
        }
        return candidates
    }

    /// Edited renditions have generic names, so prefer the original's.
    private static func displayName(in resources: [PHAssetResource]) -> String {
        (resources.first { $0.type == .photo } ?? resources.first)?.originalFilename ?? "a photo"
    }

    private static func firstDuplicate(
        of export: ExportFile, among candidates: [Candidate]
    ) async -> Duplicate? {
        guard !candidates.isEmpty,
              let exportData = try? Data(contentsOf: export.url, options: .mappedIfSafe)
        else { return nil }

        var unverified: Duplicate?
        for candidate in candidates {
            do {
                if PictureComparer.samePicture(try await data(of: candidate.resource), exportData) {
                    return Duplicate(filename: candidate.filename, kind: .inLibrary)
                }
            } catch {
                unverified = Duplicate(filename: candidate.filename, kind: .unverified)
            }
        }
        return unverified
    }

    private static func data(of resource: PHAssetResource) async throws -> Data {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        // Photos delivers the chunks and then the completion serially.
        final class Buffer: @unchecked Sendable { var data = Data() }
        let buffer = Buffer()
        return try await withCheckedThrowingContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options) { chunk in
                buffer.data.append(chunk)
            } completionHandler: { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: buffer.data)
                }
            }
        }
    }
}
