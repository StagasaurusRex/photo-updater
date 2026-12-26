import ImageIO
import Photos
import SwiftUI
import UniformTypeIdentifiers

func formatBytes(_ bytes: Int64?) -> String {
    guard let bytes else { return "—" }
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingImporter = false
    @State private var importMode = ReviewMode.update

    var body: some View {
        Group {
            if !model.isAuthorized {
                authorizationView
            } else if model.sourceURLs.isEmpty {
                dropZones
            } else if model.isScanning {
                ProgressView(model.mode == .update
                    ? "Matching exports against your library…"
                    : "Finding rejects in your library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                reviewLayout
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Start Over") { model.startOver() }
                    .disabled(model.sourceURLs.isEmpty || model.isScanning || model.isCommitting)
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.folder, .image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                Task { await model.load(urls: urls, mode: importMode) }
            }
        }
        .alert(
            "Couldn't delete the photos",
            isPresented: Binding(
                get: { model.deleteError != nil },
                set: { if !$0 { model.deleteError = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(model.deleteError ?? "")
        }
        .task {
            if model.authorizationStatus == .notDetermined {
                await model.requestAuthorization()
            }
        }
    }

    private var authorizationView: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            if model.authorizationStatus == .notDetermined {
                Text("Photo Updater needs access to your photo library.")
                Button("Request Access") {
                    Task { await model.requestAuthorization() }
                }
            } else {
                Text("Photo library access was denied.")
                Text("Grant access in System Settings → Privacy & Security → Photos, then relaunch.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropZones: some View {
        HStack(spacing: 16) {
            dropZone(
                .update,
                title: "Update Photos",
                message: "Drop edited or new photos, or a folder of them, to update or add them in Photos",
                systemImage: "square.and.arrow.down.on.square",
                tint: .accentColor
            )
            dropZone(
                .removeRejects,
                title: "Remove Rejects",
                message: "Drop exports of your Lightroom rejects to find and delete them in Photos",
                systemImage: "trash",
                tint: .red
            )
        }
        .padding(16)
    }

    private func dropZone(
        _ mode: ReviewMode, title: String, message: String, systemImage: String, tint: Color
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(tint)
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            Button("Choose Photos or Folder…") {
                importMode = mode
                showingImporter = true
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 2, dash: [8]))
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            Task { await model.load(urls: urls, mode: mode) }
            return true
        }
    }

    private var reviewLayout: some View {
        VStack(spacing: 0) {
            HSplitView {
                matchList
                    .frame(minWidth: 380, idealWidth: 420, maxWidth: 560)
                ReviewPane(match: model.selectedMatch, mode: model.mode)
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
    }

    @ViewBuilder
    private var matchList: some View {
        switch model.mode {
        case .update: updateList
        case .removeRejects: rejectList
        }
    }

    private var rejectList: some View {
        List(selection: $model.selectedMatchID) {
            rejectSection("Rejects — will be deleted from Photos") { !$0.needsReviewBeforeDeleting }
            rejectSection("Check first — kept unless you check them") { $0.needsReviewBeforeDeleting }
            if !model.unmatched.isEmpty {
                Section("Not found in Photos — nothing to delete") {
                    ForEach(model.unmatched) { item in
                        NotFoundRow(item: item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rejectSection(
        _ title: String, where isIncluded: @escaping (Match) -> Bool
    ) -> some View {
        if model.matches.contains(where: isIncluded) {
            Section {
                ForEach($model.matches) { $match in
                    if isIncluded(match) {
                        MatchRow(match: $match, mode: .removeRejects)
                            .tag(match.id)
                    }
                }
            } header: {
                sectionHeader(
                    title,
                    allSelected: model.allMatchesSelected(where: isIncluded),
                    setAll: { model.setAllMatchesSelected($0, where: isIncluded) }
                )
            }
        }
    }

    private var updateList: some View {
        List(selection: $model.selectedMatchID) {
            if !model.matches.isEmpty {
                Section {
                    ForEach($model.matches) { $match in
                        MatchRow(match: $match, mode: .update)
                            .tag(match.id)
                    }
                } header: {
                    sectionHeader(
                        "Matched — will update the photo in place",
                        allSelected: model.allMatchesSelected(),
                        setAll: { model.setAllMatchesSelected($0) }
                    )
                }
            }
            if !model.unmatched.isEmpty {
                Section {
                    ForEach($model.unmatched) { $item in
                        UnmatchedRow(item: $item)
                    }
                } header: {
                    sectionHeader(
                        "Not matched — will add as new photos",
                        allSelected: model.allAddsSelected,
                        setAll: model.setAllAddsSelected
                    )
                }
            }
        }
    }

    /// Section title with a button that checks every row, or unchecks them
    /// when all are already checked. `allSelected` is nil when no rows remain.
    private func sectionHeader(
        _ title: String, allSelected: Bool?, setAll: @escaping (Bool) -> Void
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(allSelected == true ? "Uncheck All" : "Check All") {
                setAll(allSelected != true)
            }
            .controlSize(.small)
            .disabled(allSelected == nil || model.isCommitting)
        }
    }

    private var footer: some View {
        HStack {
            Text("\(model.matches.count) matched · \(model.unmatched.count) not matched")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Rescan") {
                Task { await model.rescan() }
            }
            .disabled(model.isCommitting)
            switch model.mode {
            case .update:
                Button(applyTitle) {
                    Task { await model.applySelected() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedCount + model.selectedAddCount == 0 || model.isCommitting)
            case .removeRejects:
                // No keyboard shortcut, so Return can't start a deletion.
                Button(deleteTitle, role: .destructive) {
                    Task { await model.deleteSelectedRejects() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(model.selectedCount == 0 || model.isCommitting)
            }
        }
        .padding(12)
    }

    private var deleteTitle: String {
        "Delete \(model.selectedCount) Photo\(model.selectedCount == 1 ? "" : "s")"
    }

    /// "Apply 3 Edits", "Add 1 Photo", or "Apply 3 Edits & Add 1 Photo".
    private var applyTitle: String {
        let edits = model.selectedCount
        let adds = model.selectedAddCount
        var parts: [String] = []
        if edits > 0 || adds == 0 { parts.append("Apply \(edits) Edit\(edits == 1 ? "" : "s")") }
        if adds > 0 { parts.append("Add \(adds) Photo\(adds == 1 ? "" : "s")") }
        return parts.joined(separator: " & ")
    }
}

// MARK: - List rows

private struct MatchRow: View {
    @Binding var match: Match
    let mode: ReviewMode

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $match.isSelected)
                .labelsHidden()
                .disabled(match.status == .done || (mode == .removeRejects && !match.canDelete))

            FileThumbnailView(url: match.export.url)
            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
            AssetThumbnailView(asset: match.asset)

            VStack(alignment: .leading, spacing: 2) {
                Text(match.export.filename)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Group {
                    switch mode {
                    case .update:
                        Text("\(formatBytes(match.assetFileSize)) → \(formatBytes(match.export.fileSize))")
                    case .removeRejects:
                        Text("In Photos: \(match.assetFilename)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    confidenceBadge
                    if match.asset.isFavorite {
                        Label("Favorite", systemImage: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.pink)
                    }
                    if match.hasExistingAdjustments {
                        Label("Already edited", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if mode == .removeRejects {
                    if !match.isExactName {
                        Label("Names differ", systemImage: "questionmark.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if !match.canDelete {
                        Label("Photos doesn't allow deleting this", systemImage: "lock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if match.status == .done {
                        Label("Moved to Recently Deleted", systemImage: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let duplicate = match.duplicate, match.status != .done {
                    DuplicateLabel(duplicate: duplicate)
                }
            }

            Spacer()
            StatusIcon(status: match.status)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var confidenceBadge: some View {
        switch match.confidence {
        case .high:
            Label("Name + time", systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.green)
        case .timeSkew:
            Label(timeSkewText, systemImage: "clock.badge.questionmark")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var timeSkewText: String {
        guard let delta = match.timeDelta else { return "No time data" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        let offset = formatter.string(from: abs(delta)) ?? "\(Int(abs(delta)))s"
        return "Times differ by \(offset)"
    }
}

private struct UnmatchedRow: View {
    @Binding var item: UnmatchedExport

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $item.isSelected)
                .labelsHidden()
                .disabled(item.status == .done)
                .help("Add this file to your library as a new photo")

            FileThumbnailView(url: item.export.url)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.export.filename)
                    Text(formatBytes(item.export.fileSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(item.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let duplicate = item.duplicate, item.status != .done {
                    DuplicateLabel(duplicate: duplicate)
                }
                if item.isSelected {
                    Label(
                        item.status == .done ? "Added as a new photo" : "Will be added as a new photo",
                        systemImage: "plus.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.blue)
                }
            }
            Spacer()
            StatusIcon(status: item.status)
        }
        .padding(.vertical, 4)
        .opacity(item.isSelected ? 1 : 0.6)
    }
}

private struct NotFoundRow: View {
    let item: UnmatchedExport

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnailView(url: item.export.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.export.filename)
                Text(item.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .opacity(0.6)
    }
}

private struct DuplicateLabel: View {
    let duplicate: Duplicate

    var body: some View {
        Label(text, systemImage: "equal.circle")
            .font(.caption)
            .foregroundStyle(duplicate.kind == .unverified ? Color.orange : Color.secondary)
    }

    private var text: String {
        switch duplicate.kind {
        case .inLibrary: "Already in library, same picture as \(duplicate.filename)"
        case .inBatch: "Same picture as \(duplicate.filename) in this batch"
        case .unverified: "May be the same as \(duplicate.filename) in library, couldn't compare"
        }
    }
}

private struct StatusIcon: View {
    let status: CommitStatus

    var body: some View {
        switch status {
        case .pending:
            EmptyView()
        case .working:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .help(message)
        }
    }
}

// MARK: - Review pane

private struct ReviewPane: View {
    let match: Match?
    let mode: ReviewMode
    @State private var wipeFraction: CGFloat = 0.5
    @State private var newImage: NSImage?
    @State private var currentImage: NSImage?

    var body: some View {
        if let match {
            VStack(spacing: 12) {
                ZStack {
                    Color(nsColor: .underPageBackgroundColor)
                    if let currentImage, let newImage {
                        BeforeAfterWipe(
                            currentImage: currentImage,
                            newImage: newImage,
                            fraction: $wipeFraction
                        )
                        .padding(8)
                        .overlay(alignment: .topLeading) {
                            versionChip("Current in Library")
                        }
                        .overlay(alignment: .topTrailing) {
                            versionChip(exportTitle)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .help("Drag the divider to wipe between the library photo (left) and the Lightroom export (right)")

                infoBar(for: match)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .task(id: match.id) {
                await loadImages(for: match)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "photo.badge.magnifyingglass")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("Select a photo to review")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var exportTitle: String {
        mode == .update ? "New Edit" : "Lightroom Reject"
    }

    private func versionChip(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .fontWeight(.medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(16)
    }

    private func infoBar(for match: Match) -> some View {
        HStack(spacing: 20) {
            versionInfo(
                title: "Current in Library",
                name: match.assetFilename,
                dimensions: match.assetDimensionsText,
                size: match.assetFileSize
            )
            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)
            versionInfo(
                title: exportTitle,
                name: match.export.filename,
                dimensions: match.export.dimensionsText,
                size: match.export.fileSize
            )
            Spacer()
        }
    }

    private func versionInfo(
        title: String, name: String, dimensions: String?, size: Int64?
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
            Text(name)
                .font(.callout)
                .lineLimit(1)
            Text("\(dimensions ?? "—") · \(formatBytes(size))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func loadImages(for match: Match) async {
        wipeFraction = 0.5
        newImage = nil
        currentImage = nil

        let exportURL = match.export.url
        async let loadedNew = loadFileImage(url: exportURL)
        async let loadedCurrent = loadAssetImage(asset: match.asset)
        let (new, current) = await (loadedNew, loadedCurrent)
        guard !Task.isCancelled else { return }
        newImage = new
        currentImage = current
    }

    private func loadFileImage(url: URL) async -> NSImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            return NSImage(cgImage: cgImage, size: .zero)
        }.value
    }

    private func loadAssetImage(asset: PHAsset) async -> NSImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 2400, height: 2400),
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

// MARK: - Before/after wipe

/// Both versions overlaid at identical fitted size, split by a draggable
/// divider: current library photo to its left, new edit to its right.
private struct BeforeAfterWipe: View {
    let currentImage: NSImage
    let newImage: NSImage
    @Binding var fraction: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                fitted(currentImage, in: geo.size, band: 0...fraction)
                fitted(newImage, in: geo.size, band: fraction...1)
                divider(at: geo.size.width * fraction, height: geo.size.height)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        fraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                    }
            )
        }
    }

    private func fitted(_ image: NSImage, in size: CGSize, band: ClosedRange<CGFloat>) -> some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: size.width, height: size.height)
            .clipShape(HorizontalBand(from: band.lowerBound, to: band.upperBound))
    }

    private func divider(at x: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(.white)
                .frame(width: 2, height: height)
                .shadow(color: .black.opacity(0.4), radius: 2)
            Circle()
                .fill(.white)
                .frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.4), radius: 3)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.gray)
        }
        .position(x: x, y: height / 2)
    }
}

/// A vertical slice of the view's bounds, expressed as width fractions.
private struct HorizontalBand: Shape {
    let from: CGFloat
    let to: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.width * from,
            y: 0,
            width: rect.width * (to - from),
            height: rect.height
        ))
    }
}

// MARK: - Thumbnails

private struct FileThumbnailView: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ThumbnailFrame(image: image)
            .task {
                image = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 128,
                    ]
                    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    else { return nil }
                    return NSImage(cgImage: cgImage, size: .zero)
                }.value
            }
    }
}

private struct AssetThumbnailView: View {
    let asset: PHAsset
    @State private var image: NSImage?

    var body: some View {
        ThumbnailFrame(image: image)
            .task {
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                options.deliveryMode = .opportunistic
                PHImageManager.default().requestImage(
                    for: asset,
                    targetSize: CGSize(width: 128, height: 128),
                    contentMode: .aspectFill,
                    options: options
                ) { result, _ in
                    if let result { image = result }
                }
            }
    }
}

private struct ThumbnailFrame: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
