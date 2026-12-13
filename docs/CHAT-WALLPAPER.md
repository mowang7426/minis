# iOS chat wallpaper

## User-facing behavior

Settings → Appearance has a global **Custom Conversation Background** section. The
system photo picker uses `PhotosPicker` with the current/original representation
and does not request broader library access. It stores a single wallpaper shared
by every conversation. Its opacity is a percentage slider; reducing opacity lets
the native chat surface show through. Separate segmented controls select each
of the composer's and navigation header's surfaces: **Native Background** or
**Follow Wallpaper**. Only surface fills change. Text, message bubbles, toolbar
buttons, composer controls and live-status banners are not dimmed. Restore
Default removes the photo and resets opacity and both surface choices.

The current chat's actual UIKit collection-view timeline is transparent over a
fixed SwiftUI image layer. With no wallpaper, the existing native backgrounds
remain in use. A bounded ImageIO thumbnail (maximum 2048 pixels) is used for the
chat and preview; EXIF orientation is applied during thumbnail creation. The
full-resolution encoded bytes are never recompressed or rewritten.

## Storage and privacy

The picked representation is atomically staged and then atomically renamed to
`Library/Application Support/ChatAppearance/original.image`. The directory is
excluded from system backup and protected until first device unlock. Opacity and
surface mode are local UserDefaults preferences. The image is not added to a
chat message, attachment, session store, sync record, cache, or `/var/minis`
workspace. Removing the wallpaper deletes the original. No broad Photos-library
permission is requested.

## Source map

- `Views/Chat/AIChatView/Wallpaper/ChatWallpaperStore.swift` — global observable
  state, atomic original-data persistence, bounded ImageIO thumbnail decoding,
  and UUID-based stale-selection/reset rejection.
- `Views/Chat/AIChatView/Wallpaper/ChatWallpaperBackground.swift` — the fixed
  aspect-fill image layer and scoped navigation-bar background policy.
- `Views/Chat/AIChatView/Wallpaper/ChatWallpaperSettingsSection.swift` — photo
  picker, opacity control, full-photo and chat previews, segmented surface
  controls, restore action and failure alert.
- `AIChatView.swift`, `Composer/ComposerSurface.swift`, and
  `Toolbar/NavBarModifiers.swift` — integration with the real chat, composer and
  navigation header. Existing no-wallpaper rendering remains the fallback.
- `MinisTests/ChatWallpaperTests.swift` — isolated XCTest cases using a temporary
  directory and per-test UserDefaults suite.
- `scripts/tests/test_chat_wallpaper_contract.py` — Linux-runnable source
  integration checks (not a replacement for compiling/running on iOS).

The Xcode project already uses synchronized root groups for `AIChatView` and
`MinisTests`, so these Swift files are discovered without hand-edited project
file entries.

## Validation

On Linux, from the repository root:

```sh
python3 scripts/tests/test_chat_wallpaper_contract.py
python3 -m py_compile scripts/tests/test_chat_wallpaper_contract.py
```

For an Apple build host, run the normal iOS test workflow and specifically run
`ChatWallpaperTests`. Then manually verify on a device/simulator:

1. Open Settings → Appearance; select a photo, confirm the full preview, chat
   preview, and opacity percentage update.
2. Lower opacity: wallpaper recedes and the chat's native background shows
   through; restore 100% and confirm the image is fully visible.
3. Independently choose Follow Wallpaper for the composer and header. Check the
   keyboard/input chrome and navigation bar reveal the image while labels,
   buttons, message text, assistant/user bubbles and live banners remain
   readable and undimmed. Switch each back to Native Background.
4. Open several conversations to confirm the single global wallpaper follows.
   Force-quit/relaunch and confirm the image and preferences persist.
5. Start an iCloud Photos selection, quickly choose another image, and try
   Restore Default while loading; only the latest choice may win, and reset must
   stay reset. Try an unsupported/corrupt selection and confirm the prior valid
   wallpaper remains intact and the app stays usable.
6. Confirm reset restores original chat appearance and resets opacity and both
   segmented choices.

This environment has no Xcode or Swift compiler, so XCTest and a native iOS build
were not executed here; the XCTest source still needs execution on the Apple
build host/device.
