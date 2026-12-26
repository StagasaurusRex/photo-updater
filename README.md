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

Exports with no matching library photo are listed under **Not matched** and
added to your library as new photos by default; uncheck any you want to skip.
They're added together as one import, and as-is, so nothing is re-encoded. Each
section has a **Check All** / **Uncheck All** button.

Files showing the same picture as a photo already in your library, or as another
file you dropped in, are labeled and left unchecked, even under a different
name. The pictures are compared rather than the files, so exporting again from
Lightroom with the same settings counts as the same. Exports with a different
edit, size, or quality don't. Checking may download iCloud-only photos, but only
likely copies.

## Removing rejects

If you import a whole shoot into Photos before choosing your picks in Lightroom,
you can delete the rejects from Photos afterwards:

1. In Lightroom, filter to rejected photos and export them as small, low-quality
   JPEGs. Only the filename and capture time are used for matching, so keep the
   original filename and include all metadata.
2. Drop them on **Remove Rejects**, review the list, and click **Delete**. Photos
   asks you to confirm.

Do this before deleting the rejects from Lightroom. Photos start out checked only
when the filename and capture time both match. Favorites, photos that have been
edited, and uncertain matches are listed separately, labeled, and unchecked.
Unflagged photos aren't affected, because you only export rejects.

Deleted photos stay in Recently Deleted for about 30 days. In an iCloud Shared
Library, they're removed for everyone.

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

To build a Release copy and install it into `/Applications`:

```sh
scripts/install.sh                          # ad-hoc signed, this Mac only
DEVELOPMENT_TEAM=ABCDE12345 scripts/install.sh  # signed with your team
```

Ad-hoc builds may make macOS ask for Photos access again after each rebuild;
signing with your team avoids that. Run `scripts/install.sh --help` for options.

To work on the app in Xcode instead:

```sh
xcodegen generate
open PhotoUpdater.xcodeproj
```

Set your development team in Signing & Capabilities if Xcode asks, then run.
On first launch the app requests read/write access to your photo library.

## Safety notes

- Updating never deletes anything. Only **Remove Rejects** deletes photos, after
  you confirm. Every applied edit can be undone per-photo with
  **Revert to Original** in Photos.
- The app records adjustment data (`com.symplany.photoupdater`) on each asset
  it edits; assets that already have edits are flagged in the review list.
- iCloud sync propagates the new rendered image to other devices/members after
  a short delay.
