// Source contracts only; not a device hit-testing or screenshot test.
import Foundation

var failures = 0
func check(_ name: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(name)")
    if !condition { failures += 1 }
}
let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func read(_ path: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
let base = "Views/Chat/AIChatView/"
let controls = read(base + "AIChatView+ComposerControls.swift")
let input = read(base + "AIChatView+InputBar.swift")
let chat = read(base + "AIChatView.swift")
let messages = read(base + "AIChatView+MessagesArea.swift")
let nav = read(base + "AIChatView+NavigationTitle.swift")
let picker = controls.components(separatedBy: "var composerModelPickerButton: some View {").last?
    .components(separatedBy: "/// Bottom toolbar under the text field").first ?? ""
check("picker visible to other AIChatView extensions", !controls.contains("private var composerModelPickerButton"))
check("full-width 48pt minimum target", picker.contains("frame(maxWidth: .infinity, minHeight: 48"))
check("primary target opens existing model sheet", picker.contains("showModelPicker = true") && chat.contains(".sheet(isPresented: $showModelPicker)"))
check("draft group and draft entry resolution retained", picker.contains("draftGroupId: vm.initialGroupId") && picker.contains("draftEntryId: vm.draftEntryId"))
check("target has shape, label and hint", picker.contains(".contentShape(") && picker.contains(".accessibilityLabel(") && picker.contains(".accessibilityHint("))
check("model row has no compaction or thinking controls", !picker.contains("ToolCountCompactionControls") && !picker.contains("thinkingLevelBadge"))
check("composer mounts and measures model row", input.contains("composerModelPickerButton") && input.contains("composerModelPickerHeight = $0"))
check("model row height included in chrome budget", chat.contains("composerBottomRowHeight + composerModelPickerHeight") && chat.contains("var rows: CGFloat = 3"))
check("run strip included in transcript bottom inset", messages.contains("floatingBarHeight: floatingBarHeight + runStatusStripHeight"))
check("run strip measured and included in composer cap", chat.contains("runStatusStripHeight = $0") && chat.contains("chrome + floatingBarHeight + runStatusStripHeight + 16"))
check("only group shortcut remains in navigation title", nav.components(separatedBy: "showModelPicker = true").count == 2)
print("\(failures) failure(s); static source contracts, not UI execution")
exit(failures == 0 ? 0 : 1)
