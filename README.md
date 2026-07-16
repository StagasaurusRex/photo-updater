# Photo Updater

A small Mac app that applies Lightroom-edited versions onto the photos already
in your Apple Photos library — **in place**. Because each edit is committed to
the existing asset (via PhotoKit content editing) rather than replacing it,
favorites, album membership, capture dates, and iCloud Shared Library state all
survive untouched, and the original HEIF stays available via **Revert to
Original** in Photos.

## Workflow

1. Shoot RAW + HEIF. Import the HEIFs into Photos right away.
2. Later, edit the RAWs in Lightroom.
3. Export the edited images (see export settings below).
4. Open Photo Updater and drop the exported photos in — individual files, a
   multi-selection, or a whole folder. Review each match in the large preview:
   both versions are overlaid with a draggable divider, current library photo
   on the left and new edit on the right, with dimensions and file sizes shown
   for both. Then click **Apply**.

## Lightroom export settings

- **Format:** JPEG, quality 90+ (the app transcodes other formats to JPEG,
  but exporting JPEG directly avoids a second compression pass).
- **Filename:** keep the original filename (e.g. `DSCF1234.jpg`). Suffixes like
  `DSCF1234-Edit.jpg` or `DSCF1234-2.jpg` still match.
- **Metadata:** include all metadata — the EXIF capture date is required for
  matching.

## How matching works

Each export is matched to a library asset by **original filename** (the RAW and
HEIF share a base name), confirmed by **EXIF capture date**. Candidates are
fetched from a ±26 h window around the capture time so time-zone quirks can't
cause a miss, then filtered by filename; ties go to the closest capture time.
Rows where the times disagree are flagged so you can review before applying.

## Building

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

```sh
xcodegen generate
open PhotoUpdater.xcodeproj
```

Set your development team in Signing & Capabilities if Xcode asks, then run.
On first launch the app requests read/write access to your photo library.

## Safety notes

- Nothing is deleted. Every applied edit can be undone per-photo with
  **Revert to Original** in Photos.
- The app records adjustment data (`com.symplany.photoupdater`) on each asset
  it edits; assets that already have edits are flagged in the review list.
- iCloud sync propagates the new rendered image to other devices/members after
  a short delay.
