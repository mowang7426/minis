// Tests for [T-tool-preview-longpress-close] and the measured, non-overlapping
// compact tool row. Long-press closes the thumbnail, with a re-enable hint;
// live preview and pager remain siblings inside the composer's measured area.
//
// Source checks, standalone (`swift ToolPreviewCloseTests.swift`) like its
// neighbours: the app links device-only libraries, so no XCTest bundle runs.
import Foundation

var failures = 0
func check(_ l: String, _ a: Bool, _ e: Bool = true) {
    if a == e { print("  ✅ \(l)") } else { print("  ❌ \(l) — expected \(e), got \(a)"); failures += 1 }
}

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func read(_ rel: String) -> String { (try? String(contentsOf: ios.appendingPathComponent(rel), encoding: .utf8)) ?? "" }

let sheet = read("Views/Chat/ToolLiveSheet.swift")
let toast = read("Shared/Platform/MinisToast.swift")
let settings = read("Views/Settings/AppearanceSettingsView.swift")
let registry = read("Shared/Config/ConfigRegistry+Builtins.swift")

func section(_ source: String, from start: String, to end: String) -> String {
    guard let s = source.range(of: start),
          let e = source.range(of: end, range: s.upperBound..<source.endIndex) else { return "" }
    return String(source[s.lowerBound..<e.lowerBound])
}

let row = section(sheet, from: "private func collapsedBarContent(", to: "private func previewThumbnail(")
let tile = section(sheet, from: "private func previewThumbnail(", to: "static let previewTrailingKey")
let drag = section(sheet, from: "private func previewSideDrag(", to: "static var toolPreviewBinding:")
let previewSetting = section(registry, from: "path: \"chat.toolPreview\"", to: "// [T-fold-consecutive-tools]")

check("preview is enabled by default in the toolbar and Appearance",
      sheet.contains(#"@AppStorage("toolPreviewEnabled") private var toolPreviewEnabled: Bool = true"#)
      && settings.contains(#"@AppStorage("toolPreviewEnabled") private var toolPreviewEnabled: Bool = true"#))
check("config registry agrees with the preview-on default",
      previewSetting.contains(#"userDefaultsKey: "toolPreviewEnabled""#)
      && previewSetting.contains("defaultValue: true"))
check("preview and status/pager are HStack siblings on either side",
      row.contains("HStack(alignment: .center, spacing: 8)")
      && row.contains("if toolPreviewEnabled && !toolPreviewTrailing {")
      && row.contains("if toolPreviewEnabled && toolPreviewTrailing {")
      && row.components(separatedBy: "previewThumbnail(block: block)").count == 3
      && row.contains("ToolStatusBar("))
check("neither layout nor drag floats the tile over status or messages",
      !row.isEmpty && !tile.isEmpty && !drag.isEmpty
      && !row.contains("ZStack(") && !row.contains(".overlay")
      && !row.contains(".offset(") && !tile.contains(".offset(")
      && !sheet.contains("previewDragOffset") && !drag.contains(".onChanged"))
check("the composer measures a real 100x65 thumbnail with nonnegative padding",
      sheet.contains("private static let thumbnailWidth: CGFloat = 100")
      && sheet.contains("private static let thumbnailHeight: CGFloat = 65")
      && tile.contains(".frame(width: Self.thumbnailWidth, height: Self.thumbnailHeight)")
      && row.contains(".padding(.horizontal, Self.thumbnailSideInset)")
      && row.contains(".padding(.vertical, 4)")
      && !row.contains("height:") && !row.contains("maxHeight:")
      && !row.contains("GeometryReader"))
check("status height follows the tile when enabled and shrinks when disabled",
      row.contains("minimumHeight: toolPreviewEnabled ? Self.thumbnailHeight : 38"))
check("message tuck docking is always cleared for the inline row",
      row.contains(".preference(key: ToolPreviewDockKey.self, value: nil)")
      && !sheet.contains("ToolPreviewDock.resting(")
      && !sheet.contains("@State private var barFrame")
      && !sheet.contains("@State private var statusBarHeight"))
check("live snapshots, browser and tap-to-full-sheet are retained",
      tile.contains("ToolPreviewThumbnail(")
      && tile.contains("toolSnapshots.first(where:")
      && tile.contains("browserPool: browserPool")
      && tile.contains("onTap: { openTool(block) }"))
check("menu move and horizontal swipe still switch sides, including RTL",
      tile.contains("AppLocalized(\"Move Preview to Right\")")
      && tile.contains("AppLocalized(\"Move Preview to Left\")")
      && tile.contains("Self.setToolPreviewTrailing(!trailing)")
      && tile.contains("previewSideDrag(trailing: trailing, rightToLeft: rightToLeft)")
      && drag.contains("(trailing != rightToLeft) ? -1 : 1")
      && drag.contains("abs(horizontal) > abs(value.translation.height)")
      && drag.contains("Self.setToolPreviewTrailing(!trailing)"))
check("changing sides cannot animate the thumbnail through the status",
      !row.contains("value: toolPreviewTrailing") && !drag.contains("withAnimation"))

let mountStart = sheet.range(of: "private func collapsedBarContent(")
let mountEnd = mountStart.flatMap { sheet.range(of: "static func closeToolPreview()", range: $0.upperBound..<sheet.endIndex) }
let mount = (mountStart != nil && mountEnd != nil) ? String(sheet[mountStart!.lowerBound..<mountEnd!.lowerBound]) : ""

check("the menu is on the thumbnail mounted in the collapsed bar",
      mount.contains("ToolPreviewThumbnail(") && mount.contains(".contextMenu {") && mount.contains("Self.closeToolPreview()"))
check("the menu offers one destructive 'Close Preview Window' item",
      mount.contains("Button(role: .destructive)") && mount.contains("AppLocalized(\"Close Preview Window\")"))
check("the lift preview keeps the tile's rounded shape",
      mount.contains(".contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))"))
check("the menu is NOT inside ToolPreviewThumbnail (it renders itself again for a sub agent)",
      {
          guard let s = sheet.range(of: "private struct ToolPreviewThumbnail: View {") else { return false }
          let tail = sheet[s.upperBound...]
          let end = tail.range(of: "\n}\n").map { tail[..<$0.lowerBound] } ?? tail
          return !end.contains(".contextMenu")
      }())

let closeFn: String = {
    guard let s = sheet.range(of: "static func closeToolPreview() {") else { return "" }
    let t = sheet[s.upperBound...]
    return String(t[..<(t.range(of: "\n    }\n")?.lowerBound ?? t.endIndex)])
}()
check("closing turns off the same key Settings > Appearance toggles",
      closeFn.contains("UserDefaults.standard.set(false, forKey: \"toolPreviewEnabled\")")
      && settings.contains("@AppStorage(\"toolPreviewEnabled\")"))
check("closing shows the where-to-re-enable toast",
      closeFn.contains("MinisToast.show(AppLocalized(\"Preview window closed. You can turn it back on in Settings > Appearance.\")"))
check("the menu action captures no view (static, no self)", !closeFn.contains("self"))
check("the toast wraps instead of truncating a long hint", toast.contains("label.numberOfLines = 0") && !toast.contains("label.numberOfLines = 1"))

// The status bar itself: long-press toggles the preview (the in-place way back).
let barBody: String = {
    guard let s = sheet.range(of: "private struct ToolStatusBar: View {") else { return "" }
    let t = sheet[s.upperBound...]
    return String(t[..<(t.range(of: "private func move(to idx: Int)")?.lowerBound ?? t.endIndex)])
}()
check("the status bar's long-press menu toggles the preview window",
      barBody.contains(".contextMenu {") && barBody.contains("Toggle(isOn: FloatingToolBar.toolPreviewBinding)")
      && barBody.contains("AppLocalized(\"Tool Preview Window\")"))
check("the menu sits on the status/title area, not over the pager arrows (their own long-press jumps)",
      {
          guard let menu = barBody.range(of: ".contextMenu {"),
                let pager = barBody.range(of: "if toolBlocks.count > 1 {") else { return false }
          return menu.lowerBound < pager.lowerBound
      }())
check("the lift shows an opaque card (glass does not survive the snapshot)",
      barBody.contains("MessageContextMenuPreview(text: title)"))
let binding: String = {
    guard let s = sheet.range(of: "static var toolPreviewBinding: Binding<Bool> {") else { return "" }
    let t = sheet[s.upperBound...]
    return String(t[..<(t.range(of: "static func closeToolPreview()")?.lowerBound ?? t.endIndex)])
}()
check("the toggle reads the setting when the menu opens and turns off through closeToolPreview (toast)",
      binding.contains(#"get: { (UserDefaults.standard.object(forKey: "toolPreviewEnabled") as? Bool) ?? true }"#)
      && binding.contains("} else { closeToolPreview() }")
      && binding.contains(#"UserDefaults.standard.set(true, forKey: "toolPreviewEnabled")"#))

// Both strings are in the catalog for every locale the setting itself has.
if let data = try? Data(contentsOf: ios.appendingPathComponent("Localizable.xcstrings")),
   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
   let strings = json["strings"] as? [String: Any] {
    func locales(_ k: String) -> Set<String> {
        Set(((strings[k] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]).keys)
    }
    let reference = locales("Tool Preview Window")
    for key in ["Close Preview Window", "Preview window closed. You can turn it back on in Settings > Appearance."] {
        check("'\(key.prefix(32))…' is translated for all \(reference.count) locales of the setting",
              !reference.isEmpty && locales(key).isSuperset(of: reference))
    }
} else {
    check("Localizable.xcstrings parses", false)
}

print(failures == 0 ? "\n✅ All tool-preview close tests passed" : "\n❌ \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
