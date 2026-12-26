import Foundation
import Photos

enum CommitStatus: Equatable {
    case pending
    case working
    case done
    case failed(String)
}

struct Match: Identifiable {
    let id = UUID()
    let export: ExportFile
    let asset: PHAsset
    let assetFilename: String
    /// The base names are equal, rather than the export having a suffix.
    let isExactName: Bool
    /// export capture date minus asset creation date, in seconds.
    let timeDelta: TimeInterval?
    /// The asset already has an edit applied in Photos (possibly a previous run of this app).
    let hasExistingAdjustments: Bool
    /// Byte size of the asset's current rendered image, when Photos exposes it.
    let assetFileSize: Int64?
    /// Set when the asset already shows this picture, so applying is pointless.
    var duplicate: Duplicate?
    var isSelected: Bool = true
    var status: CommitStatus = .pending

    var assetDimensionsText: String { "\(asset.pixelWidth) × \(asset.pixelHeight)" }

    enum Confidence {
        case high            // filename match, capture times agree closely
        case timeSkew        // filename match, capture times disagree
    }

    var confidence: Confidence {
        if let delta = timeDelta, abs(delta) <= 5 { return .high }
        return .timeSkew
    }

    var canDelete: Bool { asset.canPerform(.delete) }

    /// Deleting this photo needs a deliberate choice: someone may want to keep
    /// it, or it may not be the photo that was rejected.
    var needsReviewBeforeDeleting: Bool {
        asset.isFavorite || hasExistingAdjustments || confidence != .high
            || !isExactName || !canDelete
    }

    /// Whether this is a better match for the same export than another one.
    func isBetter(than other: Match) -> Bool {
        if confidence != other.confidence { return confidence == .high }
        if isExactName != other.isExactName { return isExactName }
        return abs(timeDelta ?? .infinity) < abs(other.timeDelta ?? .infinity)
    }
}

struct UnmatchedExport: Identifiable {
    let id = UUID()
    let export: ExportFile
    let reason: String
    /// A copy already in the library or batch, which adding this file would duplicate.
    let duplicate: Duplicate?
    /// Add this file to the library as a new photo when applying.
    var isSelected: Bool
    var status: CommitStatus = .pending

    init(export: ExportFile, reason: String, duplicate: Duplicate?) {
        self.export = export
        self.reason = reason
        self.duplicate = duplicate
        isSelected = duplicate == nil
    }
}

enum AssetMatcher {
    static func match(exports: [ExportFile]) async -> (matches: [Match], unmatched: [UnmatchedExport]) {
        var matches: [Match] = []
        var unmatched: [UnmatchedExport] = []
        var claimedAssetIDs = Set<String>()
        var duplicateFinder = DuplicateFinder()

        for export in exports {
            defer { duplicateFinder.remember(export) }
            guard export.captureDate != nil else {
                unmatched.append(UnmatchedExport(
                    export: export,
                    reason: "No EXIF capture date — include metadata in the Lightroom export",
                    duplicate: await duplicateFinder.duplicate(of: export)
                ))
                continue
            }
            if var match = bestMatch(for: export, excluding: claimedAssetIDs) {
                match.duplicate = await DuplicateFinder.duplicate(of: export, in: match.asset)
                match.isSelected = match.duplicate == nil
                claimedAssetIDs.insert(match.asset.localIdentifier)
                matches.append(match)
            } else {
                unmatched.append(UnmatchedExport(
                    export: export,
                    reason: "No library photo with a matching filename near this capture time",
                    duplicate: await duplicateFinder.duplicate(of: export)
                ))
            }
        }
        return (matches, unmatched)
    }

    /// Finds the library photos for exports of rejects. Only those that are
    /// clearly the rejected photo, and that nobody has favorited or edited,
    /// start out selected.
    static func matchRejects(exports: [ExportFile]) -> (matches: [Match], unmatched: [UnmatchedExport]) {
        var matches: [Match] = []
        var unmatched: [UnmatchedExport] = []
        var claimedAssetIDs = Set<String>()

        // Shortest names first, so "dscf1234-2" can't claim the photo that
        // "dscf1234" matches exactly.
        for export in exports.sorted(by: { $0.baseName.count < $1.baseName.count }) {
            if var match = bestMatch(for: export, excluding: claimedAssetIDs) {
                claimedAssetIDs.insert(match.asset.localIdentifier)
                match.isSelected = !match.needsReviewBeforeDeleting
                matches.append(match)
            } else {
                unmatched.append(UnmatchedExport(
                    export: export,
                    reason: export.captureDate == nil
                        ? "No EXIF capture date — include metadata in the Lightroom export"
                        : "No library photo with a matching filename near this capture time",
                    duplicate: nil
                ))
            }
        }
        func inOrder(_ a: ExportFile, _ b: ExportFile) -> Bool {
            a.filename.localizedStandardCompare(b.filename) == .orderedAscending
        }
        return (
            matches.sorted { inOrder($0.export, $1.export) },
            unmatched.sorted { inOrder($0.export, $1.export) }
        )
    }

    private static func bestMatch(for export: ExportFile, excluding claimedAssetIDs: Set<String>) -> Match? {
        var best: Match?
        for asset in candidateAssets(for: export) where !claimedAssetIDs.contains(asset.localIdentifier) {
            guard let originalFilename = originalFilename(of: asset) else { continue }
            let assetBase = (originalFilename as NSString).deletingPathExtension.lowercased()
            guard baseNamesMatch(exportBase: export.baseName, assetBase: assetBase) else { continue }

            let delta: TimeInterval? = asset.creationDate.flatMap { creation in
                export.captureDate.map { $0.timeIntervalSince(creation) }
            }
            let candidate = Match(
                export: export,
                asset: asset,
                assetFilename: originalFilename,
                isExactName: export.baseName == assetBase,
                timeDelta: delta,
                hasExistingAdjustments: hasAdjustments(asset),
                assetFileSize: currentFileSize(of: asset)
            )
            if best.map(candidate.isBetter(than:)) ?? true {
                best = candidate
            }
        }
        return best
    }

    /// Library assets within a generous window around the export's capture date.
    /// The window is wide enough to absorb any time-zone misinterpretation of the
    /// EXIF date; the filename check does the precise matching.
    private static func candidateAssets(for export: ExportFile) -> [PHAsset] {
        guard let date = export.captureDate else { return [] }
        let window: TimeInterval = 26 * 3600
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@ AND mediaType == %d",
            date.addingTimeInterval(-window) as NSDate,
            date.addingTimeInterval(window) as NSDate,
            PHAssetMediaType.image.rawValue
        )
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    private static func originalFilename(of asset: PHAsset) -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        let photo = resources.first { $0.type == .photo } ?? resources.first
        return photo?.originalFilename
    }

    /// Byte size of what the asset currently displays.
    private static func currentFileSize(of asset: PHAsset) -> Int64? {
        DuplicateFinder.currentResource(in: PHAssetResource.assetResources(for: asset))
            .flatMap(DuplicateFinder.fileSize(of:))
    }

    private static func hasAdjustments(_ asset: PHAsset) -> Bool {
        PHAssetResource.assetResources(for: asset).contains {
            $0.type == .adjustmentData || $0.type == .fullSizePhoto
        }
    }

    /// "dscf1234" matches "dscf1234"; "dscf1234-edit" and "dscf1234-2" match
    /// "dscf1234" (Lightroom rename suffixes); "dscf12345" does not.
    private static func baseNamesMatch(exportBase: String, assetBase: String) -> Bool {
        guard !assetBase.isEmpty else { return false }
        if exportBase == assetBase { return true }
        guard exportBase.hasPrefix(assetBase) else { return false }
        let next = exportBase[exportBase.index(exportBase.startIndex, offsetBy: assetBase.count)]
        return !next.isLetter && !next.isNumber
    }
}
