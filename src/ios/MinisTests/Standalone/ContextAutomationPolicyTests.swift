// Executed with ToolCountAutomationMode.swift prepended as main.swift by CI.
// Pure policy/ledger behavior, not a UI or device test.
var failures = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "PASS" : "FAIL"): \(name)")
    if !ok { failures += 1 }
}
check("two exclusive strategies plus off", ToolCountAutomationMode.allCases.count == 3)
check("24 wan is 240000 tokens", ContextAutomationSettings.parseTokenWan("24") == 240_000)
check("decimal wan supported", ContextAutomationSettings.parseTokenWan("26.5") == 265_000)
for invalid in ["", "NaN", "inf", "-1", "0", "100001", "abc"] {
    check("reject invalid tokens \(invalid)", ContextAutomationSettings.parseTokenWan(invalid) == nil)
}
check("round threshold accepts positive integer", ContextAutomationSettings.parseTurns("20") == 20)
for invalid in ["", "0", "-2", "1.5", "1000001", "abc"] {
    check("reject invalid rounds \(invalid)", ContextAutomationSettings.parseTurns(invalid) == nil)
}
check("custom threshold overrides large window", ContextAutomationSettings.effectiveLimit(mode: .tokens, tokens: 240_000, window: 1_000_000, nativeThreshold: 800_000) == 240_000)
check("native safety is never raised", ContextAutomationSettings.effectiveLimit(mode: .tokens, tokens: 240_000, window: 128_000, nativeThreshold: 100_000) == 100_000)
check("unknown model can still use custom threshold", ContextAutomationSettings.effectiveLimit(mode: .tokens, tokens: 240_000, window: nil, nativeThreshold: nil) == 240_000)
check("turn mode progress uses window", ContextAutomationSettings.effectiveLimit(mode: .turns, tokens: 240_000, window: 128_000, nativeThreshold: 100_000) == 128_000)
check("unknown window stays unknown", ContextAutomationSettings.effectiveLimit(mode: .off, tokens: 240_000, window: nil, nativeThreshold: nil) == nil)
let name = "context-policy-test-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: name)!
defer { defaults.removePersistentDomain(forName: name) }
defaults.set("compact90", forKey: "toolAutomation.mode.test")
check("old tools are not silently converted to rounds", ToolCountAutomationMode.stored(sessionID: "test", defaults: defaults) == .off)
check("migration notice is persisted", defaults.bool(forKey: "contextAutomation.legacyMigrationNotice"))
defaults.set("tokens", forKey: "toolAutomation.defaultMode")
defaults.set("turns", forKey: "toolAutomation.mode.test")
check("local mode wins", ToolCountAutomationMode.stored(sessionID: "test", defaults: defaults) == .turns)
check("new session uses chosen default", ToolCountAutomationMode.stored(sessionID: "new", defaults: defaults) == .tokens)
var ledger = ContextTurnLedger()
ledger.complete(userID: "u1")
ledger.complete(userID: "u1")
check("retries do not double count a completed user", ledger.counted.count == 1)
ledger.complete(userID: "u2")
check("two different user turns count twice", ledger.counted.count == 2)
ledger.reset(markerID: "m1")
check("successful compaction resets count", ledger.counted.isEmpty)
ledger.complete(userID: "u1")
check("old completed retry stays deduplicated after compaction", ledger.counted.isEmpty)
ledger.complete(userID: "u3")
let restored = try JSONDecoder().decode(ContextTurnLedger.self, from: JSONEncoder().encode(ledger))
check("ledger survives reload", restored.counted == ledger.counted && restored.seen == ledger.seen && restored.markerID == "m1")
ledger.reset(markerID: nil)
check("undo compaction restores three completed turns", ledger.counted.count == 3)
ledger.reset(markerID: "m1")
check("restoring marker restores its baseline", ledger.counted == Set(["u3"]))
ledger.reconcile(validIDs: Set(["u1", "u2"]))
check("deleted turns removed from ledger", ledger.counted.isEmpty && !ledger.seen.contains("u3"))
let legacyJSON = Data(#"{"markerID":"old","seen":["u1","u2"],"counted":["u2"]}"#.utf8)
let legacy = try JSONDecoder().decode(ContextTurnLedger.self, from: legacyJSON)
check("legacy ledger remains decodable", legacy.counted == Set(["u2"]))
print("\(failures) failure(s); pure policy tests")
exit(failures == 0 ? 0 : 1)
