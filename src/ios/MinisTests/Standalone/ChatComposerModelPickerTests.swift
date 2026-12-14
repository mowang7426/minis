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
let topBar = read(base + "ChatTopModelBalanceBar.swift")
let banners = read(base + "AIChatView+Banners.swift")
let input = read(base + "AIChatView+InputBar.swift")
let chat = read(base + "AIChatView.swift")
let messages = read(base + "AIChatView+MessagesArea.swift")
let nav = read(base + "AIChatView+NavigationTitle.swift")
check("model picker is pinned beneath the navigation bar", banners.contains("ChatTopModelBalanceBar(vm: vm") && banners.contains("var topBanners"))
check("model card resolves persisted session and draft binding", topBar.contains("displayName(for: vm.sessionId)") && topBar.contains("vm.resolveCurrentEntry()") && topBar.contains("draftGroupId: vm.initialGroupId"))
check("model picker opens the existing model selection sheet", topBar.contains("onPickModel") && chat.contains(".sheet(isPresented: $showModelPicker)"))
check("balance button opens provider quota detail", topBar.contains("QuotaDetailSheet(instanceId: instanceID)"))
check("today spend prefers provider daily currency and never estimates cost", topBar.contains("calendarPeriod == .day") && topBar.contains("不会按 Token 数推算费用"))
check("local today tokens are explicitly separated from billed money", topBar.contains("本机记录的 Token") && topBar.contains("不等于供应商账单金额"))
check("composer no longer mounts model selector", !input.contains("composerModelPickerButton") && !chat.contains("composerModelPickerHeight"))
check("composer height budget excludes moved row", chat.contains("composerBottomRowHeight") && chat.contains("var rows: CGFloat = 2"))
check("run strip stays included in transcript bottom inset", messages.contains("floatingBarHeight: floatingBarHeight + runStatusStripHeight"))
check("measured top banner remains the transcript top inset source", chat.contains("topBannersHeight") && messages.contains("listTopInset(forTopBanners: topBannersHeight)"))
check("navigation shortcut remains available", nav.contains("showModelPicker = true"))
print("\(failures) failure(s); static source contracts, not UI execution")
exit(failures == 0 ? 0 : 1)
