from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
chat = ROOT / "src/ios/Agent/Chat"
loop = (chat / "AIChatViewModel+AgentLoop.swift").read_text()
compact = (chat / "AIChatViewModel+Compaction.swift").read_text()
vm = (chat / "AIChatViewModel.swift").read_text()
cancel = (chat / "AIChatViewModel+Cancel.swift").read_text()

def check(label, ok):
    if not ok:
        raise SystemExit(f"FAIL: {label}")
    print(f"PASS: {label}")

check("prewarm starts under threshold only with opt-in", "if autoCompactSetting, let policy = currentContextPolicy()?.policy" in loop and "measureOutboundContextTokens() >= Int(Double(policy.compactThreshold) * 0.80)" in loop)
check("prewarm captures immutable range without persistence", "let snapshot = Array(agentHistory[start...end])" in compact and "insertCompactMarker" not in compact[compact.index("func startContextSummaryPrewarm"):compact.index("func compactBefore(_")])
check("apply matches identity and serialized input", all(x in compact for x in ['result.session == sessionId','result.marker == cachedLatestMarker?.id','result.model == resolveCurrentEntry()?.id','result.input == inputDigest(prewarmInput(toCompact','result.db == toCompact.last?.dbMessageId']))
check("normal fallback without waiting for speculative work", 'summary = try await generateCompactSummaryWithSplitting(' in compact and 'await task.value' not in compact[compact.index('let prepared = preparedContext'):compact.index('summary = result.text')])
check("session change and stop cancel work", 'discardContextPrewarm()' in cancel and 'discardContextPrewarm()' in vm and 'contextPrewarmTask?.cancel()' in compact)
check("new messages survive prefix reuse", 'preparedBoundary() ??' in loop and 'preparedBoundary() ?? target.id' in compact)
check("real timer and prior successful sample", 'self.prewarmID == token' in compact and 'double(forKey: key)' in compact and 'self.seamlessCompactionStartedAt = nil' in compact)
