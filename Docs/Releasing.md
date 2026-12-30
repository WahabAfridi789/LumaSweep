# Releasing LumaSweep

## Before merging

1. Branch from the latest main. Include a short feature description, limitations and test results in the pull request. Never commit personal file lists, signing keys or real home screenshots.
2. For a release, update both versions in Resources/Info.plist and add the date and changes to [the changelog](../CHANGELOG.md). Keep the three-part version consistent with the release tag.
3. Run the fixture suite and inspect the synthetic gallery on a Mac. Review new cleanup rules with a stand-in Trash service. Check the smallest supported window, Reduce Motion, mute and cancellation.
4. Wait for the macOS workflow on the PR and resolve review findings. Merge the reviewed commit through the PR.

## Creating the archive

Use a fresh checkout at the exact merged commit on the intended Mac architecture. Run as a regular user.

~~~sh
xcrun swift test -c release
bash Scripts/package.sh
~~~

The script checks the version against the changelog, builds the app, signs it locally, extracts the ZIP into a temporary folder, verifies the code signature and architecture, and prints the SHA-256 checksum. It stops if the output already exists. It never publishes or uploads the archive.

## Checking the installer

Package the same verified app in the DMG and ZIP. Include an Applications shortcut and check the version on the installer artwork. Run `hdiutil verify`, compare the app inside the disk image with the extracted ZIP, and verify the signature on a separate copy. Record the SHA-256 digest of each final download with `shasum -a 256`.

For performance releases, run the [memory benchmark](../README.md#test-and-reproduce-the-gallery) separately from UI tests. Report the workload, units and median across fresh processes. Keep launch measurements separate from test-process peaks.

## Signing the update

Use the original release checkout on the maintainer’s Mac. The key is an owner-only file at `.git/lumasweep-updates.ed25519`. Back it up securely outside the checkout before moving or cleaning the repository. Never include it in an archive, a commit or CI. The signing command fails if it is missing or differs from the pinned public key. Creating a different key would prevent installed versions from accepting updates.

~~~sh
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
dmg="dist/LumaSweep-$version-arm64.dmg"
public_key=$(awk -F'"' '/static let pinnedKey =/ {print $2}' Sources/LumaSweep/SoftwareUpdates.swift)
xcrun swift Scripts/SignUpdate.swift sign "$version" "$dmg" "$public_key"
xcrun swift Scripts/SignUpdate.swift verify "$version" "$dmg" "$public_key"
~~~

Attach the resulting 64-byte binary signature with the exact DMG name followed by .sig. Check all three asset digests after publication. The app verifies the Ed25519 signature over the release version, DMG name, length and SHA-256 digest. Release notes are plain text from GitHub. This signature is separate from Apple signing and notarization.

## Publishing

Create a GitHub release with a new tag matching the bundle version, prefixed with v, at the merged commit. Include the PR link, checksum, architecture, minimum OS, installation steps and signing status. Attach both the verified DMG and ZIP. The local build uses an ad-hoc signature and has no Apple notarization. Avoid describing it as notarized or recommending that users disable Gatekeeper.

Verify that the public release, Git tag, checksums and source commit agree. Confirm that both downloads are available before updating the website links. Check the [macOS workflow](https://github.com/WahabAfridi789/LumaSweep/actions/workflows/macos.yml) for the tag. If a shipped build needs to change, publish a new patch version and retain the previous release history.
