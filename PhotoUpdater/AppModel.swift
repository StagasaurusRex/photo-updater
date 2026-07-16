import Photos
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var folderURL: URL?
    @Published var matches: [Match] = []
    @Published var unmatched: [UnmatchedExport] = []
    @Published var isScanning = false
    @Published var isCommitting = false

    private var accessingFolder = false

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var selectedCount: Int {
        matches.filter { $0.isSelected && $0.status != .done }.count
    }

    func requestAuthorization() async {
        authorizationStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    func loadFolder(_ url: URL) async {
        stopAccessingFolder()
        // Keep sandbox access alive until a new folder is loaded, so commits can
        // read the export files later.
        accessingFolder = url.startAccessingSecurityScopedResource()
        folderURL = url

        isScanning = true
        matches = []
        unmatched = []
        let result = await Task.detached(priority: .userInitiated) {
            AssetMatcher.match(exports: ExportScanner.scan(folder: url))
        }.value
        matches = result.matches
        unmatched = result.unmatched
        isScanning = false
    }

    func rescan() async {
        guard let folderURL else { return }
        isScanning = true
        matches = []
        unmatched = []
        let result = await Task.detached(priority: .userInitiated) {
            AssetMatcher.match(exports: ExportScanner.scan(folder: folderURL))
        }.value
        matches = result.matches
        unmatched = result.unmatched
        isScanning = false
    }

    func applySelected() async {
        isCommitting = true
        for index in matches.indices where matches[index].isSelected && matches[index].status != .done {
            matches[index].status = .working
            do {
                try await EditCommitter.apply(
                    exportURL: matches[index].export.url,
                    to: matches[index].asset
                )
                matches[index].status = .done
            } catch {
                matches[index].status = .failed(error.localizedDescription)
            }
        }
        isCommitting = false
    }

    private func stopAccessingFolder() {
        if accessingFolder, let folderURL {
            folderURL.stopAccessingSecurityScopedResource()
        }
        accessingFolder = false
    }
}
