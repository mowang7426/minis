#!/usr/bin/env bash
# CI-only mutating phases; `static` also works on Linux. No signing/export/install.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }
PHASE="${1:-}"
LOCK="src/ios/Minis.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

static_checks() {
  python3 - <<'PY'
from pathlib import Path
import re
root = Path('.')
wall = root / 'src/ios/Views/Chat/AIChatView/Wallpaper'
checks = {
    wall / 'ChatWallpaperStore.swift': ['ChatWallpaperStore', 'original.image', 'restoreDefault', 'clampedOpacity'],
    wall / 'ChatWallpaperBackground.swift': ['ChatWallpaperBackground', 'wallpaper.opacity'],
    wall / 'ChatWallpaperSettingsSection.swift': ['PhotosPicker', 'Slider', 'restoreDefault'],
    root / 'src/ios/Views/Settings/AppearanceSettingsView.swift': ['ChatWallpaperSettingsSection()'],
    root / 'src/ios/Views/Chat/AIChatView/AIChatView.swift': ['ChatWallpaperBackground()', 'usesChatWallpaper: true'],
    root / 'src/ios/Views/Chat/AIChatView/Composer/ComposerSurface.swift': ['wallpaper.transparentComposer'],
    root / 'src/ios/Views/Chat/AIChatView/Toolbar/NavBarModifiers.swift': ['usesChatWallpaper', 'transparentHeader'],
    root / 'src/ios/MinisTests/ChatWallpaperTests.swift': ['testOriginalBytesAndPreferencesSurviveRelaunch', 'testCorruptReplacementPreservesPreviousOriginal', 'testLateDecodedResultCannotUndoRestore', 'testThumbnailIsBoundedAndAppliesEXIFOrientation'],
}
for path, tokens in checks.items():
    text = path.read_text()
    for token in tokens:
        assert token in text, f'{path}: missing integration contract {token}'
project = (root / 'src/ios/Minis.xcodeproj/project.pbxproj').read_text()
assert re.search(r'/\* AIChatView \*/ = \{isa = PBXFileSystemSynchronizedRootGroup;[^\n]*path = AIChatView;', project), 'Wallpaper must belong to the synchronized app source group'
for name in ('MinisShare.appex', 'AgentWidgetExtension.appex', 'MinisFileProvider.appex'):
    assert name + ' in Embed Foundation Extensions' in project, name
print('PASS: wallpaper source/integration contracts (static only; not XCTest or UI execution)')
PY
  if [[ -f scripts/tests/test_chat_wallpaper_contract.py ]]; then
    python3 scripts/tests/test_chat_wallpaper_contract.py
  fi
  if [[ -f scripts/tests/test_chat_navigation_actions_contract.py ]]; then
    python3 scripts/tests/test_chat_navigation_actions_contract.py
  fi
}

if [[ "$PHASE" == static ]]; then static_checks; exit 0; fi
[[ "$PHASE" =~ ^(prepare|syntax|cache-key|native|verify-native|app)$ ]] || fail 'Usage: build-ios-unsigned.sh {prepare|static|syntax|cache-key|native|verify-native|app}'
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail 'Requires the standard xcode-27 arm64 runner'
[[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_REPOSITORY:-}" == mowang7426/minis ]] || fail 'Mutating phases are restricted to mowang7426/minis Actions'
[[ "$(git rev-parse --show-toplevel)" == "$ROOT" ]] || fail 'Not the repository root'
python3 - <<'PY'
import os
from pathlib import Path
root = Path.cwd().resolve()
assert Path(os.environ['GITHUB_WORKSPACE']).resolve() == root, 'Unexpected workspace'
tmp = Path(os.environ['RUNNER_TEMP']).resolve()
assert tmp.is_absolute() and tmp != Path('/') and not tmp.is_relative_to(root) and not root.is_relative_to(tmp), 'Unsafe RUNNER_TEMP'
assert not (tmp / 'minis-ios-unsigned').is_symlink(), 'Output path is a symlink'
PY
WORK="$RUNNER_TEMP/minis-ios-unsigned"
LOG="$WORK/logs"
DIST="$WORK/dist"
export ANTHROPIC_OAUTH_IDENTIFIER_PROMPT=''
export GO_TAGS='ts_omit_logtail,ts_omit_portmapper'
runlog() { local name="$1"; shift; "$@" 2>&1 | tee "$LOG/$name.log"; }

verify_native() {
  local name
  for name in libish.a libish_emu.a libfakefs.a libish_aot.a; do
    [[ -s "deps/libs/$name" ]] || fail "Missing $name"
    [[ "$(xcrun lipo -archs "deps/libs/$name")" == arm64 ]] || fail "Wrong architecture: $name"
  done
  for name in FFmpeg libavcodec libavformat libavutil libavfilter libswresample libswscale Rclone; do
    [[ -s "deps/frameworks/$name.xcframework/Info.plist" ]] || fail "Missing $name.xcframework"
    plutil -lint "deps/frameworks/$name.xcframework/Info.plist"
  done
  [[ -s deps/include/ish/ish.h && -s deps/resources/libvdso.so.elf ]] || fail 'Missing iSH headers/VDSO'
  [[ -d deps/resources/RootfsPatch.bundle ]] || fail 'Missing iSH RootfsPatch.bundle'
  [[ -s deps/resources/alpine-rootfs.zip ]] || fail 'Missing Alpine rootfs'
  unzip -tq deps/resources/alpine-rootfs.zip
}

case "$PHASE" in
prepare)
  [[ ! -e "$WORK" ]] || fail 'Refusing a reused build directory'
  mkdir -p "$LOG" "$DIST"
  [[ -d "$DEVELOPER_DIR" ]] || fail 'Xcode 27.1 is not installed; do not silently select a newer SDK'
  [[ "$(xcodebuild -version | head -n 1)" == 'Xcode 27.1' ]] || fail 'Expected Xcode 27.1'
  [[ "$(xcrun --sdk iphoneos --show-sdk-version)" == '27.1' ]] || fail 'Expected iOS SDK 27.1'
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || fail 'Tracked checkout is not clean'
  git submodule status --recursive > "$LOG/submodules.txt"
  python3 - "$LOG/submodules.txt" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
assert lines, 'No recursive submodule entries were reported'
for line in lines:
    match = re.fullmatch(r'([ +-U])([0-9a-f]{40}) (.+)', line)
    assert match, f'Unrecognized submodule status: {line!r}'
    state, _, path = match.groups()
    if state == '-':
        # ish-arm64 intentionally excludes its Linux kernel submodule from CI.
        assert path == 'deps/ish/deps/linux', f'Unexpected uninitialized submodule: {path}'
    else:
        assert state == ' ', f'Uninitialized/mismatched submodule: {path} ({state})'
PY
  [[ ! -e src/ios/Configs/ProviderCustomization.xcconfig ]] || fail 'Do not use a private customization file in public CI'
  cp src/ios/Configs/ProviderCustomization.xcconfig.example src/ios/Configs/ProviderCustomization.xcconfig
  if [[ "${VALIDATION_ONLY:-false}" != true ]] && ! git ls-files --error-unmatch "$LOCK" >/dev/null 2>&1; then
    [[ "${ALLOW_INITIAL_PACKAGE_RESOLUTION:-false}" == true ]] || fail 'Package.resolved is untracked/missing. Commit a reviewed lock, or explicitly opt in to initial resolution.'
    echo 'WARNING: INITIAL UNLOCKED SPM RESOLUTION; this is NOT a reproducible dependency set.' | tee "$LOG/package-resolution-warning.txt"
  fi
  xcodebuild -version > "$LOG/xcode.txt"
  xcrun swiftc --version >> "$LOG/xcode.txt"
  xcrun --sdk iphoneos --show-sdk-version >> "$LOG/xcode.txt"
  df -h "$ROOT" > "$LOG/disk.txt"
  ;;
syntax)
  plutil -lint src/ios/Minis.xcodeproj/project.pbxproj
  files=(src/ios/Views/Chat/AIChatView/Wallpaper/*.swift
    src/ios/Views/Chat/AIChatView/AIChatView.swift
    src/ios/Views/Chat/AIChatView/Composer/ComposerSurface.swift
    src/ios/Views/Chat/AIChatView/Toolbar/NavBarModifiers.swift
    src/ios/Views/Settings/AppearanceSettingsView.swift
    src/ios/Providers/Voice/EdgeTTSVoiceProvider.swift
    src/ios/Providers/Voice/EdgeTTSVoiceCatalog.swift
    src/ios/MinisTests/ChatWallpaperTests.swift)
  runlog swift-syntax xcrun swiftc -frontend -parse -target arm64-apple-ios16.0 -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" "${files[@]}"
  ;;
cache-key)
  {
    printf 'cache-v1\n%s\n%s\n' "${ImageOS:-macos26}" "${ImageVersion:-unknown}"
    uname -sm
    xcodebuild -version
    xcrun --sdk iphoneos --show-sdk-version
    xcrun clang --version
    go version
    meson --version
    python3 --version
    brew list --versions ninja llvm lld libarchive pkg-config ldid
    # Tree IDs include every vendored source, patch, script, go.sum and gitlink.
    git rev-parse HEAD:deps
    git hash-object scripts/build-ios-unsigned.sh
    git submodule status --recursive
  } > "$LOG/native-inputs.txt"
  key="ios-native-v1-$(shasum -a 256 "$LOG/native-inputs.txt" | cut -d ' ' -f1)"
  printf 'key=%s\n' "$key" >> "$GITHUB_OUTPUT"
  ;;
native)
  # Upstream silently omits Metal and MP3 when their prerequisites are absent.
  if ! xcrun --sdk iphoneos metal --version > "$LOG/metal.txt" 2>&1; then
    runlog metal-download xcodebuild -downloadComponent MetalToolchain
    xcrun --sdk iphoneos metal --version >> "$LOG/metal.txt" 2>&1
  fi
  mkdir -p deps/.cache
  runlog ffmpeg-download curl --fail --location --retry 3 --connect-timeout 30 --max-time 600 https://ffmpeg.org/releases/ffmpeg-6.1.2.tar.xz -o "$WORK/ffmpeg-6.1.2.tar.xz"
  echo '3b624649725ecdc565c903ca6643d41f33bd49239922e45c9b1442c63dca4e38'"  $WORK/ffmpeg-6.1.2.tar.xz" | shasum -a 256 -c -
  [[ ! -e deps/ffmpeg-6.1.2 ]] || fail 'Refusing an unverified FFmpeg source tree'
  tar -xJf "$WORK/ffmpeg-6.1.2.tar.xz" -C deps
  runlog alpine-download curl --fail --location --retry 3 --connect-timeout 30 --max-time 300 https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.0-aarch64.tar.gz -o deps/.cache/alpine-minirootfs-3.21.0-aarch64.tar.gz
  echo 'f31202c4070c4ef7de9e157e1bd01cb4da3a2150035d74ea5372c5e86f1efac1  deps/.cache/alpine-minirootfs-3.21.0-aarch64.tar.gz' | shasum -a 256 -c -
  runlog lame bash deps/build_lame.sh
  [[ -s deps/lame-build/lib/libmp3lame.a ]] || fail 'LAME missing; FFmpeg would omit MP3'
  runlog ffmpeg bash deps/build_ffmpeg.sh
  python3 - <<'PY'
from pathlib import Path
config = (Path('deps/ffmpeg-6.1.2/config.h').read_text()
          + Path('deps/ffmpeg-6.1.2/config_components.h').read_text())
for define in ('CONFIG_LIBMP3LAME_ENCODER', 'CONFIG_YADIF_VIDEOTOOLBOX_FILTER'):
    assert f'#define {define} 1' in config, f'FFmpeg silently omitted {define}'
for define in ('CONFIG_GPL', 'CONFIG_NONFREE'):
    assert f'#define {define} 0' in config, f'Unexpected FFmpeg license mode: {define}'
PY
  runlog ish bash deps/build_ish.sh release
  # build_ish.sh calls build_aot.sh: fresh clones get an intentional empty stub.
  runlog alpine-rootfs bash deps/prepare_alpine_rootfs.sh 3.21
  runlog rclone bash deps/build_rclone_ios.sh
  verify_native
  ;;
verify-native)
  verify_native
  ;;
app)
  verify_native
  common=(-project src/ios/Minis.xcodeproj -scheme Minis -configuration Release
    -sdk iphoneos -destination 'generic/platform=iOS'
    -clonedSourcePackagesDirPath "$WORK/SourcePackages")
  frozen=()
  if [[ -f "$LOCK" ]]; then
    cp "$LOCK" "$LOG/Package.before.resolved"
    frozen=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
  else
    [[ "${ALLOW_INITIAL_PACKAGE_RESOLUTION:-false}" == true ]] || fail 'No reviewed Swift package lock'
  fi
  runlog resolve-packages xcodebuild -resolvePackageDependencies "${common[@]}" ${frozen[@]+"${frozen[@]}"}
  [[ -s "$LOCK" ]] || fail 'Xcode did not produce Package.resolved'
  if [[ -f "$LOG/Package.before.resolved" ]]; then
    cmp -s "$LOCK" "$LOG/Package.before.resolved" || fail 'SPM changed the reviewed package lock'
  fi
  cp "$LOCK" "$LOG/Package.resolved"
  runlog xcodebuild xcodebuild "${common[@]}" -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
    -derivedDataPath "$WORK/DerivedData" -resultBundlePath "$WORK/Build.xcresult" -jobs 2 \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
    EXPANDED_CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
    ANTHROPIC_OAUTH_IDENTIFIER_PROMPT= build
  cmp -s "$LOCK" "$LOG/Package.resolved" || fail 'Package lock changed during compilation'
  built="$WORK/DerivedData/Build/Products/Release-iphoneos/Minis.app"
  [[ -d "$built" ]] || fail 'No Release device app was produced'
  [[ ! -e "$WORK/package" ]] || fail 'Refusing to reuse a package directory'
  mkdir -p "$WORK/package/Payload"
  ditto --norsrc "$built" "$WORK/package/Payload/Minis.app"
  # Native FFmpeg scripts use ad-hoc signing and vendor frameworks may arrive
  # signed. Remove ALL nested signatures from the copied artifact, not sources.
  python3 - "$WORK/package/Payload/Minis.app" <<'PY'
import plistlib, shutil, subprocess, sys
from pathlib import Path
app = Path(sys.argv[1]).resolve()
for relative in ('', 'PlugIns/MinisShare.appex', 'PlugIns/AgentWidgetExtension.appex', 'PlugIns/MinisFileProvider.appex'):
    bundle = app / relative
    info = plistlib.loads((bundle / 'Info.plist').read_bytes())
    binary = bundle / info['CFBundleExecutable']
    assert binary.resolve().is_relative_to(app) and binary.is_file(), f'Missing executable: {bundle}'
    archs = subprocess.check_output(['xcrun', 'lipo', '-archs', str(binary)], text=True).strip()
    assert archs == 'arm64', f'Not a device arm64 bundle: {bundle}: {archs}'
assert (app / 'alpine-rootfs.zip').is_file(), 'Sandbox rootfs not embedded'
magics = {bytes.fromhex(x) for x in ('cffaedfe', 'feedfacf', 'cefaedfe', 'feedface', 'cafebabe', 'bebafeca', 'cafebabf', 'bfbafeca')}
count = 0
for path in app.rglob('*'):
    assert path.resolve().is_relative_to(app), f'Bundle symlink escapes staging area: {path}'
    if not path.is_file():
        continue
    with path.open('rb') as source:
        magic = source.read(4)
    if magic not in magics:
        continue
    count += 1
    signed = subprocess.run(['codesign', '-d', str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    if signed:
        subprocess.run(['codesign', '--remove-signature', str(path)], check=True)
    assert subprocess.run(['codesign', '-d', str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode != 0, f'Signature remains: {path}'
for path in list(app.rglob('_CodeSignature')):
    shutil.rmtree(path)
for path in list(app.rglob('embedded.mobileprovision')):
    path.unlink()
print(f'PASS: unsigned arm64 app + all three extensions; {count} Mach-O files audited; no provisioning profiles')
PY
  sha="$(git rev-parse HEAD)"
  ipa="$DIST/Minis-wallpaper-UNSIGNED-${sha}.ipa"
  ditto -c -k --norsrc --keepParent "$WORK/package/Payload" "$ipa"
  python3 - "$ipa" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as ipa:
    assert ipa.testzip() is None, 'Corrupt IPA ZIP'
    paths = ipa.namelist()
    assert 'Payload/Minis.app/Info.plist' in paths
    assert all(p.startswith('Payload/') for p in paths), 'Unexpected IPA archive root'
    assert not any('_CodeSignature/' in p or p.endswith('embedded.mobileprovision') for p in paths)
print('PASS: Payload/Minis.app unsigned IPA ZIP structure')
PY
  python3 scripts/package_trollstore_ipa.py --app "$WORK/package/Payload/Minis.app" --dist "$DIST" --sha "$sha"
  cp "$LOCK" "$DIST/Package.resolved"
  cp LICENSE THIRD_PARTY_LICENSES.md "$DIST/"
  {
    printf 'Unsigned IPA: no embedded signatures or provisioning profile.\nTrollStore IPA: ldid fakesigned with per-target entitlements; install via TrollStore only. Not Apple Developer ID signed.\nSource: https://github.com/mowang7426/minis/tree/%s\n' "$sha"
    printf 'Upstream baseline: 91901db77349579890c2449d607a19e93caf5274\nConfiguration: Release / iphoneos / arm64 / Xcode 27.1 / Xcode signing disabled\nAOT: no private images; upstream empty-stub behavior (no AOT acceleration)\n'
    [[ ! -f "$LOG/package-resolution-warning.txt" ]] || cat "$LOG/package-resolution-warning.txt"
    cat "$LOG/xcode.txt" "$LOG/native-inputs.txt"
    git submodule status --recursive
  } > "$DIST/BUILD-INFO.txt"
  (cd "$DIST" && shasum -a 256 ./*.ipa Package.resolved BUILD-INFO.txt > SHA256SUMS.txt)
  df -h "$ROOT"
  ;;
esac
