# Manual iOS unsigned IPA build

This repository's only iOS workflow is `.github/workflows/ios-wallpaper-build.yml`.
It is deliberately **`workflow_dispatch` only** and is intended for the public
`mowang7426/minis` repository. It does not run for pushes or pull requests,
does not upload a release, and has no signing secrets.

## What the workflow builds

- Standard public GitHub-hosted arm64 runner: `xcode-27` (not a larger or
  self-hosted runner), pinned to `/Applications/Xcode_27.1.app` and the iOS
  27.1 SDK. The app target's existing deployment setting remains iOS 16.0;
  this workflow does not change project settings. The upstream source uses
  iOS 27.0/27.1 APIs behind runtime availability checks, so an older SDK cannot
  compile the entire app even when targeting iOS 16.
- A Release, generic-device (`iphoneos`, arm64) `Minis.app`.
- The native inputs documented by `BUILDING.md`, in order: LAME, LGPL FFmpeg,
  iSH (including its AOT archive; a fresh checkout intentionally gets the
  upstream empty AOT stub when no private `deps/aot/aot_*.S` images are
  present), Alpine aarch64 fakefs rootfs, and iOS rclone XCFramework.
- `Payload/Minis.app`, including `MinisShare.appex`, `AgentWidgetExtension.appex`
  and `MinisFileProvider.appex`, in two variants:
  - `Minis-wallpaper-UNSIGNED-<commit>.ipa`: no embedded signatures.
  - `Minis-wallpaper-TrollStore-<commit>.ipa`: Mach-O files fakesigned with
    `ldid`; the app and each extension carry their declared entitlements,
    including `group.com.openminis.app`.
  Both are uploaded in `Minis-wallpaper-IPA-<commit>`.

The workflow audits the staged device bundle and every embedded extension,
removes any nested ad-hoc signatures/provisioning profiles from the **staged
copy only**, checks arm64 Mach-O files and ZIP structure, and emits
`BUILD-INFO.txt`, `Package.resolved`, licenses and `SHA256SUMS.txt` alongside
the IPA. It never edits source signing settings or installs the app.

## Dispatch inputs

| Input | Default | Meaning |
|---|---:|---|
| `validation_only` | `true` | Fast source-contract and Swift frontend parse only. It skips Homebrew/Go installs, native dependencies, Swift package resolution, Xcode build and IPA packaging. It does not run XCTest. |
| `allow_initial_package_resolution` | `false` | Required for the first full build if no reviewed `Package.resolved` is tracked. Xcode may resolve the network package graph once; the run labels the result **not reproducible** and uploads the lock for review. |
| `rebuild_native` | `false` | Ignore an exact native-output cache and rebuild native dependencies. |

Recommended first full dispatch when no reviewed lock exists:

```text
validation_only=false
allow_initial_package_resolution=true
rebuild_native=false
```

Review the emitted `Package.resolved` and the initial-resolution warning; then
commit the reviewed lock in a separate approved change and run again with
`allow_initial_package_resolution=false`. A cache hit is exact: there is no
prefix/fallback restore. Its key includes the runner image/arch, Xcode and SDK,
host tool versions, repository native tree, recursive submodule commits, and
the build helper hash.

## Signing and use limitations

The generic artifact remains unsigned. The second IPA is **TrollStore-only**:
all Mach-O files are fake-signed with Homebrew `ldid`; the main app and each of
its three extensions receive the corresponding source `.entitlements`, and the
packager verifies that each signed entitlement contains
`group.com.openminis.app`. Install that variant through TrollStore, not Apple
Settings, Xcode, App Store, or TestFlight. This is not an Apple Developer ID
signature or a distribution-ready package. It has not been installed or runtime
tested by CI. If the App Group is nevertheless unavailable, startup falls back
to app-private Application Support so the app does not crash; extension/File
Provider sharing is then unavailable. No certificates, Apple credentials,
provider keys, OAuth values, or GitHub secrets are needed by this workflow.

The first native build is expected to take roughly 30–60 minutes (and can be
longer on a shared standard runner). Later full builds can restore the native
cache, but Swift package/network work can still take time. A cache or build
success is never asserted here without checking the expected files.

## Source and dependency reproducibility notes

- The checkout uses recursive submodules and the exact selected commit; the
  helper refuses an uninitialized/mismatched submodule state.
- FFmpeg 6.1.2 and Alpine 3.21.0 aarch64 downloads are SHA-256 checked before
  use. FFmpeg remains on the upstream LGPL configuration; the helper fails if
  LAME/MP3 or Metal-backed filter prerequisites were silently omitted.
- Go is fixed to 1.25.5 for `deps/rclone-mobile`; Meson is fixed to 1.9.2 with
  a hash-checked wheel. Native outputs are cached only after verification.
- AOJIT assembly images are intentionally not fetched from private/untracked
  storage. Therefore this public build has the normal empty AOT archive unless
  the selected checkout contains images; this is reported honestly in
  `BUILD-INFO.txt`.
- Source-contract checks cover the wallpaper store, settings mount, chat
  renderer, navigation/composer surfaces, synchronized Xcode source group and
  feature tests. Swift files are frontend-parsed on macOS. XCTest is included
  in the source/syntax checks but is not executed by this pipeline.

The workflow is manual by design so a parent/maintainer chooses the exact
commit and explicitly decides whether the one-time package resolution is
acceptable. The uploaded build log is intended for diagnosis and excludes
credentials; review third-party package/network provenance before distributing
anything further.
