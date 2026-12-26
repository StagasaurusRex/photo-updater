import Photos

/// Deletes the library photos that match Lightroom rejects. Photos always asks
/// the user to confirm, and keeps deleted photos in Recently Deleted.
enum RejectRemover {
    /// Returns false, with nothing deleted, if the user declined to confirm.
    static func delete(_ assets: [PHAsset]) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return false
        }
    }
}
