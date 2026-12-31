# LumaSweep

**Find what filled your Mac, review generated folders across projects and see what changes after cleanup.**

[Download for Apple silicon](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.2.0/LumaSweep-4.2.0-arm64.dmg) · [ZIP](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.2.0/LumaSweep-4.2.0-arm64.zip) · [Installation](#install) · [User guide](Docs/Guide.md) · [Release notes](https://github.com/WahabAfridi789/LumaSweep/releases/tag/v4.2.0)

LumaSweep is a native SwiftUI app for macOS 14 and later. Scans and measurements run on your Mac. No accounts, telemetry, helper service or package installations are required. Storage Timeline and the menu bar monitor are optional. This build is signed locally and has no Apple notarization.

**New in 4.2.0** · Use Space Detective to find large folders and compare individual files across two scans. [Upgrade guide](Docs/Guide.md#installing-updates)

![Smart Care with free space, scan depth and shortcuts to the new tools](Docs/Images/welcome.jpg)

## Space Detective

**Where did my space go?** Open **Smart Care → Space Detective** or press **⇧⌘G**. Scan Home to see the largest locations, including hidden app data. Select a folder for a breakdown and advice. Save a local baseline if you want to compare standard folder sizes after restarting.

| Find the biggest locations | Follow changes down to individual files |
| --- | --- |
| ![Space Detective with Downloads selected and a list of the largest items](Docs/Images/tool-detective.jpg) | ![Nested file comparison showing file growth and reductions separately](Docs/Images/nested-changes.jpg) |

A 10 GB export and a 10 GB reduction in the same folder can leave its total unchanged. **Rescan & Compare** shows both changes. File details stay in memory for the current session. [How comparisons work](Docs/Guide.md#space-detective)

The comparison examines both maps, including changes beyond six million entries. If macOS restricts access, a partial map shows what could be measured.

## Make room for a download

Open **Make Room** in Smart Care. Enter the amount you need, or bring over the shortfall from Space Planner. The assistant counts existing selections, suggests routine files until it reaches the goal and shows the remaining gap. Personal files always need your attention. Actual free space changes after you empty Trash.

![Cleanup Assistant with an estimate and choices for each category](Docs/Images/tool-assistant.jpg)

| Downloads Organizer | Cleanup History |
| --- | --- |
| ![Downloads sorted into categories for review](Docs/Images/tool-downloads.jpg) | ![Recent moves and per-file restore eligibility](Docs/Images/tool-recovery.jpg) |
| Review a top-level file, move it into a category folder, make a verified external copy or send it to Trash. | Review recent moves and restore unchanged files to unoccupied original paths. Use Finder for folders, apps or restricted access. |

**Privacy** · Cleanup History stores recent paths on this Mac. Clear these records separately from scan data. Manual and optional daily update checks contact GitHub without sending scan results or file names.

## Clean development projects in one pass

Open **Developer** and choose a projects folder. Search for `node_modules` or `.next`, filter by technology, or choose **Select All Eligible** across the entire workspace. Review the paths and rebuild hints, stop your servers and builds, then confirm the move to Trash.

![Developer Cleanup with npm dependencies, Next.js output, Swift, Rust and Python projects](Docs/Images/tool-developer.jpg)

LumaSweep checks project markers, generated contents, recent changes and exclusions before offering a move. React projects can qualify through their installed packages. The scanner also recognizes Next.js, Angular, Vite, Nuxt, SvelteKit, Astro, Python, Swift, Rust, Java, Kotlin, Flutter and .NET outputs. Generic build folders and ambiguous dependencies stay protected. Check for local edits before approving a whole folder. Reinstalling may need network or private registry access.

**Shared Storage** measures common package caches, simulators and Docker Desktop storage separately. These can contain persistent data and never enter bulk cleanup. [Supported folder types and limits](Docs/Guide.md#developer-cleanup)

## Catch storage growth and investigate slowdowns

| Storage Timeline | Mac Health |
| --- | --- |
| ![Storage Timeline with a chart of free space and tracked folders](Docs/Images/tool-timeline.jpg) | ![Mac Health showing live CPU, memory pressure, battery and suggested actions](Docs/Images/tool-health.jpg) |
| Turn on Storage Guardian to catch growth in Downloads and four common caches or build locations. Add up to four custom folders and opt into alerts. | Check live readings and act on a specific symptom. Enable the menu bar speedometer here or in General settings. |

## Archive a file or inspect an app

| Smart Archive | App Uninstaller |
| --- | --- |
| ![Smart Archive with a searchable index of verified external copies](Docs/Images/tool-archive.jpg) | ![App Uninstaller distinguishing an app from related protected files](Docs/Images/tool-removal.jpg) |
| Copy one file to a local external drive, verify it and restore it later without overwriting a destination. Moving the original to Trash requires separate approval. | Inspect leftovers and review old cache or log files separately before moving an eligible app bundle to Trash. Support files and preferences stay protected. |

Use the **Go** menu to reach each tool directly. For keyboard shortcuts, press **Shift-Command** with **M** for Assistant, **O** for Downloads, **Y** for History, **I** for Updates, **D** for Developer, **T** for Timeline, **A** for Archive, **U** for Uninstall or **H** for Mac Health.

## Will this download fit?

Open **Plan space** on Smart Care. Enter a project size and the space you want to keep free. See how much more you need, then follow a suggested cleanup category and watch the estimated gap change as you review files. The measured free space updates separately. [How the planner works](Docs/Guide.md#plan-space-for-a-project)

| Settings | Space planner |
| --- | --- |
| ![In-window Settings with search, login, motion and sound preferences](Docs/Images/settings.jpg) | ![Space planner showing a 2 GB shortfall and the estimated effect of selections](Docs/Images/planner.jpg) |

Click the **gear** or press **⌘,** to open [Settings](Docs/Guide.md#settings-in-the-main-window) in the main window. Search for “RAM” to change the sampling rate, or “duplicates” to change comparison rules. You can remember scan preferences while keeping the personal folder and wider mapping session-only.

## What’s slowing down my Mac?

Open **Performance** with **⌘3**. Check memory pressure and recent CPU activity before closing anything. If memory pressure is normal, macOS can reuse its cache. When a task feels slow, choose **Set baseline**, repeat the task, and click **Change** to find apps whose memory footprint grew. **Switch** lets you save work first. **Quit…** asks one eligible app to close normally after confirmation.

![Performance with memory pressure, CPU history and changes for sample apps](Docs/Images/performance.jpg)

Readings stay on this Mac and stop when you leave the view. Measurements are estimates. Some helpers and system processes only appear in Activity Monitor. [Reading the numbers and checking a slowdown](Docs/Guide.md#investigate-a-slow-mac)

## Find out what changed

Start a **Quick** or **Deep** scan. Point at a cleanup category to see how much it contributes, or click it to review the individual files. **Compare scans** tracks up to eight scans with the same options and exclusions during this session. A lower junk total can reflect changed files or access, so check the volume’s free space separately.

The original **Command-1** through **Command-8** shortcuts still open Smart Care through My Activity. In Settings, adjust the volume, try a sound, enable navigation clicks or switch off animations. Short sound effects are synthesized locally. Reduce Motion also disables animated movement.

## Start with a map

| Bubbles | Treemap |
| --- | --- |
| ![Space Lens with the same folder highlighted in the list and map](Docs/Images/space-lens.jpg) | ![Treemap of a sample home folder with Pictures highlighted](Docs/Images/treemap.jpg) |
| Follow a folder from the list into the map. | Compare the area of each folder on the current page. |


1. Choose **Space Lens → Home Folder → Scan**, or pick a folder inside your home. This scan reads names and storage metadata. It includes hidden folders, Library, projects, app packages and backups that macOS lets it inspect.
2. Hover over a bubble, a tile or a list row. The same folder lights up in both views, the folder opens slightly, and a label shows its name and size. The percentage appears when both totals are complete. Reduce Motion keeps the information visible without the animation.
3. Click a folder to go deeper. Search the current level, page through groups of 14, and use **⌘[** or **⌘]** to restore your place. Use the enclosing-folder menu to jump up several levels. Tiles divide the current page by measured bytes. Entries with zero, unknown or already-counted sizes stay in the list. Right-click to copy a path or show an item in Finder.
4. Open **Partial Map** to search reported issues by path or reason. A blocked folder can hide an entire subtree. Only grant access you intend, then rescan. The dedicated folder map has no cleanup controls.

### See what grew during a download or build

Scan a folder before you start. Choose **Rescan & Compare** afterward to see which files or subfolders grew or shrank, largest changes first. Switch between **Nested files** and **Top level**. Search the list and reveal an item in Finder. This read-only comparison stays in memory and uses the two most recent scans of the same folder.

![Space Lens showing changes in the disk space used by three folders](Docs/Images/folder-changes.jpg)

### What the numbers mean

| Reading | How to interpret it |
| --- | --- |
| **On disk** | Allocated blocks for accessible files and folders. Hard links count once. Symbolic links count only their own allocation. |
| **Logical** | File lengths. Sparse disk images can be much larger than their local allocation. Small files can use a whole block each. |
| **≥** or **Unknown** | Some entries could not be measured, or the item itself was unreadable. The issue count and the number of direct entries are separate. |
| **Mac storage** | Free space on the volume containing your home. Other accounts, macOS and snapshots also use that volume. |
| **Junk size** | Eligible cleanup results, after exclusions. A backup, a personal video and a locked inventory item never add to this number. |
| **Up to** | An estimate for the current selection, capped by each file’s allocation and length. Trash still uses space. APFS sharing, snapshots and regenerated caches affect eventual recovery. |

The map stays on the selected volume and avoids downloading cloud placeholders. It reports up to 10,000 issue details. A map is a measurement taken over time, so files changing during a scan can affect the total. The general cleanup overview covers a smaller set of locations by default.

## Review before making changes

| Smart Care | Cleanup |
| --- | --- |
| ![Smart Care with disk usage, junk estimate, leftovers, personal files and startup items](Docs/Images/smart-care.jpg) | ![Cleanup Manager with selected cache files, full paths, reasons, sizes and the selection estimate](Docs/Images/cleanup.jpg) |
| Scan once for a storage summary and open any category to inspect it. | Filter by category, folder or path. Save an exact exclusion locally or exclude it just for this session. |

**Cleanup** finds aging user caches, temporary files, logs and eligible generated Xcode artifacts. Deep inspection also inventories shared caches, backups, archives, language resources and potential app leftovers. Protected results stay locked.

**My Clutter** looks for large or old files, installers, duplicate data and visually similar images in a subfolder you choose. Exact matches are checked byte for byte. Similarity is a suggestion. A reference stays locked in each group, and personal files require individual selection and extra approval.

| Large & Old Files | Duplicates |
| --- | --- |
| ![Combined large and old file results with a file type filter](Docs/Images/large-files.jpg) | ![Duplicate review with a protected reference and a second copy selected for review](Docs/Images/duplicates.jpg) |
| Filter by file extension or press **⌘F** to search paths. | Click each copy to compare it with the locked reference. |

**My Tools** lists exclusions. Use **Always Exclude This Path** to remember an exact result path in local preferences. Switch back to **Session only** or choose **Allow** at any time. Excluded paths can still be measured and compared. Allowing an item never selects it.

![Searching and managing saved and session exclusions](Docs/Images/exclusions.jpg)

**Performance → Login Items** lists user LaunchAgents and can request registration of LumaSweep itself at login. Use System Settings for other apps’ login items. **My Activity** shows the session’s operations and the last cleanup receipt.

All screenshots show real app views populated by the [sample gallery test](Tests/LumaSweepTests/GalleryTests.swift).

### Cleanup safety

- Scans are read-only. Quit affected apps and stop builds before reviewing changes. Caches may contain offline work. A move in a synchronized folder can propagate to your other devices.
- Open **Review Selection** to check paths, reasons, sizes and estimated savings. Only the final **Move to Trash** confirmation starts a move.
- LumaSweep checks file identity, location, ownership, links and eligibility again. It skips changed files and reports failures. Stopping does not undo completed moves.
- The system Trash operation takes a path. Another process could rename an item between validation and the move. Avoid changing folders while cleanup runs.
- LumaSweep never empties Trash or falls back to permanent deletion. Use Finder’s **Put Back** where available. Keep backups of important data.

Read the [user guide](Docs/Guide.md) for permissions, scan limits, protected locations and recovery.

## Install

1. On an **Apple silicon Mac with macOS 14 or later**, quit any running copy of LumaSweep. Download the DMG from [GitHub Releases](https://github.com/WahabAfridi789/LumaSweep/releases/latest). The release notes include SHA-256 checksums for both downloads.
2. Open the DMG, drag **LumaSweep** to **Applications**, choose **Replace** if upgrading, wait for the copy and eject the disk image. For the ZIP, unzip it and move **LumaSweep.app** to Applications instead. Keep one installed copy if you use Open at Login.
3. Open LumaSweep from Applications. This build uses a local ad-hoc signature and hardened runtime. It has no Developer ID signature or Apple notarization.
4. If macOS cannot verify the developer and you have verified and trust this download, follow [Apple’s first-launch instructions](https://support.apple.com/en-us/102445). After attempting to open it, go to **System Settings → Privacy & Security → Open Anyway** if available, then confirm. Keep Gatekeeper enabled. Stop if macOS reports malware, damage or tampering.

For later releases, choose **LumaSweep → Check for Updates…**. Read the release notes and choose when to download. The app verifies the DMG using its embedded release key before opening it. Complete the same drag-to-Applications steps. Automatic checks are optional.

![Software Updates with daily checks and release notes](Docs/Images/tool-updates.jpg)

## Build from source

Use macOS 14 or later, Xcode 15 or newer with the macOS 14 SDK or later, and Swift 5.9 or newer. Open Xcode once to complete setup. Build as your regular user.

~~~sh
git clone https://github.com/WahabAfridi789/LumaSweep.git
cd LumaSweep
xcrun swift test -c release
bash Scripts/build.sh
codesign --verify --deep --strict --verbose=2 dist/LumaSweep.app
open dist/LumaSweep.app
~~~

The build script draws the app icon from Swift source, packages the app and signs it locally. Move an existing app out of `dist` before rebuilding. To edit in Xcode, open `Package.swift`. The build targets the current architecture. Testing covered Apple silicon. Intel builds remain unverified.

## Following development

[Pull requests](https://github.com/WahabAfridi789/LumaSweep/pulls?q=is%3Apr) track changes. The [macOS workflow](https://github.com/WahabAfridi789/LumaSweep/actions/workflows/macos.yml) tests PRs and version tags, builds a signed archive and verifies the extracted app. See [Releasing](Docs/Releasing.md) for versioning, checksums and publishing.

## Inside the project

| Area | Code |
| --- | --- |
| Maintenance tools | [Developer Cleanup](Sources/LumaSweep/DeveloperCleanup.swift), [Storage Timeline](Sources/LumaSweep/StorageTimeline.swift), [Mac Health](Sources/LumaSweep/MacVitals.swift), [Smart Archive](Sources/LumaSweep/SmartArchive.swift) and [App Uninstaller](Sources/LumaSweep/AppRemoval.swift) provide separate scanning and validation logic. |
| Read-only storage map | [StorageMap](Sources/LumaSweep/StorageMap.swift) walks directories using file descriptors and stores compact child ranges. [SpaceLens](Sources/LumaSweep/SpaceLens.swift) renders one page at a time. [LensInteraction](Sources/LumaSweep/LensInteraction.swift) handles hit testing and history. [Treemap](Sources/LumaSweep/Treemap.swift) partitions the current page by size. |
| Experience | [HomeStart](Sources/LumaSweep/HomeStart.swift) and [Dashboard](Sources/LumaSweep/Dashboard.swift) present disk usage and [scan comparisons](Sources/LumaSweep/ScanComparison.swift). [Feedback](Sources/LumaSweep/Feedback.swift) generates and plays short UI effects. |
| Discovery | [Scanner](Sources/LumaSweep/Scanner.swift), [Inventory](Sources/LumaSweep/Inventory.swift) and [Matching](Sources/LumaSweep/Matching.swift) produce reports. [Catalog](Sources/LumaSweep/Catalog.swift) indexes them for browsing and filtering. |
| Change control | [Policy](Sources/LumaSweep/Policy.swift) defines eligibility. [Cleanup](Sources/LumaSweep/Cleanup.swift) validates the confirmed plan and uses an injectable Trash service. |
| Responsiveness | [Store](Sources/LumaSweep/Store.swift) coordinates cancellation and results. Search and scanning run away from the UI. Hover reuses packed geometry and updates only the affected highlights and details. |

Dependencies are Apple frameworks and system libraries, including SQLite, SwiftUI, AppKit, Foundation, Darwin, CoreGraphics, CryptoKit, ImageIO and ServiceManagement. Tests use XCTest. There are no third-party packages or API keys.

## Test and reproduce the gallery

[Tests](Tests/LumaSweepTests) use temporary homes, generated pictures, simulated login services and stand-in Trash destinations. No test needs your personal files. Run the optional heavier workloads and render the native views from a logged-in Mac desktop.

~~~sh
LUMA_BENCH_UI=1 LUMA_BENCH_SCAN=1 xcrun swift test -c release
LUMA_LARGE_COMPARISON=1 xcrun swift test -c release --filter MapDirectoryReaderTests.testChangeBeyondFormerCombinedMapLimit
LUMA_BENCH_MEMORY=1 xcrun swift test -c release --filter MemoryChecks.testRepeatedLargeScans
LUMA_GALLERY_DIR="$PWD/.build/gallery" xcrun swift test -c release --filter GalleryTests
~~~

Run the memory check in its own test process. It builds three successive reports with 180,000 paths and 50,000 selectable files each, keeps the previous report available until replacement, and then clears the results. Compare live allocations (`liveHeap`), process memory (`footprint`) and peak resident memory (`peakRSS`) in bytes between builds on the same Mac. Peak memory covers the entire test process and never decreases during a run.

Across three fresh test processes for 4.2.0 on the same Mac, the median peak resident memory was 177.3 MB. The median live heap after clearing results was 1.1 MB. These figures describe the synthetic workload. Interactive memory use varies with the open view and files.

The separate large comparison test builds two maps with 8,208,200 combined entries. It checks for a single changed file in the final folder and verifies the traversal count.

The UI benchmark measures hosted SwiftUI layout and display work. It does not measure GPU frame delivery. When reporting a bug, include your macOS version, architecture and reproduction steps. Redact private paths and screenshots.
