import Foundation

enum ToolCountAutomationMode: String, CaseIterable {
    case off, compact90, compact200, compact300

    var threshold: Int? {
        switch self {
        case .off: return nil
        case .compact90: return 90
        case .compact200: return 200
        case .compact300: return 300
        }
    }

    var title: String {
        switch self {
        case .off: return "关闭自动"
        case .compact90: return "每 90 个工具自动压缩"
        case .compact200: return "每 200 个工具自动压缩"
        case .compact300: return "每 300 个工具自动压缩"
        }
    }

    var detail: String {
        self == .off
            ? "不按工具次数触发；上下文接近上限时仍按现有策略处理。"
            : "完整工具批次结束后检查；达到阈值时压缩当前会话并继续任务。"
    }

    static func stored(sessionID: String?) -> Self {
        let defaults = UserDefaults.standard
        if let id = sessionID, let value = defaults.string(forKey: "toolAutomation.mode.\(id)"),
           let mode = Self(rawValue: value) { return mode }
        if let value = defaults.string(forKey: "toolAutomation.defaultMode"),
           let mode = Self(rawValue: value) { return mode }
        // Migrate the older one-boolean preference without changing its meaning.
        return defaults.bool(forKey: "autoCompactEvery90Tools") ? .compact90 : .off
    }
}
