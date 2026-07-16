import Photos
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingFolderPicker = false

    var body: some View {
        Group {
            if !model.isAuthorized {
                authorizationView
            } else if model.folderURL == nil {
                dropZone
            } else if model.isScanning {
                ProgressView("Matching exports against your library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                matchList
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Choose Folder…") { showingFolderPicker = true }
                    .disabled(!model.isAuthorized || model.isCommitting)
            }
        }
        .fileImporter(
            isPresented: $showingFolderPicker,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                Task { await model.loadFolder(url) }
            }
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

    private var dropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Drop a folder of Lightroom exports here")
                .font(.title3)
            Text("or use Choose Folder… in the toolbar")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return false }
            Task { await model.loadFolder(url) }
            return true
        }
    }

    private var matchList: some View {
        VStack(spacing: 0) {
            List {
                if !model.matches.isEmpty {
                    Section("Matched — will update the photo in place") {
                        ForEach($model.matches) { $match in
                            MatchRow(match: $match)
                        }
                    }
                }
                if !model.unmatched.isEmpty {
                    Section("Not matched — will be skipped") {
                        ForEach(model.unmatched) { item in
                            UnmatchedRow(item: item)
                        }
                    }
                }
            }
            Divider()
            HStack {
                if let folderURL = model.folderURL {
                    Text(folderURL.path)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Rescan") {
                    Task { await model.rescan() }
                }
                .disabled(model.isCommitting)
                Button("Apply \(model.selectedCount) Edit\(model.selectedCount == 1 ? "" : "s")") {
                    Task { await model.applySelected() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedCount == 0 || model.isCommitting)
            }
            .padding(12)
        }
    }
}

private struct MatchRow: View {
    @Binding var match: Match

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: $match.isSelected)
                .labelsHidden()
                .disabled(match.status == .done)

            FileThumbnailView(url: match.export.url)
            VStack(alignment: .leading) {
                Text(match.export.filename).fontWeight(.medium)
                if let date = match.export.captureDate {
                    Text(date, format: .dateTime.year().month().day().hour().minute().second())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 180, alignment: .leading)

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            AssetThumbnailView(asset: match.asset)
            VStack(alignment: .leading) {
                Text(match.assetFilename).fontWeight(.medium)
                if let date = match.asset.creationDate {
                    Text(date, format: .dateTime.year().month().day().hour().minute().second())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 180, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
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

            Spacer()
            statusView
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var confidenceBadge: some View {
        switch match.confidence {
        case .high:
            Label("Name + time match", systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.green)
        case .timeSkew:
            Label(timeSkewText, systemImage: "clock.badge.questionmark")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var timeSkewText: String {
        guard let delta = match.timeDelta else { return "Name match, no time data" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        let offset = formatter.string(from: abs(delta)) ?? "\(Int(abs(delta)))s"
        return "Name match, times differ by \(offset)"
    }

    @ViewBuilder
    private var statusView: some View {
        switch match.status {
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

private struct UnmatchedRow: View {
    let item: UnmatchedExport

    var body: some View {
        HStack(spacing: 12) {
            FileThumbnailView(url: item.export.url)
            Text(item.export.filename)
            Text(item.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 4)
        .opacity(0.6)
    }
}

private struct FileThumbnailView: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        thumbnail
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

    @ViewBuilder
    private var thumbnail: some View {
        ThumbnailFrame(image: image)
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
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
