import Foundation

/// Kept under its old name to avoid breaking toolbar callers. Old tool modes
/// are deliberately NOT aliases for conversation rounds.
enum ToolCountAutomationMode: String, CaseIterable {
    case off, tokens, turns

    var title: String {
        switch self {
        case .off: return "关闭自动"
        case .tokens: return "按当前上下文 Token"
        case .turns: return "按完整用户对话轮次"
        }
    }
    var detail: String {
        switch self {
        case .off: return "不启用自定义自动压缩；原生上下文安全保护仍然有效。"
        case .tokens: return "按本次请求的上下文大小检查，不使用累计账单 Token。"
        case .turns: return "一条用户消息到 assistant 正常完成算一轮；工具续传不重复计数。"
        }
    }
    static func stored(sessionID: String?, defaults: UserDefaults = .standard) -> Self {
        let key = sessionID.map { "toolAutomation.mode.\($0)" }
        let value = key.flatMap { defaults.string(forKey: $0) }
            ?? defaults.string(forKey: "toolAutomation.defaultMode")
        if let value, let mode = Self(rawValue: value) { return mode }
        // Unknown/legacy values, including autoCompactEvery90Tools, safely opt out.
        if value != nil || defaults.bool(forKey: "autoCompactEvery90Tools") {
            defaults.set(true, forKey: "contextAutomation.legacyMigrationNotice")
            defaults.set(Self.off.rawValue, forKey: key ?? "toolAutomation.defaultMode")
        }
        return .off
    }
}

/// Published snapshot. Reading this from SwiftUI never measures history.
struct ContextCompactionProgress: Equatable {
    var usedTokens: Int? = nil
    var limitTokens: Int? = nil
    var isEstimated: Bool = true
}

struct ContextAutomationSettings {
    static let defaultTokens = 240_000
    static let defaultTurns = 20
    static func value(_ name: String, sessionID: String?, fallback: Int, defaults: UserDefaults = .standard) -> Int {
        let local = sessionID.flatMap { defaults.object(forKey: "contextAutomation.\(name).\($0)") as? Int }
        let global = defaults.object(forKey: "contextAutomation.default.\(name)") as? Int
        return max(1, local ?? global ?? fallback)
    }
    static func parseTokenWan(_ text: String) -> Int? {
        guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              value.isFinite, value >= 0.0001, value <= 100_000 else { return nil }
        return Int((value * 10_000).rounded())
    }
    static func parseTurns(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...1_000_000).contains(value) else { return nil }
        return value
    }
    static func effectiveLimit(mode: ToolCountAutomationMode, tokens: Int, window: Int?, nativeThreshold: Int?) -> Int? {
        let window = window.flatMap { $0 > 0 ? $0 : nil }
        guard mode == .tokens else { return window }
        let safe = nativeThreshold.flatMap { $0 > 0 ? $0 : nil } ?? window
        return min(max(1, tokens), safe ?? max(1, tokens))
    }
}

/// Completion ledger uses persisted user-message IDs, never assistant/tool count.
/// Legacy transcripts start at zero: their terminal state cannot be inferred safely.
struct ContextTurnLedger: Codable {
    var markerID: String?
    var seen: Set<String> = []
    var counted: Set<String> = []
    // A reset is a checkpoint, not deletion. Returning to an older marker
    // restores its baseline, including successful turns completed since then.
    var baselines: [String: Set<String>] = [:]
    private var baselineKey: String { markerID ?? "__uncompacted__" }

    init() {}
    private enum CodingKeys: String, CodingKey { case markerID, seen, counted, baselines }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        markerID = try c.decodeIfPresent(String.self, forKey: .markerID)
        seen = try c.decodeIfPresent(Set<String>.self, forKey: .seen) ?? []
        counted = try c.decodeIfPresent(Set<String>.self, forKey: .counted) ?? []
        baselines = try c.decodeIfPresent([String: Set<String>].self, forKey: .baselines) ?? [:]
        if baselines[baselineKey] == nil { baselines[baselineKey] = seen.subtracting(counted) }
    }
    mutating func complete(userID: String) {
        if seen.insert(userID).inserted { counted.insert(userID) }
    }
    mutating func reset(markerID: String?) {
        if baselines[baselineKey] == nil { baselines[baselineKey] = seen.subtracting(counted) }
        self.markerID = markerID
        if baselines[baselineKey] == nil { baselines[baselineKey] = seen }
        counted = seen.subtracting(baselines[baselineKey] ?? [])
    }
    mutating func reconcile(validIDs: Set<String>) {
        seen.formIntersection(validIDs)
        counted.formIntersection(validIDs)
        for key in Array(baselines.keys) { baselines[key]?.formIntersection(validIDs) }
    }
}
