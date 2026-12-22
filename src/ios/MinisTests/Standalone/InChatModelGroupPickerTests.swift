// Contract tests for the in-chat model/group selector.
// Run: swift InChatModelGroupPickerTests.swift
// These source guards protect the presentation and existing session/draft bind path.
import Foundation

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if ok { print("✅ \(label)") }
    else { print("❌ \(label)"); failures += 1 }
}
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
let bar = source("Views/Chat/AIChatView/ChatTopModelBalanceBar.swift")
let session = source("Views/Providers/SessionModelPicker.swift")
let unified = source("Views/Providers/UnifiedModelPicker.swift")
let types = source("Providers/LLMTypes.swift")
let router = source("Providers/ModelGroupRouter.swift")

check("chat top model control opens local popover", bar.contains("showInlinePicker = true") && bar.contains(".popover(isPresented: $showInlinePicker"))
check("popover uses existing session model picker", bar.contains("SessionModelPicker(") && bar.contains("isInChatPopover: true"))
check("compact iPhone keeps picker as anchored popover", bar.contains("presentationCompactAdaptation(.popover)"))
check("picker includes directly selectable groups", session.contains("onSelectGroup: { group in handleGroupTap(group) }") && session.contains("groupScope: .all"))
check("inline picker hides management navigation", session.contains("showGroupManagement: !isInChatPopover") && unified.contains("if config.showGroupManagement"))
check("group resolution still uses ModelGroupRouter", session.contains("ModelGroupRouter.resolve(group: group, sessionId: sid, store: store)"))
check("draft selection still routes through onDraftChoice", bar.contains("onDraftChoice: { vm.chooseModelForDraft($0) }") && session.contains("onDraftChoice?(source)"))
check("session selection still persists existing SessionModelSource binding", session.contains("SessionModelBinding(") && session.contains("store.setBinding(binding, for: sid)"))
check("existing confirmation remains for non-text output models", session.contains("pendingNonTextOutput") && session.contains("Button(AppLocalized(\"Use anyway\"))"))
check("selection schema remains Codable and unchanged", types.contains("enum SessionModelSource: Codable, Hashable") && types.contains("struct SessionModelBinding: Codable, Hashable"))
check("router remains the group-selection resolver", router.contains("enum ModelGroupRouter") && router.contains("static func resolve("))
if failures > 0 { exit(1) }
print("All in-chat picker contract tests passed.")
