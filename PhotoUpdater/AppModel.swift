import Photos
import SwiftUI

/// What to do with the dropped files.
enum ReviewMode {
    /// Update matching library photos and add new ones.
    case update
    /// Delete the library photos that match Lightroom rejects.
    case removeRejects
}

@MainActor
final class AppModel: ObservableObject {
    @Published var authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var mode = ReviewMode.update
    @Published var deleteError: String?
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

    /// Whether every match in a group that can still be applied is checked; nil
    /// when none remain.
    func allMatchesSelected(where isIncluded: (Match) -> Bool = { _ in true }) -> Bool? {
        let remaining = matches.filter { isIncluded($0) && isSelectable($0) }
        return remaining.isEmpty ? nil : remaining.allSatisfy(\.isSelected)
    }

    /// Whether every file that can still be added is checked; nil when none remain.
    var allAddsSelected: Bool? {
        let remaining = unmatched.filter { $0.status != .done }
        return remaining.isEmpty ? nil : remaining.allSatisfy(\.isSelected)
    }

    func setAllMatchesSelected(_ selected: Bool, where isIncluded: (Match) -> Bool = { _ in true }) {
        for index in matches.indices where isIncluded(matches[index]) && isSelectable(matches[index]) {
            matches[index].isSelected = selected
        }
    }

    func isSelectable(_ match: Match) -> Bool {
        match.status != .done && (mode == .update || match.canDelete)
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
    func load(urls: [URL], mode: ReviewMode) async {
        stopAccessingURLs()
        // Keep sandbox access alive until new sources are loaded, so commits
        // can read the export files later.
        accessedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
        sourceURLs = urls
        self.mode = mode
        await scan()
    }

    /// Returns to the drop areas.
    func startOver() {
        stopAccessingURLs()
        sourceURLs = []
        matches = []
        unmatched = []
        selectedMatchID = nil
    }

    func rescan() async {
        guard !sourceURLs.isEmpty else { return }
        await scan()
    }

    func deleteSelectedRejects() async {
        guard mode == .removeRejects else { return }
        let deleting = matches.indices.filter { matches[$0].isSelected && isSelectable(matches[$0]) }
        guard !deleting.isEmpty else { return }
        isCommitting = true
        for index in deleting { matches[index].status = .working }
        let result: CommitStatus
        do {
            let deleted = try await RejectRemover.delete(deleting.map { matches[$0].asset })
            result = deleted ? .done : .pending
        } catch {
            result = .failed(error.localizedDescription)
            deleteError = error.localizedDescription
        }
        for index in deleting { matches[index].status = result }
        isCommitting = false
    }

    func applySelected() async {
        guard mode == .update else { return }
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
        let mode = mode
        let result = await Task.detached(priority: .userInitiated) {
            let exports = ExportScanner.collectExports(from: urls)
            return switch mode {
            case .update: await AssetMatcher.match(exports: exports)
            case .removeRejects: AssetMatcher.matchRejects(exports: exports)
            }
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
