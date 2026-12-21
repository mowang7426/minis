// Source contracts only; this does not exercise SwiftUI rendering or live updates.
import Foundation

var failures = 0
func check(_ name: String, _ condition: Bool) {
    print((condition ? "PASS: " : "FAIL: ") + name)
    if !condition { failures += 1 }
}
let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func read(_ path: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
let panel = read("DevelopmentKit/ChatRunControlPanel.swift")
let metrics = read("DevelopmentKit/ChatRunStatusMetrics.swift")
check("execution modes bound to session control", panel.contains("execution.mode(for: sessionID)") && panel.contains("execution.setMode($0, for: sessionID)") && panel.contains("ChatExecutionMode.allCases"))
check("approval releases the pending batch", panel.contains("execution.pendingBatches[sessionID]") && panel.contains("execution.approveBatch(for: sessionID)"))
check("overview uses live run snapshot", panel.contains("ChatRunStatusMetrics.snapshot(vm: vm)") && panel.contains("snapshot.contextFraction") && panel.contains("snapshot.tokensPerSecond"))
check("tool list is limited to latest eligible user turn", panel.contains("!$0.isQueued && !$0.isInternalBridge && !$0.isCompactedHistory") && panel.contains("vm.toolPreviewBlocks.filter { turnIDs.contains($0.id) }"))
check("child and queued delegation data are session scoped", panel.contains("jobs.activeChildren(parent: sessionID)") && panel.contains("$0.parentSessionId == sessionID"))
check("stop remains all-scope and compaction controls retained", panel.contains("vm.cancel(scope: .everything)") && panel.contains("ToolCountCompactionControls(vm: vm)"))
check("permissions are described without claiming a permission control", panel.contains("不会授予或绕过") && !panel.contains("Settings Permissions"))
let fallback = read("Agent/Chat/AIChatViewModel+Fallback.swift")
check("thinking style is session scoped and defaults to user settings", panel.contains("thinkingStyle(for: sessionID)") && panel.contains("setThinkingStyle($0, for: sessionID)") && panel.contains("ChatThinkingStyle.allCases") && panel.contains("== .userDefault"))
check("automatic selection uses the actual request snapshot and selected entry", fallback.contains("messages: messages, userLevel: userThinkLvl") && fallback.contains("messages: requestMessages, userLevel: userThinkLvl") && fallback.contains("entry: requestEntry"))
check("both real stream attempts receive selected, clamped level", fallback.components(separatedBy: "thinkingLevel: thinkLvl").count - 1 == 2 && fallback.contains("thinkLvl = min(thinkLvl, entry.effectiveMaxThinkingLevel)"))
check("thinking selection does not persist into inference config", fallback.contains("requestThinkingLevel(") && !fallback.contains("setInferenceConfig(cfg, for: executionControlSessionID)"))
let stepDescription = panel.components(separatedBy: "case .step: ").last?.components(separatedBy: "\n").first ?? ""
let planDescription = panel.components(separatedBy: "case .plan: ").last?.components(separatedBy: "\n").first ?? ""
check("Step is explicitly approved as a complete parallel batch", stepDescription.contains("完整并行批次"))
check("Plan is explicitly non-executing and never labeled successful", planDescription.contains("不执行工具") && !planDescription.contains("成功"))
let strip = read("DevelopmentKit/ChatRunStatusStrip.swift")
let badge = read("DevelopmentKit/FloatingOutputMetricBadge.swift")
let health = read("DevelopmentKit/ChatSessionConnectionStatus.swift")
let messageArea = read("Views/Chat/AIChatView/AIChatView+MessagesArea.swift")
check("output display preferences are presentation-only and retain one metric", strip.contains("tokensVisibleKey") && strip.contains("speedVisibleKey") && strip.contains(".disabled(tokensVisible && !speedVisible)") && strip.contains(".disabled(speedVisible && !tokensVisible)"))
check("badge and strip share swap setting", strip.contains("speedInBadge") && badge.contains("ChatRunOutputPreferences.Placement"))
check("globe is compact and connection color is observed", badge.contains("globeSize: CGFloat = 13") && badge.contains("connection.status(for:"))
check("connection observation stays outside transcript and scroll logic", health.contains("never owns a request") && messageArea.contains("FloatingOutputMetricBadge(vm: vm)"))
check("queue position uses existing scheduler state", panel.contains("slots.suspendedSessions.firstIndex(of: sid)"))
check("run-scoped duration begins and freezes with the run", metrics.contains("turnStartedAt = Date()") && metrics.contains("frozenTurnDuration = turnStartedAt.map") && metrics.contains("formattedDuration"))
check("removed plus/minus line metrics from strip", !strip.contains("changes(snapshot)") && !strip.contains("func changes("))
check("status strip displays live/frozen turn duration", strip.contains("value.turnDuration") && strip.contains("本轮总耗时"))
check("removed low-value diff section from controls detail", !panel.contains("可验证代码变更") && !panel.contains("addedLines") && !panel.contains("removedLines"))
print("\(failures) failure(s); static source contracts, not UI execution")
exit(failures == 0 ? 0 : 1)
