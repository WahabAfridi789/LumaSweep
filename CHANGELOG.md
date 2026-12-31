# Release history

Each release has a versioned Git tag and a [GitHub release](https://github.com/WahabAfridi789/LumaSweep/releases) with installation notes. GitHub links the changes to their merged pull requests.

## 4.2.0 · 2026-12-31

[DMG installer](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.2.0/LumaSweep-4.2.0-arm64.dmg) · [ZIP](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.2.0/LumaSweep-4.2.0-arm64.zip) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v4.2.0)

- Speed up folder scans with batched metadata for smaller directories, more compact folder records and shorter waits when macOS delays a scan. Animate the Home wiper with Core Animation.
- Investigate Home and Library storage in Space Detective. Review the largest items, open a location in Space Lens and optionally save standard folder sizes across launches.
- Compare nested files across two folder maps, with separate growth and reduction totals, path search and filters. The detailed comparison stays in memory.
- Compact file metadata and reuse identical names in memory. Batch metadata reads for ordinary files and retain individual checks for folders, links and unsupported attributes.
- See how many entries were examined across both scans. The comparison counts all measured changes and keeps the largest 1,000 nested changes for review.

## 4.1.0 · 2026-12-30

[DMG installer](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.1.0/LumaSweep-4.1.0-arm64.dmg) · [ZIP](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.1.0/LumaSweep-4.1.0-arm64.zip) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v4.1.0)

- Set a recovery goal in Cleanup Assistant and review suggested temporary files, caches and logs.
- Opt into Storage Guardian for hourly growth tracking in Downloads, Chrome, npm, Homebrew and Xcode.
- Organize Downloads with protected duplicate references and verified external copies.
- Inspect app leftovers and separately review eligible cache and log files before uninstalling.
- Open Cleanup History to restore eligible unchanged files from Trash. Use Finder for apps and folders.
- Check GitHub releases manually or enable daily checks. Verify signed installers before opening them.

## 4.0.1 · 2026-12-30

[DMG installer](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.0.1/LumaSweep-4.0.1-arm64.dmg) · [ZIP](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.0.1/LumaSweep-4.0.1-arm64.zip) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v4.0.1)

- Fix a launch freeze caused by repeatedly writing the same menu bar visibility setting.
- Reduce memory during large scans, duplicate checks and developer project reviews. Canceling a rescan still preserves the previous results.
- Keep fewer image previews in memory and release cached previews when macOS signals memory pressure. Previews regenerate as needed.
- Preserve scan limits, exclusions, byte-for-byte duplicate checks and confirmations before moving anything to Trash.

In three local release-mode runs of the [large-report benchmark](README.md#test-and-reproduce-the-gallery), median peak resident memory fell from 282 MB to 176 MB. The test process used a median of 24 MB after clearing results, down from 114 MB. These figures describe synthetic reports on one Mac. Actual memory use varies by workload.

[Updating from 4.0.0](Docs/Guide.md#updating-from-400) · [Compare changes](https://github.com/WahabAfridi789/LumaSweep/compare/v4.0.0...v4.0.1)

## 4.0.0 · 2026-12-30

[DMG installer](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.0.0/LumaSweep-4.0.0-arm64.dmg) · [ZIP](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.0.0/LumaSweep-4.0.0-arm64.zip) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v4.0.0)

- Scan a workspace for installed dependencies and generated output across projects. Filter by technology or path, select all eligible folders, review rebuild instructions and confirm a move to Trash. Shared stores and ambiguous results stay protected.
- Compare two Space Lens scans of the same folder to see what grew, shrank or disappeared.
- Track free space and up to four folders with optional local history, refill detection, forecasts and low-space or growth notifications while LumaSweep runs.
- Review CPU, memory pressure, battery, network and storage readings in Mac Health. Turn on the optional menu bar monitor for quicker access.
- Verify a file on a local external drive with SHA-256, keep a searchable local archive index and restore without overwriting. Moving the original is a separate decision.
- Inspect third-party apps and related files. Move only eligible, account-owned app bundles to Trash and keep support data in place.
- Find the tools in the Go menu. See [the guide](Docs/Guide.md) for shortcuts, limits, recovery and safety checks.

## 3.6.0 · 2026-12-29

[Download for Apple silicon](https://github.com/WahabAfridi789/LumaSweep/releases/download/v3.6.0/LumaSweep-3.6.0-arm64.zip) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v3.6.0)

This is the first public download since 3.3.0. It includes the storage and performance improvements from the 3.4.0 and 3.5.0 previews.

### Settings and space planning

- Open Settings in the main window with the gear or Command-comma. Search six sections and return to the previous page with Escape.
- Plan for a download or project using measured free space, an adjustable reserve and the estimated impact of files selected for review. Follow the estimate in the selection bar.
- Confirm before changing scan options that would discard results. Optionally remember scan depth, thresholds and comparison preferences. Personal folders and wider mapping remain session-only.
- Adjust the Performance refresh interval and remember the last app sort order.

### Memory and CPU

- Open **Performance** from Smart Care or press Command-3. See memory pressure, compressed RAM, swap and CPU activity without a disk scan.
- Set a baseline before starting a task. Search running apps and compare memory growth or CPU load, including measurable helpers inside the app bundle.
- Switch to an app to review your work. A normal quit request for an eligible app requires confirmation. There is no force quit, bulk closing or automated cleanup.
- Use **Clear scan data** to release LumaSweep’s own results, map and thumbnail cache. Files and saved exclusions stay in place.

### Explore and review

- Start from a storage dial, choose Quick or Deep and open a folder map or a personal file review.
- Switch between bubbles and an area-proportional treemap of the current page. Jump back to an enclosing folder without losing earlier searches.
- Inspect the cleanup breakdown by pointing at a category and compare up to eight scans in the current session. Partial results carry a warning.
- Filter large and old files together by type, search with Command-F and save exact exclusions across launches when desired.
- Adjust effect volume, preview a cue and optionally enable a soft navigation click. Use Command-1 through Command-8 to switch sections.

### Accuracy and safety

- Keep verified matches separate from ordinary review slots. Resolve repeated paths consistently and count hard links once in protected folder measurements.
- Recheck image similarity before Trash, recognize more project and backup patterns, and keep compressed documents out of routine cache cleanup.
- Invalidate selections immediately when scan thresholds change. Keep excluded reference files visible as locked context without loading previews.
- Check releases and pull requests on macOS and verify the extracted archive before distribution.

[Changes from 3.3.0](https://github.com/WahabAfridi789/LumaSweep/compare/v3.3.0...v3.6.0)

## 3.3.0 · 2026-12-27

First public release with interactive Space Lens bubbles, dedicated read-only home maps, cleanup review, duplicate and similar image discovery, and a native SwiftUI gallery.

[Release and source](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v3.3.0)
