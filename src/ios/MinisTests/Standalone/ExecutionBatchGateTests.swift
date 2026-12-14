#!/usr/bin/env swift
import Foundation
var failures = 0
func check(_ name: String, _ ok: Bool) { print((ok ? "✅ " : "❌ ") + name); if !ok { failures += 1 } }
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func read(_ p: String) -> String { (try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8)) ?? "" }
func between(_ s: String, _ a: String, _ b: String) -> String { guard let x = s.range(of: a), let y = s.range(of: b, range: x.upperBound..<s.endIndex) else { return "" }; return String(s[x.lowerBound..<y.lowerBound]) }
let loop = read("Agent/Chat/AIChatViewModel+AgentLoop.swift")
let gate = read("DevelopmentKit/ChatExecutionControl.swift")
let stop = read("Agent/Chat/AIChatViewModel+Cancel.swift")
let batch = between(loop, "currentBatchAssistantRaw = deferredAssistantRaw", "// Stitch outcomes back in original tool_use order")
check("gate is before batch TaskGroup dispatch", batch.contains("waitForBatch") && batch.range(of: "waitForBatch")!.lowerBound < batch.range(of: "await withTaskGroup")!.lowerBound)
check("Plan builds one error tool_result per request id", batch.contains("for (idx, tu) in toolEntries.enumerated()") && batch.contains(".toolResult(id: tu.id, name: tu.name") && batch.contains("isError: true"))
check("Plan bypasses all tool execution", batch.contains("if case .plan = executionDecision") && batch.contains("Already populated with paired") && batch.contains("await withTaskGroup"))
check("approved batch retains existing parallel task group", batch.contains("group.addTask") && batch.contains("for (idx, tu) in toolEntries.enumerated()"))
check("step approval is single batch ticket and not banked", gate.contains("runningBatches.contains(sessionID)") && gate.contains("func approveBatch") && gate.contains(".approved(waiter.batch.id)"))
check("stop cancels pending batch before task cancellation", stop.contains("cancelPending(for: executionControlSessionID)\n        currentTask?.cancel()"))
check("recovery batch markers are assigned before the gate", batch.range(of: "currentBatchAssistantRaw = deferredAssistantRaw")!.lowerBound < batch.range(of: "waitForBatch")!.lowerBound && batch.range(of: "currentBatchToolUseIds = toolEntries.map(\\.id)")!.lowerBound < batch.range(of: "waitForBatch")!.lowerBound)
check("finish only releases the matching approved ticket", gate.contains("guard let ticket, activeTickets[sessionID] == ticket else { return }") && gate.contains("activeTickets.removeValue(forKey: sessionID)"))
if failures > 0 { exit(1) }
