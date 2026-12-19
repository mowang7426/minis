#!/usr/bin/env swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func read(_ rel: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
func check(_ name: String, _ ok: Bool) {
    print(ok ? "  ✅ \(name)" : "  ❌ \(name)")
    if !ok { failures += 1 }
}
var failures = 0

let vm = read("Agent/Chat/AIChatViewModel.swift")
let loop = read("Agent/Chat/AIChatViewModel+AgentLoop.swift")
let fallback = read("Agent/Chat/AIChatViewModel+Fallback.swift")
let cancel = read("Agent/Chat/AIChatViewModel+Cancel.swift")
let banners = read("Views/Chat/AIChatView/AIChatView+Banners.swift")
let providerPicker = read("Views/Providers/UnifiedModelPicker.swift")
let groupSlot = read("Views/Providers/GroupSlotPicker.swift")
let groupDetail = read("Views/Providers/ModelGroupDetailView.swift")

print("Fallback status notice contract")
check("published in-memory state", vm.contains("@Published var fallbackStatusNotice: String?"))
check("notice is short-lived", fallback.contains("publishFallbackStatusNotice")
      && fallback.contains("DispatchQueue.main.asyncAfter(deadline: .now() + 4)"))
check("notice includes old/new/reason", loop.contains("Switched from %@ to %@: %@")
      && loop.contains("fallbackReasons.map(\\.reason)"))
check("published only after a switch reason exists", loop.contains("if !fallbackReasons.isEmpty {")
      && loop.contains("publishFallbackStatusNotice"))
check("new run clears stale success notice", loop.contains("clearFallbackStatusNotice(reason: \"agent-loop-start\")"))
check("failed run clears success notice", loop.contains("clearFallbackStatusNotice(reason: \"agent-loop-failed\")"))
check("user model switch clears notice", cancel.contains("clearFallbackStatusNotice(reason: \"user-model-switch\")"))
check("user cancellation clears notice", cancel.contains("clearFallbackStatusNotice(reason: \"user-cancel\")"))
check("top banner consumes VM state", banners.contains("if let notice = vm.fallbackStatusNotice")
      && banners.contains("arrow.triangle.2.circlepath"))
check("not transcript-only", banners.contains("fallbackStatusNotice") && !loop.contains("fallbackStatusNotice = nil\n                        let infoBlock"))
check("multi-select callback carries order", providerPicker.contains("onAddMulti: (@MainActor ([String]) -> Void)?")
      && providerPicker.contains("selectedEntryOrder"))
check("group creation does not sort the user's selection", providerPicker.contains("ModelGroup(name: name, memberEntryIds: ids)")
      && !providerPicker.contains("memberEntryIds: ids.sorted()"))
check("group member addition does not sort the user's selection", groupDetail.contains("ids.filter { !group.memberEntryIds.contains($0) }")
      && !groupDetail.contains("append(contentsOf: ids.sorted())"))
check("slot group creation does not sort the user's selection", groupSlot.contains("memberEntryIds: ids)"))

print(failures == 0 ? "✅ ALL PASSED" : "❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
