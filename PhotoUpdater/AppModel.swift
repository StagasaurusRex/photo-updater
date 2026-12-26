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

    /// Unmatched files the user chose to add to the library as new photos.
    var selectedAddCount: Int {
        unmatched.filter { $0.isSelected && $0.status != .done }.count
    }

    /// Whether every match that can still be applied is checked; nil when none remain.
    var allMatchesSelected: Bool? {
        let remaining = matches.filter { $0.status != .done }
        return remaining.isEmpty ? nil : remaining.allSatisfy(\.isSelected)
    }

    /// Whether every file that can still be added is checked; nil when none remain.
    var allAddsSelected: Bool? {
        let remaining = unmatched.filter { $0.status != .done }
        return remaining.isEmpty ? nil : remaining.allSatisfy(\.isSelected)
    }

    func setAllMatchesSelected(_ selected: Bool) {
        for index in matches.indices where matches[index].status != .done {
            matches[index].isSelected = selected
        }
    }

    func setAllAddsSelected(_ selected: Bool) {
        for index in unmatched.indices where unmatched[index].status != .done {
            unmatched[index].isSelected = selected
        }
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
        let adding = unmatched.indices.filter {
            unmatched[$0].isSelected && unmatched[$0].status != .done
        }
        if !adding.isEmpty {
            for index in adding { unmatched[index].status = .working }
            let errors = await LibraryImporter.add(fileURLs: adding.map { unmatched[$0].export.url })
            for index in adding {
                if let error = errors[unmatched[index].export.url] {
                    unmatched[index].status = .failed(error.localizedDescription)
                } else {
                    unmatched[index].status = .done
                }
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
            await AssetMatcher.match(exports: ExportScanner.collectExports(from: urls))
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
