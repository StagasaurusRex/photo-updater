import Foundation
import Photos

/// Adds exports to the library as brand-new photos, for files that have no
/// matching asset to update. Each file becomes its asset's original, so nothing
/// is re-encoded, and Photos reads the capture date from its metadata.
enum LibraryImporter {
    /// Adds all files in a single library change, so Photos treats them as one
    /// import. Returns the error for each file that couldn't be added.
    static func add(fileURLs: [URL]) async -> [URL: Error] {
        var errors: [URL: Error] = [:]
        do {
            let batchErrors = try await addTogether(fileURLs)
            errors.merge(batchErrors) { $1 }
        } catch {
            // A library change is all or nothing. Retry one at a time so a
            // single bad file doesn't block the rest.
            for url in fileURLs {
                do {
                    if let error = try await addTogether([url])[url] { errors[url] = error }
                } catch {
                    errors[url] = error
                }
            }
        }
        return errors
    }

    /// Returns errors for files that couldn't be read, and throws if Photos
    /// rejects the change, in which case nothing was added.
    private static func addTogether(_ fileURLs: [URL]) async throws -> [URL: Error] {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("Import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }

        // Hand Photos copies from this app's own container: the originals sit
        // behind a sandbox grant, which the Photos daemon doesn't share.
        let (staged, errors) = await Task.detached(priority: .userInitiated) {
            var staged: [(copy: URL, filename: String)] = []
            var errors: [URL: Error] = [:]
            for (index, url) in fileURLs.enumerated() {
                let copy = folder.appendingPathComponent("\(index)")
                    .appendingPathExtension(url.pathExtension)
                do {
                    try FileManager.default.copyItem(at: url, to: copy)
                    staged.append((copy, url.lastPathComponent))
                } catch {
                    errors[url] = error
                }
            }
            return (staged, errors)
        }.value
        guard !staged.isEmpty else { return errors }

        try await PHPhotoLibrary.shared().performChanges {
            for file in staged {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = file.filename
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset()
                    .addResource(with: .photo, fileURL: file.copy, options: options)
            }
        }
        return errors
    }
}
