#!/usr/bin/env python3
"""Linux-runnable source contracts. Not a substitute for UIKit/XCTest execution."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "src/ios"
CHAT = IOS / "Views/Chat/AIChatView"
WALLPAPER = CHAT / "Wallpaper"


def read(path):
    return path.read_text(encoding="utf-8")


class WallpaperContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.store = read(WALLPAPER / "ChatWallpaperStore.swift")
        cls.renderer = read(WALLPAPER / "ChatWallpaperBackground.swift")
        cls.settings = read(WALLPAPER / "ChatWallpaperSettingsSection.swift")
        cls.chat = read(CHAT / "AIChatView.swift")
        cls.surface = read(CHAT / "Composer/ComposerSurface.swift")
        cls.nav = read(CHAT / "Toolbar/NavBarModifiers.swift")

    def test_skipped_kernel_submodule_is_the_only_uninitialized_exception(self):
        import re
        sha = "a" * 40

        def accepted(lines):
            for line in lines.splitlines():
                match = re.fullmatch(r"([ +-U])([0-9a-f]{40}) (.+)", line)
                if not match:
                    return False
                state, _, path = match.groups()
                if state == "-":
                    if path != "deps/ish/deps/linux":
                        return False
                elif state != " ":
                    return False
            return bool(lines)

        self.assertTrue(accepted(f" {sha} deps/ish\n-{sha} deps/ish/deps/linux"))
        self.assertFalse(accepted(f" {sha} deps/ish\n-{sha} deps/ish/deps/libapps"))
        self.assertFalse(accepted(f"+{sha} deps/ish"))
        self.assertFalse(accepted(f"-{sha} deps/ish/deps/linux\n+{sha} deps/ish"))

    def test_split_homebrew_lld_is_installed_and_fingerprinted(self):
        workflow = read(ROOT / ".github/workflows/ios-wallpaper-build.yml")
        builder = read(ROOT / "scripts/build-ios-unsigned.sh")
        self.assertIn("for formula in ninja llvm lld libarchive pkg-config", workflow)
        self.assertIn("-fuse-ld=lld", workflow)
        self.assertIn("brew list --versions ninja llvm lld libarchive pkg-config", builder)

    def test_current_upstream_sdk_and_photos_swiftui_overlay(self):
        workflow = read(ROOT / ".github/workflows/ios-wallpaper-build.yml")
        builder = read(ROOT / "scripts/build-ios-unsigned.sh")
        self.assertIn("runs-on: xcode-27", workflow)
        self.assertIn("/Applications/Xcode_27.1.app/Contents/Developer", workflow)
        self.assertIn("Expected iOS SDK 27.1", builder)
        self.assertIn("-target arm64-apple-ios16.0", builder)
        self.assertIn("import PhotosUI\nimport SwiftUI\n", self.store)

    def test_missing_app_group_does_not_crash_at_startup(self):
        source = read(IOS / "Agent/Chat/AIChatViewModel+RequestBudget.swift")
        self.assertNotIn("appGroupContainer(SharedContainerStore.appGroupID)!", source)
        self.assertIn('appendingPathComponent("AppGroupFallback", isDirectory: true)', source)
        self.assertIn("File Provider sharing is disabled", source)

    def test_trollstore_packager_preserves_group_entitlements(self):
        packager = read(ROOT / "scripts/package_trollstore_ipa.py")
        self.assertIn('"com.apple.security.application-groups"', packager)
        self.assertIn('"ldid", f"-S{ent_file}"', packager)
        self.assertIn('"ldid", "-e"', packager)
        self.assertIn("staged = staged.resolve()", packager)
        for path in ("Minis.entitlements", "ShareExtension.entitlements", "AgentWidget.entitlements", "FileProvider.entitlements"):
            self.assertIn(path, packager)

    def test_edge_tts_is_the_only_imported_myvoice_engine(self):
        provider = read(IOS / "Providers/Voice/EdgeTTSVoiceProvider.swift")
        catalog = read(IOS / "Providers/Voice/EdgeTTSVoiceCatalog.swift")
        factory = read(IOS / "Providers/Voice/VoiceProviderFactory.swift")
        resolver = read(IOS / "Providers/Voice/VoiceProviderResolver.swift")
        picker = read(IOS / "Views/Providers/UnifiedModelPicker.swift")
        store = read(IOS / "Providers/ProviderConfigStore.swift")
        self.assertIn('static let voiceId = "zh-CN-XiaoxiaoNeural"', provider)
        self.assertIn("Only the bundled Edge Xiaoxiao voice is enabled", provider)
        self.assertIn("supportsVoiceInput: Bool { false }", provider)
        self.assertIn("EdgeTTSVoiceProvider()", factory)
        self.assertIn("EdgeTTSVoiceCatalog.entry", picker)
        self.assertIn("EdgeTTSVoiceProvider.builtinProviderId", resolver)
        traits = read(IOS / "Views/Providers/ModelDisplayTraits.swift")
        self.assertIn("requiresCredential: false", traits[traits.index("if isEdgeTTS"):traits.index("if isSystem")])
        self.assertIn("isHidden: true", catalog)
        self.assertIn("EdgeTTSVoiceCatalog.entry(forCompositeId: entryId)", store)
        self.assertNotIn("MyVoiceCloud", provider + catalog)
        self.assertNotIn("MyVoiceClone", provider + catalog)
        self.assertNotIn("MyVoiceFlite", provider + catalog)
        self.assertNotIn("MyVoiceRecorder", provider + catalog)
        self.assertEqual(catalog.count("ModelEntry("), 1)

    def test_edge_tts_escapes_ssml_and_uses_ephemeral_microsoft_token(self):
        provider = read(IOS / "Providers/Voice/EdgeTTSVoiceProvider.swift")
        self.assertIn("HMAC<SHA256>", provider)
        self.assertIn("https://dev.microsofttranslator.com/apps/endpoint", provider)
        self.assertIn("Bearer \\(access.bearer)", provider)
        self.assertIn('"zh-CN-XiaoxiaoNeural"', provider)
        for escaped in ("&amp;", "&lt;", "&gt;", "&quot;", "&apos;"):
            self.assertIn(escaped, provider)
        self.assertNotIn("loadAPIKey", provider)
        self.assertNotIn("TrustedClientToken", provider)

    def test_edge_wav_and_xcode_source_registration(self):
        provider = read(IOS / "Providers/Voice/EdgeTTSVoiceProvider.swift")
        project = read(IOS / "Minis.xcodeproj/project.pbxproj")
        self.assertIn("riff-24khz-16bit-mono-pcm", provider)
        self.assertNotIn("audio-24khz-48kbitrate-mono-mp3", provider)
        for name in ("EdgeTTSVoiceProvider.swift", "EdgeTTSVoiceCatalog.swift"):
            self.assertGreaterEqual(project.count(name + " in Sources"), 2)
            self.assertIn("path = " + name, project)

    def test_settings_mounted_on_ios(self):
        settings = read(IOS / "Views/Settings/AppearanceSettingsView.swift")
        self.assertIn("#if os(iOS)\n            ChatWallpaperSettingsSection()", settings)
        self.assertIn("PhotosPicker(selection:", self.settings)
        self.assertIn("preferredItemEncoding: .current", self.settings)
        self.assertIn("matching: .images", self.settings)
        self.assertIn("selectedPhoto = nil", self.settings)

    def test_real_chat_renderer_is_mounted(self):
        self.assertIn(".background { ChatWallpaperBackground() }", self.chat)
        self.assertIn("usesChatWallpaper: true", self.chat)
        messages = read(CHAT / "AIChatView+MessagesArea.swift")
        self.assertIn("CollectionViewMessageListV3(", messages)
        infrastructure = read(IOS / "Agent/MessageList/MessageListInfrastructure.swift")
        self.assertIn("view.backgroundColor = .clear", infrastructure)
        self.assertIn("collectionView.backgroundColor = .clear", infrastructure)

    def test_only_wallpaper_layer_receives_opacity(self):
        self.assertEqual(self.renderer.count(".opacity("), 1)
        self.assertIn(".clipped()\n                        .opacity(wallpaper.opacity)", self.renderer)
        self.assertIn(".frame(width: geometry.size.width, height: geometry.size.height)", self.renderer)
        self.assertIn("GeometryReader", self.renderer)
        self.assertIn(".allowsHitTesting(false)", self.renderer)
        self.assertIn(".accessibilityHidden(true)", self.renderer)

    def test_photo_picker_uses_bounded_file_transfer(self):
        picked = read(WALLPAPER / "ChatWallpaperPickedFile.swift")
        self.assertIn("FileRepresentation(importedContentType: .image)", picked)
        self.assertIn("try FileManager.default.copyItem(at: received.file, to: copy)", picked)
        self.assertIn("static let maximumBytes: Int64 = 512 * 1024 * 1024", picked)
        self.assertNotIn("loadTransferable(type: Data.self)", self.store)
        self.assertIn("loadTransferable(type: ChatWallpaperPickedFile.self)", self.store)

    def test_restore_is_never_disabled_by_dismissed_load_error(self):
        restore = self.settings.split('Button("Restore Default Background"', 1)[1].split("} header:", 1)[0]
        self.assertIn("wallpaper.restoreDefault()", restore)
        self.assertNotIn(".disabled(", restore)
        tests = read(IOS / "MinisTests/ChatWallpaperTests.swift")
        self.assertIn("testCorruptPersistedImageCanBeRestoredAfterDismissedError", tests)

    def test_global_reactive_state_and_safe_defaults(self):
        self.assertIn("@MainActor\nfinal class ChatWallpaperStore: ObservableObject", self.store)
        for source in (self.renderer, self.settings, self.surface, self.nav):
            self.assertIn("ChatWallpaperStore.shared", source)
        self.assertIn("let followsWallpaper = wallpaper.hasWallpaper && wallpaper.transparentComposer", self.surface)
        self.assertIn("private var transparent: Bool", self.nav)
        self.assertNotIn("if wallpaper.hasWallpaper", self.surface)
        self.assertNotIn("if usesChatWallpaper && wallpaper.hasWallpaper", self.nav)
        self.assertIn("usesChatWallpaper && wallpaper.hasWallpaper && wallpaper.transparentHeader", self.nav)
        self.assertIn("var usesChatWallpaper: Bool = false", self.nav)
        self.assertIn("?? 1)", self.store)

    def test_independent_segmented_surfaces(self):
        self.assertEqual(self.settings.count(".pickerStyle(.segmented)"), 2)
        self.assertIn("selection: $wallpaper.transparentComposer", self.settings)
        self.assertIn("selection: $wallpaper.transparentHeader", self.settings)
        self.assertIn("followsWallpaper ? Color.clear : ChatColors.inputBg", self.surface)
        self.assertIn("if !followsWallpaper", self.surface)
        self.assertIn("glassEffect(.regular, in: shape)", self.surface)
        self.assertIn("transparent ? .hidden : .visible", self.nav)
        self.assertNotIn("content.opacity", self.surface + self.nav + self.renderer)
        self.assertNotIn("UINavigationBar.appearance()", self.nav)

    def test_controls_preview_restore_order(self):
        self.assertLess(self.settings.index("Slider(value:"), self.settings.index("originalPhotoPreview"))
        self.assertLess(self.settings.index("originalPhotoPreview"), self.settings.index('Button("Restore Default Background"'))
        self.assertIn("format: .percent.precision(.fractionLength(0))", self.settings)
        self.assertIn("in: 0...1, step: 0.01", self.settings)

    def test_original_atomic_and_private_storage(self):
        self.assertIn(".applicationSupportDirectory", self.store)
        self.assertIn('appendingPathComponent("ChatAppearance"', self.store)
        self.assertIn('appendingPathComponent("original.image")', self.store)
        self.assertIn("original.write(to: staging, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])", self.store)
        self.assertIn("rename(staged.path, original.path)", self.store)
        self.assertIn("values.isExcludedFromBackup = true", self.store)
        prepare = self.store.split("func prepare(")[1].split("func load()")[0]
        prepare = "\n".join(line for line in prepare.splitlines() if not line.lstrip().startswith("//"))
        for forbidden in (".jpegData(", ".pngData(", "UIImage(data:", "URLSession", "ChatStore.shared"):
            self.assertNotIn(forbidden, prepare)
        self.assertNotIn("URLSession", self.store)
        self.assertNotIn("PHPhotoLibrary", self.store)

    def test_bounded_orientation_aware_background_decode(self):
        self.assertIn("actor ChatWallpaperFiles", self.store)
        self.assertIn("CGImageSourceCreateWithURL", self.store)
        self.assertIn("kCGImageSourceShouldCache: false", self.store)
        self.assertIn("kCGImageSourceThumbnailMaxPixelSize: 2048", self.store)
        self.assertIn("kCGImageSourceCreateThumbnailWithTransform: true", self.store)
        self.assertIn("CGImageSourceGetStatus(source) == .statusComplete", self.store)
        self.assertIn("orientation: .up", self.store)

    def test_stale_results_gated_immediately_before_publish(self):
        accept = self.store.split("func accept(")[1].split("private func fail(")[0]
        self.assertIn("guard request == revision else { return }\n        try Self.publish", accept)
        self.assertIn("defer { try? FileManager.default.removeItem(at: prepared.url) }", accept)
        reset = self.store.split("func restoreDefault()")[1].split("private static func publish")[0]
        self.assertLess(reset.index("beginImport()"), reset.index("removeItem"))
        for value in ("image = nil", "opacity = 1", "transparentComposer = false", "transparentHeader = false"):
            self.assertIn(value, reset)
        self.assertIn("selectionTask?.cancel()", self.store)
        self.assertIn("guard !Task.isCancelled else { return }", self.store)

    def test_xcode_automatically_includes_new_sources(self):
        project = read(IOS / "Minis.xcodeproj/project.pbxproj")
        self.assertIn("/* AIChatView */ = {isa = PBXFileSystemSynchronizedRootGroup;", project)
        self.assertIn("/* MinisTests */ = {isa = PBXFileSystemSynchronizedRootGroup;", project)
        targets = project.split("/* Begin PBXNativeTarget section */", 1)[1].split("/* End PBXNativeTarget section */", 1)[0]
        app_target = targets.split("name = Minis;", 1)[0].rsplit("fileSystemSynchronizedGroups = (", 1)[1]
        self.assertIn("/* AIChatView */", app_target)
        tests = read(IOS / "MinisTests/ChatWallpaperTests.swift")
        self.assertIn("@testable import Minis", tests)
        self.assertIn("UserDefaults(suiteName: name)", tests)
        self.assertNotIn("ChatWallpaperStore.shared", tests)

    def test_tool_count_auto_compaction_uses_safe_batch_boundaries(self):
        modes = read(IOS / "Agent/Chat/ToolCountAutomationMode.swift")
        extension = read(IOS / "Agent/Chat/AIChatViewModel+ToolCountCompaction.swift")
        loop = read(IOS / "Agent/Chat/AIChatViewModel+AgentLoop.swift")
        banners = read(IOS / "Views/Chat/AIChatView/AIChatView+Banners.swift")
        self.assertIn("case off, tokens, turns", modes)
        self.assertNotIn("activeToolPreviewCount >=", extension)
        self.assertIn("contextAutomationThresholdReached", extension)
        settings = read(IOS / "Views/Chat/AIChatView/ContextAutomationSettingsView.swift")
        self.assertIn("parseTokenWan", settings)
        self.assertIn("parseTurns", settings)
        self.assertIn("setContextAutomationThresholds", settings)
        self.assertNotIn("restoreContextTurnLedger()", settings)
        self.assertIn("compactBefore(anchor, allowDuringProcessing: true)", extension)
        self.assertIn("toolCountAutomaticCompactionSuppressed = true", extension)
        self.assertIn("compactToolCountBoundaryIfNeeded()", loop)
        self.assertIn("if stopReason == .toolUse, try await compactToolCountBoundaryIfNeeded()", loop)
        self.assertIn("toolCountCompactionStatusNotice", banners)
        self.assertIn("ToolCountCompactionControls(vm: vm)", read(IOS / "Views/Chat/AIChatView/AIChatView+NavigationTitle.swift"))

    def test_run_status_metrics_are_mounted_and_truthful(self):
        strip = read(IOS / "DevelopmentKit/ChatRunStatusStrip.swift")
        metrics = read(IOS / "DevelopmentKit/ChatRunStatusMetrics.swift")
        chat = read(IOS / "Views/Chat/AIChatView/AIChatView.swift")
        self.assertIn("ChatRunStatusStrip(vm: vm)", chat)
        self.assertIn("ChatRunStatusMetrics.snapshot(vm: vm)", strip)
        self.assertIn('"— tok/s"', strip)
        self.assertIn("addedLines: nil, removedLines: nil", metrics)
        self.assertIn("sessionStreamOutputTokens", metrics)
        self.assertIn("sessionStreamDuration", metrics)
        project = read(IOS / "Minis.xcodeproj/project.pbxproj")
        self.assertIn("/* DevelopmentKit */", project)

    def test_auto_compaction_mode_persists_per_session(self):
        modes = read(IOS / "Agent/Chat/ToolCountAutomationMode.swift")
        store = read(IOS / "Agent/Chat/AIChatViewModel+ToolCountCompaction.swift")
        vm = read(IOS / "Agent/Chat/AIChatViewModel.swift")
        self.assertIn('"toolAutomation.mode.', modes)
        self.assertIn('"toolAutomation.mode.', store)
        self.assertIn("ToolCountAutomationMode.stored(sessionID: sessionId)", vm)

    def test_chat_controls_do_not_overlap_messages(self):
        tools = read(IOS / "Views/Chat/ToolLiveSheet.swift")
        row = tools.split("private func collapsedBarContent(", 1)[1].split("private func previewThumbnail(", 1)[0]
        self.assertIn("HStack(alignment: .center, spacing: 8)", row)
        self.assertIn("minimumHeight: toolPreviewEnabled ? Self.thumbnailHeight : 38", row)
        self.assertIn(".preference(key: ToolPreviewDockKey.self, value: nil)", row)
        self.assertNotIn("ZStack(", row)
        self.assertNotIn(".offset(", row)
        top_bar = read(IOS / "Views/Chat/AIChatView/ChatTopModelBalanceBar.swift")
        banners = read(IOS / "Views/Chat/AIChatView/AIChatView+Banners.swift")
        self.assertIn("ChatTopModelBalanceBar(vm: vm", banners)
        self.assertIn("var body: some View", top_bar)
        self.assertIn("QuotaDetailSheet(instanceId: instanceID)", top_bar)
        self.assertIn("ChatTodaySpendSheet(instanceID: instanceID)", top_bar)
        controls = read(IOS / "Views/Chat/AIChatView/AIChatView+ComposerControls.swift")
        self.assertNotIn("var composerModelPickerButton: some View", controls)
        input_bar = read(IOS / "Views/Chat/AIChatView/AIChatView+InputBar.swift")
        self.assertNotIn("composerModelPickerButton", input_bar)
        chat = read(IOS / "Views/Chat/AIChatView/AIChatView.swift")
        self.assertIn("composerBottomRowHeight", chat)
        self.assertNotIn("composerModelPickerHeight", chat)
        self.assertIn("chrome + floatingBarHeight + runStatusStripHeight + 16", chat)
        self.assertIn("topBannersHeight", chat)
        messages = read(IOS / "Views/Chat/AIChatView/AIChatView+MessagesArea.swift")
        self.assertIn("floatingBarHeight: floatingBarHeight + runStatusStripHeight", messages)
        self.assertIn("listTopInset(forTopBanners: topBannersHeight)", messages)

    def test_localization_catalog(self):
        catalog = json.loads(read(IOS / "Localizable.xcstrings"))["strings"]
        for key in ("Choose Wallpaper Photo", "Wallpaper Opacity", "Custom Conversation Background",
                    "Native Background", "Follow Wallpaper", "Composer Background", "Header Background",
                    "Wallpaper Preview", "Original Photo Preview", "Restore Default Background"):
            for locale in ("en", "zh-Hans", "zh-Hant"):
                self.assertTrue(catalog[key]["localizations"][locale]["stringUnit"]["value"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
