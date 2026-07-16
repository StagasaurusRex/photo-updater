import Photos
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var sourceURLs: [URL] = []
    @Published var matches: [Match] = []
    @Published var unmatched: [UnmatchedExport] = []
    @Published var selectedMatchID: Match.ID?
    @Published var isScanning = false
    @Published var isCommitting = false

    private var accessedURLs: [URL] = []

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var selectedCount: Int {
        matches.filter { $0.isSelected && $0.status != .done }.count
    }

    var selectedMatch: Match? {
        matches.first { $0.id == selectedMatchID }
    }

    func requestAuthorization() async {
        authorizationStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Loads any mix of image files and folders, dropped or picked.
    func load(urls: [URL]) async {
        stopAccessingURLs()
        // Keep sandbox access alive until new sources are loaded, so commits
        // can read the export files later.
        accessedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
        sourceURLs = urls
        await scan()
    }

    func rescan() async {
        guard !sourceURLs.isEmpty else { return }
        await scan()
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

    private func scan() async {
        isScanning = true
        matches = []
        unmatched = []
        selectedMatchID = nil
        let urls = sourceURLs
        let result = await Task.detached(priority: .userInitiated) {
            AssetMatcher.match(exports: ExportScanner.collectExports(from: urls))
        }.value
        matches = result.matches
        unmatched = result.unmatched
        selectedMatchID = matches.first?.id
        isScanning = false
    }

    private func stopAccessingURLs() {
        for url in accessedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        accessedURLs = []
    }
}
