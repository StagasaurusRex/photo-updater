# Photo Updater

Photo Updater is the bridge between Adobe Lightroom and Apple Photos. It's a
personal Mac app, made for one user, in a private repo.

## Purpose

The app supports this process:

1. Take pictures with a camera.
2. Import them into Lightroom.
3. Copy them to Apple Photos.

This isn't a one-time copy. Over time, new photos get copied across, and photos
already in Photos get edited again in Lightroom. **The Photos library must stay
in sync with Lightroom through all of it.** The same exports may be dropped in
many times, so for each file the app should do the right thing:

| Export | What the app does |
| --- | --- |
| New photo | Adds it to Photos, with the rest of the batch as one import |
| New edit of a photo already in Photos | Updates that photo in place |
| Same picture as one already in Photos | Labels it and leaves it unchecked |
| Reject, dropped on Remove Rejects | Deletes the matching photo from Photos, after review |

Sometimes the camera JPEGs go into Photos first, so family can see them in the
iCloud Shared Library, and picks and rejects are chosen in Lightroom (the
cloud-based one, not Classic) later. Unflagged means "no decision yet", so those
photos always stay in Photos.

## Principles

- **Never lose anything in Photos.** Update photos in place so favorites, albums,
  dates, and shared library state survive, and Revert to Original still works.
  Delete library photos only through Remove Rejects, for files explicitly dropped
  there and reviewed. Never infer a reject from a missing export. Favorites,
  edited photos, and uncertain matches must start unchecked and labeled.
- **Don't create duplicates.** Repeat exports from Lightroom differ in metadata,
  so compare pictures, not bytes.
- **Good defaults, with review.** Check whatever should normally be applied, show
  why each file was classified as it was, and change the library only on Apply.
- **Build for this one workflow.** Don't add settings or generality for other
  users.

## Code

SwiftUI and PhotoKit, macOS 15+, sandboxed. In `PhotoUpdater/`:

- `ExportScanner.swift`: reads dropped files and folders
- `AssetMatcher.swift`: matches exports to library photos by filename and
  capture time
- `DuplicateFinder.swift`: finds repeats in the library and within the batch
- `PictureComparer.swift`: decides whether two files show the same picture
- `EditCommitter.swift`: applies an export to an existing photo as an edit
- `LibraryImporter.swift`: adds new photos as one import
- `RejectRemover.swift`: deletes the library photos that match rejects
- `AppModel.swift`, `ContentView.swift`: app state and UI

`project.yml` is the source of truth for the Xcode project. The `.xcodeproj`,
`Info.plist`, and entitlements are generated and ignored by git, so don't edit
them. Run `xcodegen generate` after adding or removing files.

## Working on it

- There's no test suite. Check that the app builds before committing:

  ```sh
  xcodegen generate --quiet
  xcodebuild -project PhotoUpdater.xcodeproj -scheme PhotoUpdater \
    -destination 'generic/platform=macOS' -derivedDataPath build \
    -quiet CODE_SIGN_IDENTITY=- build
  ```

- `scripts/install.sh` builds the app, installs it into `/Applications`, and
  opens it.
- Don't change the real Photos library to test something without asking. Say
  what hasn't been tested against it.
- Keep `README.md` up to date when behavior changes.

## Git

Commit and push finished changes automatically, straight to `main`, without
asking. No branches or pull requests are needed. Commit only work that builds,
and never commit secrets, exported photos, or other personal files. Ask before
force-pushing or rewriting history.
