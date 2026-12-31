# LumaSweep user guide

[Back to the project](../README.md)

## Installing updates

If you use an earlier version, download the [4.2.0 installer](https://github.com/WahabAfridi789/LumaSweep/releases/download/v4.2.0/LumaSweep-4.2.0-arm64.dmg). Quit the old copy first. If it is stuck at launch and no file operation is in progress, press **Option-Command-Escape**, select **LumaSweep** and choose **Force Quit**. Unsaved scan results will be lost.

Drag LumaSweep to Applications, choose **Replace**, eject the disk and open the copy in Applications. Check **LumaSweep → About LumaSweep** for version 4.2.0. You can keep your saved settings and exclusions. See [installation help](../README.md#install) for the macOS first-launch prompt.

In 4.1.0 and later, open **LumaSweep → Check for Updates…** or **Settings → General → Open Updates**. Daily checks are off by default. When enabled, they check a stable GitHub release on launch or activation at most once a day. You can always check manually. Notes come from GitHub. Only an explicit download fetches a disk image and its signature. A missing or invalid signature blocks in-app installation. The embedded release key authenticates the version, filename, byte count and SHA-256 digest. This is independent of Apple notarization.

## Cleanup Assistant

Click **Make Room** in Smart Care or press **Shift-Command-M**. Enter the amount to recover in GB. You can also start with the gap from **Settings → Space planner**. Scan with the current Smart Care options. The plan counts existing selections, then suggests eligible temporary files, caches and logs until the goal is covered or the scan runs out of suggestions. Uncheck a category to skip it, or expand the list to exclude a file. Check any partial-scan warning. For a remaining shortfall, review Downloads, developer projects or personal files separately.

**Review selection** opens the standard confirmation with existing selections included. Cancel to make changes. Only a confirmed move sends files to Trash. Emptying Trash is your decision and ends recovery through LumaSweep.

## Downloads Organizer

Open **Downloads** or press **Shift-Command-O** and start a scan. This checks up to 5,000 candidates at the top of your local Downloads folder. It skips very recent changes, protects unfinished downloads and keeps a reference for each verified duplicate set. Review old installers, large videos, screenshots, archives and documents one at a time. Confirm a move to a category subfolder, a verified copy to an external drive, or a move to Trash. Existing destinations and partial downloads are protected. A category move stays inside Downloads and can be reversed in Finder.

## Cleanup History and Undo

Use **My Activity → Cleanup History & Undo** or **Shift-Command-Y**. The local history holds up to 50,000 successful moves from this version onward, including original and Trash paths when available. It loads 50 records at a time. Select ready files, choose **Review Restore** and confirm. Recovery requires the original parent, an empty destination and an unchanged ordinary file still accessible in Trash. Use Finder’s **Put Back** for folders, apps and restricted items when available. Emptying Trash, changing a file or removing its parent can make recovery impossible.

Clearing history removes records from the app and leaves Trash alone. Clearing a scan does not clear this history. Keep independent backups.

## Settings in the main window

Click the gear or press **Command-comma**. **Command-F** focuses search. Try “RAM”, “volume” or “duplicates”. Select a section to clear the search, or press **Escape** to clear it and **Escape** again to return. A sidebar shortcut goes straight to the chosen page.

- **General** opens Storage Timeline and controls login, the menu bar monitor, animations, effects, volume and navigation clicks. Changes to login require confirmation.
- **Scan & map** sets scan depth and Space Lens layout. **Remember scan options** saves depth, comparison preferences and size and age thresholds on this Mac. Switch it off to forget those defaults for the next launch. Select wider mapping and your personal folder separately each session.
- **My Clutter** lets you choose a folder, adjust file thresholds and turn local comparisons on or off. Changing scan options asks for confirmation when a scan or map would be cleared. Cancel to preserve the results and selection.
- **Performance** sets a 2, 5 or 10 second update interval and the sort order for running apps. The app remembers the last sort order you use.
- **Privacy & exclusions** shows how many paths are saved or temporary. Manage these in My Tools. **Clear scan data** releases the current results from memory after confirmation.

### Memory during scans

A rescan keeps the previous results available until the new scan completes, so you can cancel without losing your review. Memory can rise temporarily while both sets of results are present. LumaSweep releases replaced results in the background and drops cached image previews when macOS signals memory pressure. Scrolling back to a photo may briefly regenerate its preview.

When you finish reviewing, use **Settings → Privacy & exclusions → Clear scan data** to release the current results. This leaves your files and saved preferences intact.

## Developer Cleanup

Use **Developer** in the sidebar or **Shift-Command-D**. Choose a local workspace under your home folder, such as `~/dev`. The app finds projects recursively. It never runs an install or build script and never follows links into another project.

1. Stop development servers, builds and package managers. Choose **Scan a Workspace**. A folder modified in the last two minutes stays protected until you rescan.
2. Filter by project path or technology. Search for `node_modules` or `.next` to narrow the list. **Select All Eligible** adds the currently visible eligible rows. Clear earlier selections first if you only want one subset.
3. Choose **Review Selection**. It shows the entire plan, including earlier selections hidden by a filter. Read each path and rebuild hint. Check for patches, manually copied assets and files unavailable elsewhere.
4. Acknowledge that you stopped builds and inspected local edits, then confirm **Move to Trash**. Each folder is checked again. Review the receipt for skipped items. Stopping leaves completed moves in Trash.
5. Reinstall dependencies with the project's package manager before starting a build. Rebuilding can require network access, a private registry or the original toolchain. To undo, restore from Finder before regenerating a folder of the same name.

| Project | Recognized output |
| --- | --- |
| npm, Yarn, pnpm, Bun, React | `node_modules` with a project manifest, local lockfile and installation evidence |
| Next.js, Nuxt, SvelteKit | `.next`, `.nuxt`, `.svelte-kit` with build evidence |
| Angular, Vite, Astro, Turbo, Parcel | Recognized caches in `.angular`, `.vite`, `.astro`, `.turbo`, `.parcel-cache` |
| Python | `__pycache__` with matching source, pytest, mypy and Ruff caches |
| Rust, Swift | Cargo `target` and eligible SwiftPM `.build` outputs |
| Java, Kotlin, Android | Recognized Maven `target` and Gradle `build` directories |
| Dart, Flutter, .NET | Generated `.dart_tool` and `obj` metadata |

Folder names alone cannot identify all generated data. Unverified folders, ambiguous web builds, `dist`, virtual environments, Composer `vendor`, CocoaPods and folders containing protected files may be locked or skipped. A workspace package that inherits a lockfile can stay protected. File checks cannot detect every manual edit or a running process with no recent writes. Do not select modified dependencies, synced workspaces or the only copy of a file.

**Shared Storage** measures accessible default locations for package managers, Xcode, simulators and Docker Desktop. These totals include data you may need. Manage shared state with the owning tool. The app never prunes Docker volumes or removes simulator devices.

## Storage Timeline

Choose **Timeline** from the tool strip or press **Shift-Command-T** and choose **Start Storage Timeline**. Measurements run hourly while LumaSweep runs. **Track Folder** adds up to four local home subfolders. **Measure Now** takes another reading. Select a point on the chart to inspect it. An unavailable reading means an access, time or size limit was reached. It never counts as zero.

Use **Options** to retain 1, 7 or 30 days of local readings, up to 900 measurements. Shortening retention immediately drops older points. Folder paths, identities and totals are stored locally. Forget a folder to remove its readings. **Stop and Clear History** removes saved paths and readings. Clearing Smart Care results has no effect on this history.

Optional notifications are limited to one per day when free space falls below 10 GB or a tracked folder grows by at least 2 GB since the previous reading. They omit folder names. A forecast requires multiple readings over at least 12 hours and a downward trend. A folder marked as refilling shrank and then grew again. Neither the chart nor the forecast identifies which app caused the change.

### Storage Guardian

In Timeline enable **Monitor storage sources** to include Downloads, Chrome cache, Homebrew cache, npm cache and Xcode DerivedData. Guardian reuses the hourly measurement while the app runs. It records completed totals, skips inaccessible or incomplete readings and highlights growth of at least 2 GB over the last 24 hours. Use **Options → Storage notifications** for optional alerts. Follow a source into Finder to investigate. Monitoring never moves files.

## Mac Health and the menu bar

Press **Shift-Command-H** to check storage, memory pressure, CPU use and available battery information. Suggestions link to the corresponding inspection tools. A process can be busy without being faulty. Use Performance to confirm a pattern before closing an app.

Enable the **Menu bar monitor** here or in **Settings → General**. Open the speedometer for current readings and shortcuts. Network rates use the change in Wi-Fi and Ethernet counters between samples. Missing readings, newly connected interfaces and counter resets can display a dash. Readings are estimates. One busy core can account for 100% in an individual app.

## Smart Archive

Press **Shift-Command-A** and choose one ordinary local file, or use a suggestion after a My Clutter scan. Choose a folder on a local external drive with a volume identifier. The app stages the copy, checks its contents using SHA-256 and refuses to overwrite an existing file. Files with resource forks, cloud placeholders, links, protected locations and executables are outside this workflow.

After a verified copy, you can separately approve moving the original to Trash. The app rechecks both files first. Keep backups and leave the drive connected. Search the local catalogue to restore a verified copy to its original, still-existing parent folder. An existing destination blocks the restore. Forgetting a record removes the saved paths and verification data from LumaSweep without touching either file.

## App Uninstaller

Press **Shift-Command-U** and select a standalone third-party app directly inside Applications or your home Applications folder. Inspect its size and possible matches for its exact bundle ID. Save your work and quit it first. Only eligible app bundles owned by your account can move to Trash. Shared installations and system apps stay protected. Before uninstalling, select any eligible old cache or log files and review that separate action. The app must be uniquely identified and closed. Clearing those files leaves the app installed. Uninstalling the bundle by itself leaves related data in place. Preferences, support data, containers and startup items are protected.

**Find Leftovers** lists possible locations without a matching registered app. Helpers or external apps could still need them. This list is for inspection only. An app with its own uninstaller may require that tool to remove system components.

After a successful tool move or restore, rescan to refresh Smart Care and Space Lens results. Saved exclusions and the Timeline remain in place.

## Plan space for a project

Open **Plan space** in Smart Care or **Settings → Space planner**. Enter the size in decimal GB, including any temporary installation space. Choose the reserve you want to keep free. The reserve is saved locally. The project size lasts until you clear it or quit.

For example, a 140 GB project and a 10 GB reserve need 150 GB. If the home volume has 148 GB free, you need 2 GB more. After a scan, open a suggested category to review it. The selection bar estimates the gap as you choose files. The planner uses the smaller of logical and allocated file size for each eligible selection. Category estimates already include selected files. Shared storage and changes since the scan can reduce the actual gain.

LumaSweep never empties Trash. Review its contents yourself before emptying it. Use **Refresh** to check the measured space again. Installation requirements and other activity on the disk can change the result.

## First scan

1. On **Smart Care**, choose **Quick** for routine checks or **Deep** for additional system and developer inventory. Deep is the default. Use Command-comma to check scan options. No personal folder is selected. You can disable deep scanning, comparisons, motion or sounds. Sound, volume, navigation clicks, motion, chosen map layout and explicitly saved exclusions persist locally. By default, scan options, temporary exclusions, comparisons and activity last for this session.
2. Use **My Clutter → Choose Folder** to include a local folder such as Downloads. You can pick size and inactivity thresholds before the scan. Personal comparisons read contents locally. The default comparison threshold is strictly over 100 decimal KB. Use 0 bytes to include smaller nonempty files or disable comparisons for metadata-only personal discovery.
3. Start a general scan from Smart Care. Turn on the wider map only if you want extra local metadata coverage. It can take several minutes and prompt for folder access. It requires deep scanning. The default map uses folders already inspected.
4. Click **Scan** or press Command-R. The general scan is shared across modules. A folder chosen in Space Lens has its own read-only scan. **Stop** preserves previous results when canceling a rescan. A successful general scan clears selection. **Start Over** confirms before clearing results. Changing scope or thresholds also clears the prior scan and selection.
5. Choose a result tile or use Command-1 through Command-8 for the original eight sections. Hover over a cleanup row on the dashboard to see its share. Click to inspect the files. **Cleanup → System Junk** shows cache and log categories. Use the folder menu to narrow routine matches or search paths. **Xcode Junk** separates protected totals from eligible artifacts. **Applications** checks preferences and possibly orphaned support data. **Performance** opens memory and CPU readings. Select **Login Items** for startup controls.
6. In **My Clutter → Large & Old Files**, use **All matches** to filter by filename extension. Use Command-F to search and Escape to clear the field. Age means last modified. For comparisons, open **Duplicates** or **Similar Images**, select a group and click individual thumbnails. Use Finder to inspect originals. The first reference in each group stays locked. A duplicate group is verified by file data. A visual group is a suggestion and can be wrong. All personal files require individual selection.
7. Open **Space Lens** to explore the indexed locations. Hover connects rows with bubbles or tiles. Choose **Treemap** to divide the current page in proportion to measured bytes. Zero-byte, unavailable and previously counted entries stay in the list. Both layouts use the full folder as the percentage denominator when available. Click a folder to descend, use the arrows to retrace steps and the house to return to the roots. Search filters the current level. The list and bubble view show the same 14 entries per page, largest first. More and Previous page through the rest. Right-click for actions. Back and Forward (Command-[ and Command-]) restore your page and search. The ellipsis menu jumps to an enclosing folder. Bubble area tracks size with a minimum click target for tiny entries. Full maps are sorted by allocation. The cleanup overview shows logical sizes only. Only existing cleanup candidates on the general scan map can be checked. The separate folder map has no cleanup actions.
8. Click a file path to expand it. Use **…** for Finder, copy and exclusions. **My Tools** manages temporary and saved exclusions. **Always Exclude This Path** writes one exact path to local preferences. It also applies to a future file at that path. It does not exclude a folder recursively or grant access. **Session only** removes the saved setting. **Allow** restores a result without selecting it. Maps and comparisons can still read excluded files. An excluded reference can appear as locked context without a thumbnail. **My Activity** shows recent operations and the last cleanup receipt.
9. Quit affected applications and stop builds. Review the selected paths, all views included, and the estimate under **Review Selection**. Click Cancel to revise it. Confirm the additional checkbox for personal files. Only **Move to Trash** starts a move. You may stop between moves. Already completed moves remain in Trash.
10. Inspect the receipt for failures. Restore via Finder’s Trash → Put Back where available, or drag items back to their recorded locations. Handle conflicting names carefully. Re-scan after restoring. The app never empties Trash and offers no permanent-delete fallback.

## Space Detective

In **Smart Care**, open **Space Detective** or press **Shift-Command-G**. You can also choose **Investigate** on Storage Timeline.

1. Choose **Scan Home Folder**. Space Detective reuses the read-only Space Lens map. The scan measures names and storage metadata in your home, including hidden folders and accessible Library data. If you already mapped another folder, you can cancel before replacing it. A stopped scan keeps the old map.
2. Select a location for guidance and up to four large items. **Explore in Space Lens** opens the folder in the same map. Use the magnifying glass to reveal an item in Finder. Space Detective never selects or moves files. A large folder may contain valuable data.
3. Optionally choose **Save Baseline**. LumaSweep keeps one date, a home folder identifier, available disk space and totals for eligible standard folders in your local preferences. **Replace Baseline** updates this reading. **Forget** removes it. Clearing session data leaves this reading in place. No individual filenames, custom folder paths or file contents are saved in the baseline.
4. After a download, export or build, choose **Rescan & Compare**. **Size** ranks current allocations. **Growth** ranks comparable locations by signed change, with bars showing the magnitude. The comparison uses the saved baseline when compatible, otherwise the previous Home scan. The date above the list identifies the reference. The volume’s free space also reflects other users, snapshots and system activity.
5. Open **File changes since last scan** for the detailed comparison. This always uses the two latest maps in the current session, even if you saved an older baseline. A new general cleanup scan, closing the map, clearing session data or quitting discards these file details.

The list includes recognized standard folders and up to 20 other large locations across Home and Library. The Library parent is omitted to avoid counting its children twice. A partial map shows a lower bound. Growth requires readings for the same standard location in both scans. Missing or incomplete folders and folders containing hard links are excluded from growth. Totals are measured allocations, and can differ from both macOS storage categories and recoverable space.

## See which folder grew

Choose **Space Lens** and scan your home or a specific folder before a large download, export or build. Choose **Rescan & Compare** afterward. A plain **Rescan** only prepares the top-level comparison.

- **Nested files** compares file allocations by path, even if parent folder sizes stayed the same. Search by filename or parent path. Filter for new, larger, smaller or previously seen paths. A rename or move may appear as two changes.
- **Top level** compares direct entries of the mapped root, even when you opened a subfolder in the map. The overview counts every comparable direct change and keeps the 10,000 largest changes for review.
- The magnifying glass reveals a present item in Finder. **Back to Map** returns to Space Lens. Choose **What changed?** to revisit the comparison.

File totals cover measured changes before filtering. Only the largest 1,000 changes are retained for search and review. Zero-byte differences, links, special files and cloud placeholders are excluded. Incomplete listings suppress claims about absent paths. Accessible subfolders can still be compared. The comparison walks both maps without an entry-count, depth or path-length cutoff. The count above the results includes entries examined in both maps, including unchanged items. Links, incomplete listings, replaced folders and changes in file type can still leave gaps. A partial comparison reports these limits. Folder maps run on one worker at user-initiated priority. The worker counts its own CPU time and adjusts short pauses for time already spent waiting on macOS. This leaves CPU time for other apps while keeping progress and Stop available.

## Investigate a slow Mac

1. Open **Performance** with **Command-3**, even before a scan. **Normal** pressure means there’s no need to clear RAM. If pressure is elevated or critical, save work and try closing unused tabs. If a reading is unavailable, check the Memory tab in Activity Monitor.
2. Choose **Set baseline** before opening a large project or joining a video call. Keep Performance open and switch to the task. After several seconds, return and click **Change**. Growth alone does not establish a memory leak. A dash indicates a missing comparison, such as an app that just relaunched.
3. Click **CPU** to find apps busy during the latest interval. The top chart shows total use across all cores, with up to 60 readings. App CPU counts one core as 100%, so a multithreaded app can go higher. Sort by **Memory** to see the largest footprints. Use **Command-F** to find an app or **Pause** to hold the readings.
4. Choose **Switch** to inspect an app and save your work. **Quit…** asks for confirmation before sending a normal quit request. Check the app for any save prompt. A request can fail or be canceled. LumaSweep never force-quits, bulk-closes, purges RAM or reports an app’s footprint as guaranteed savings. System apps and LumaSweep have no quit action.
5. After a scan or folder map, **Clear scan data…** lets you discard LumaSweep’s results, scan comparisons, selections, map and cached previews from memory. macOS decides when to reuse that memory. The files, chosen scan folder, exclusions and cleanup receipt stay intact.

The Mac reads process counters locally about every two seconds by default while the view is open. The app list covers regular Mac apps and up to 512 readable direct helpers per app whose executables are inside its bundle. Services, indirect helpers, short-lived processes and restricted apps may be omitted. CPU comparisons require two readings of the same process. App footprints can include compressed data and differ from Activity Monitor. Compressed RAM is the space used by the compressor. Swap is disk space in use by the memory system. Hover over swap for its change since the baseline. Switch away from Performance in the sidebar to stop sampling and discard the history. No app list or performance history is saved to disk.

## Comparing scans

Select **Compare scans** after a general scan. The app retains up to eight summaries in memory and compares the two newest scans. Changing settings that affect the scan, changing exclusions or starting over clears the baseline. Folder maps and stopped scans never become comparison points. Partial results are flagged, and a new scan is required after a cleanup to reflect its effects. This graph measures eligible logical file sizes. Check free space separately.

## Motion and audio

Use Settings to test and adjust the effect volume. Optional clicks accompany page navigation. The sidebar speaker mutes effects. The app honors macOS Reduce Motion as well as its animation switch. It never changes the Mac’s system volume.

## Reading the results

Smart Care and Cleanup show the logical bytes of eligible results you can review, including eligible old generated files. The count and estimate omit exclusions, protected folders, archives, backups, personal files and results outside the review limit. The scan readout tracks discovered caches and logs before exclusions and limits are applied. It can differ from the final total. The partial-scan sheet lists omitted routine bytes when the largest-results limit is reached.

The selection bar shows the estimate for only the files you checked, across all modules. Personal files can be part of the selection without being counted as junk. A sparse file can have a large logical size and a very small estimate. Moving to Trash alone does not free space.

## Access, protections and limits

- The app operates as the current user outside the App Sandbox. There is no telemetry. The updater contacts GitHub only for requested checks and downloads or once-daily checks you enable. It requests no Full Disk Access, Accessibility, Automation, admin account, agent or daemon. macOS controls folder access. Declining a prompt can give a partial scan. Review grants in System Settings → Privacy & Security → Files & Folders. Grant only access you intended.
- Ordinary cleanup checks eligible third-party user cache files and recognized logs unchanged for seven days. TMP and TEMP cache files need two days. It skips links, executable and sensitive types, cloud placeholders, packages, hidden names and selected document formats. Caches can include offline data. Check the app and file before moving it.
- Deep scanning inventories shared cache and log locations, Apple-prefixed user cache and log folders, Xcode build and archive roots, MobileSync device backups, app language folders, user preferences, support folders and LaunchAgents. It reads eligible plist contents up to 2 MB. Locked totals are not savings. Xcode aggregate sizes include their separately listed older artifacts.
- Only allowlisted generated files in specific Xcode cache, module or intermediate locations can qualify. They must be at least 30 days old. Recently touched project trees, detected build tools, Xcode and incomplete inspection can block cleanup. Detection is conservative and cannot identify every process or active custom build. Never clean during a build. Source files, packages, simulators, archives and complete project folders are never offered as Xcode cleanup targets.
- Software project detection uses repository, project and build markers. It cannot infer the purpose of every file. Keep active work, rare backup formats and third-party sync folders outside your personal scope. Sync services may propagate a move. The scanner does not access photo-library databases or load remote originals.
- Moving a file requires rechecking its path, owner, device, inode, parent inode, link count, timestamps, mode, size and flags. No-follow file descriptors stay open during the system Trash call. Matched copies require a surviving reference. Exact duplicates are compared again and image similarity is rechecked. Changed files are skipped. The final Trash API uses paths, so validation and moving are not atomic. Avoid concurrently changing folders.
- Estimates use the smaller of logical and allocated bytes per selected file. No space is released simply by moving to Trash. APFS snapshots, open handles, shared blocks, compression and cache regeneration affect eventual recovery. Disk capacity can differ from Finder’s estimate that includes purgeable space.
- The scanner retains 50,000 largest routine and ordinary personal matches, plus separate inventory and comparison results. File comparison checks up to 40,000 eligible files, with up to 6,000 image representatives and a 64 MB per-image decoder limit. It tracks 20,000 stale artifacts per scan and samples issue details. Cleanup traversal stops at 64 levels. A folder may be partially measured. Narrow the scope and rescan to investigate missing items.
- The optional wider map measures home, Applications, shared Library, System Applications, /opt and /usr/local. The lightweight overview from a general scan without wider mapping covers cleanup locations only and limits detail to about 180,000 entries. Use **Home Folder** for the full read-only index. Full maps have no 180,000-entry or 64-level cutoff. They use 32-bit indexes and name offsets. If a map exceeds that storage format, choose a smaller root. Available memory and open directory descriptors also limit extremely large or deep trees.
- Manage other apps through System Settings → General → Login Items & Extensions. Only LumaSweep can be registered directly, when allowed. LaunchAgent files are a partial inventory and do not establish live status. If unavailable, use the system pane to add or remove LumaSweep manually. Unregister it before uninstalling the app.
