import Foundation
import SwiftUI

/// Tool counts remain display-only; automation uses context Token/complete turns.
extension AIChatViewModel {
    func loadContextAutomationSettings() {
        contextTokenThreshold = ContextAutomationSettings.value("tokens", sessionID: sessionId, fallback: ContextAutomationSettings.defaultTokens)
        contextTurnThreshold = ContextAutomationSettings.value("turns", sessionID: sessionId, fallback: ContextAutomationSettings.defaultTurns)
    }

    func setContextAutomationThresholds(tokens: Int, turns: Int) {
        contextTokenThreshold = max(1, tokens)
        contextTurnThreshold = max(1, turns)
        for (key, value) in [("tokens", contextTokenThreshold), ("turns", contextTurnThreshold)] {
            UserDefaults.standard.set(value, forKey: "contextAutomation.default.\(key)")
            if let sessionId { UserDefaults.standard.set(value, forKey: "contextAutomation.\(key).\(sessionId)") }
        }
        resetToolCountCompactionSuppression()
        publishContextCompactionProgress(usedTokens: contextCompactionProgress.usedTokens, isEstimated: contextCompactionProgress.isEstimated)
    }

    func publishContextCompactionProgress(usedTokens: Int?, isEstimated: Bool) {
        let policy = currentContextPolicy()
        let limit = ContextAutomationSettings.effectiveLimit(mode: toolAutomationMode, tokens: contextTokenThreshold,
            window: currentModelContextWindow, nativeThreshold: policy?.policy.compactThreshold)
        let next = ContextCompactionProgress(usedTokens: usedTokens, limitTokens: limit, isEstimated: isEstimated)
        if next != contextCompactionProgress { contextCompactionProgress = next }
    }

    func restoreContextTurnLedger() {
        guard let sessionId else { return }
        if contextTurnLedgerSessionID != sessionId {
            contextTurnLedger = UserDefaults.standard.data(forKey: "contextAutomation.turnLedger.\(sessionId)")
                .flatMap { try? JSONDecoder().decode(ContextTurnLedger.self, from: $0) } ?? ContextTurnLedger()
            contextTurnLedgerSessionID = sessionId
        }
        if contextTurnLedger.markerID != cachedLatestMarker?.id {
            contextTurnLedger.reset(markerID: cachedLatestMarker?.id)
        }
        // Deletion/revert must not keep counting messages absent from this history.
        let validIDs = Set(agentHistory.compactMap(\.dbMessageId))
        contextTurnLedger.reconcile(validIDs: validIDs)
        completedContextTurns = contextTurnLedger.counted.count
        saveContextTurnLedger()
    }

    func saveContextTurnLedger() {
        guard let sessionId, let data = try? JSONEncoder().encode(contextTurnLedger) else { return }
        UserDefaults.standard.set(data, forKey: "contextAutomation.turnLedger.\(sessionId)")
    }

    /// Call only at an actual successful assistant terminal event, before queue injection.
    func recordCompletedContextTurn(userID: String?, assistantID: String) async {
        guard !isHelper, !userDidCancel, !Task.isCancelled,
              let sessionId, let id = userID,
              let user = await ChatStore.shared.loadSingleMessage(id: id),
              user.sessionId == sessionId, user.role == .user, !user.isInternalBridge,
              let reply = await ChatStore.shared.loadSingleMessage(id: assistantID),
              reply.sessionId == sessionId, reply.role == .assistant, reply.errorInfo == nil,
              !userDidCancel, !Task.isCancelled, self.sessionId == sessionId else { return }
        restoreContextTurnLedger()
        contextTurnLedger.complete(userID: id)
        completedContextTurns = contextTurnLedger.counted.count
        saveContextTurnLedger()
    }

    /// UI-backed user anchors exclude tool results and hidden continuation rows.
    /// Capture before awaiting persistence or injecting another queued turn.
    func currentContextTurnUserID() -> String? {
        let lastRequest = agentHistory.last(where: { message in
            if Self.isRealUserText(message) { return true }
            return message.role == .user && message.parts.contains(where: {
                if case .text(let text) = $0 {
                    return AgentCallback.isCallbackText(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        || RawMessage.isInternalUserNudgeText(text)
                }
                return false
            })
        })
        // A callback/scheduled envelope alone is not completion of the older
        // user's task. A hidden resume nudge explicitly returns to that task.
        if let lastRequest, lastRequest.parts.contains(where: {
            if case .text(let text) = $0 { return AgentCallback.isCallbackText(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return false
        }) { return nil }
        for user in messages.reversed() where user.role == .user && !user.isQueued {
            guard let anchor = user.historyAnchorId,
                  let entry = agentHistory.last(where: { $0.anchorId == anchor }),
                  Self.isRealUserText(entry) else { continue }
            return entry.dbMessageId
        }
        return nil
    }

    /// The common successful marker install covers manual, native and optional compaction.
    func resetContextTurnsAfterCompaction() {
        restoreContextTurnLedger()
        contextTurnLedger.reset(markerID: cachedLatestMarker?.id)
        completedContextTurns = 0
        saveContextTurnLedger()
        resetToolCountCompactionSuppression()
    }

    var contextAutomationThresholdReached: Bool {
        switch toolAutomationMode {
        case .off: return false
        case .tokens:
            guard let used = contextCompactionProgress.usedTokens, let limit = contextCompactionProgress.limitTokens else { return false }
            return used >= limit
        case .turns: return completedContextTurns >= contextTurnThreshold
        }
    }

    /// Never dispatch an estimated-over-threshold request after a failed/ineffective
    /// optional Token compaction. Explicit off/mode edit/manual retry releases the gate.
    func enforceContextAutomationSendLimit() throws {
        if !isHelper, toolAutomationMode == .tokens, contextAutomationThresholdReached {
            throw NSError(domain: "ContextAutomation", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "当前上下文仍达到 Token 自动压缩阈值，已暂停发送以避免中转超限。消息已保留；请手动压缩、调整阈值或关闭此策略后重试。"])
        }
    }
    var toolPreviewBlocks: [AssistantBlock] {
        messages.filter { $0.role == .assistant && !$0.isCompactedHistory }
            .flatMap { $0.blocks.filter { $0.toolStatus != nil } }
    }

    var activeToolPreviewCount: Int { toolPreviewBlocks.count }

    var totalToolCount: Int {
        messages.filter { $0.role == .assistant }
            .reduce(0) { $0 + $1.blocks.filter { $0.toolStatus != nil }.count }
    }

    var toolCountAutomaticCompactionSuppressed: Bool {
        get {
            guard let sessionId else { return toolCountCompactionSkipNotice != nil }
            return UserDefaults.standard.bool(forKey: "toolAutomation.skippedAfterFailure.\(sessionId)")
        }
        set {
            if let sessionId {
                UserDefaults.standard.set(newValue, forKey: "toolAutomation.skippedAfterFailure.\(sessionId)")
                if !newValue { UserDefaults.standard.removeObject(forKey: "toolAutomation.skipDiagnostic.\(sessionId)") }
            }
            if !newValue { toolCountCompactionSkipNotice = nil }
        }
    }

    var toolCountCompactionStatusNotice: String? {
        let current: String
        if let toolCountCompactionSkipNotice { current = toolCountCompactionSkipNotice }
        else if toolCountAutomaticCompactionSuppressed, let sessionId,
                let saved = UserDefaults.standard.string(forKey: "toolAutomation.skipDiagnostic.\(sessionId)") { current = saved }
        else if toolCountAutomaticCompactionSuppressed {
            current = "此前工具次数压缩未完成；本会话已跳过后续自动压缩，原有会话和工具结果已保留。"
        } else { return nil }
        if dismissedToolCountDiagnostic == current { return nil }
        if let sessionId, UserDefaults.standard.string(forKey: "toolAutomation.dismissedDiagnostic.\(sessionId)") == current { return nil }
        return current
    }

    func dismissToolCountCompactionNotice() {
        guard let sessionId, let text = toolCountCompactionStatusNotice else { return }
        dismissedToolCountDiagnostic = text
        UserDefaults.standard.set(text, forKey: "toolAutomation.dismissedDiagnostic.\(sessionId)")
    }

    func preserveToolCountCompactionDiagnostic() {
        guard let sessionId, let text = toolCountCompactionSkipNotice else { return }
        UserDefaults.standard.set(text, forKey: "toolAutomation.skipDiagnostic.\(sessionId)")
    }

    func resetToolCountCompactionSuppression() {
        toolCountAutomaticCompactionSuppressed = false
        dismissedToolCountDiagnostic = nil
        if let sessionId { UserDefaults.standard.removeObject(forKey: "toolAutomation.dismissedDiagnostic.\(sessionId)") }
    }

    func setToolAutomationMode(_ mode: ToolCountAutomationMode) {
        resetToolCountCompactionSuppression()
        toolAutomationMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "toolAutomation.defaultMode")
        if let sessionId { UserDefaults.standard.set(mode.rawValue, forKey: "toolAutomation.mode.\(sessionId)") }
        publishContextCompactionProgress(usedTokens: contextCompactionProgress.usedTokens, isEstimated: contextCompactionProgress.isEstimated)
    }

    func requestToolbarCompaction() {
        guard !isCompacting else { return }
        resetToolCountCompactionSuppression()
        if isProcessing {
            toolCountManualCompactPending = true
            transientNotice = "已安排手动压缩；当前工具批次完成后执行。"
        } else {
            compactAll()
        }
    }

    /// Called after a complete assistant/tool batch, never while a tool is running.
    /// This threshold is independent of the existing context-window compaction policy.
    func compactToolCountBoundaryIfNeeded() async throws -> Bool {
        guard !isCompacting, !isHelper else { return false }
        publishMeasuredContextUsage()
        guard toolCountManualCompactPending
                || (!toolCountAutomaticCompactionSuppressed && contextAutomationThresholdReached)
        else { return false }
        try Task.checkCancellation()
        if userDidCancel { throw CancellationError() }
        guard let anchor = messages.last(where: {
            $0.role != .compactDivider && $0.role != .systemInfo && !$0.isCompactedHistory
        })?.id else { return false }

        chatRunMetrics.observeTools(toolPreviewBlocks)
        toolCountManualCompactPending = false
        let previous = cachedLatestMarker?.id
        let measuredBefore = contextCompactionProgress.usedTokens ?? 0
        await compactBefore(anchor, allowDuringProcessing: true)
        try Task.checkCancellation()
        if userDidCancel { throw CancellationError() }
        guard cachedLatestMarker?.id != previous else {
            toolCountAutomaticCompactionSuppressed = true
            let diagnostic = messages.last(where: { $0.role == .systemInfo && $0.content.localizedCaseInsensitiveContains("compaction") })?.content
                ?? "摘要标记未更新；原始会话未删除。可检查会话中的压缩状态行或重试。"
            let disposition = toolAutomationMode == .tokens
                ? "若当前上下文仍达到 Token 阈值，将暂停下一次请求。"
                : "任务将按原流程继续。"
            toolCountCompactionSkipNotice = "自动压缩未完成，已跳过本会话后续自动压缩。\(disposition)可手动压缩或重选模式后重试。\n\n诊断详情：\n\(diagnostic)"
            preserveToolCountCompactionDiagnostic()
            clearCompactStatusRows()
            transientNotice = "已跳过自动压缩，保留当前会话。"
            return false
        }
        resetToolCountCompactionSuppression()
        publishMeasuredContextUsage()
        if toolAutomationMode == .tokens, contextAutomationThresholdReached,
           (contextCompactionProgress.usedTokens ?? 0) >= measuredBefore {
            toolCountAutomaticCompactionSuppressed = true
            toolCountCompactionSkipNotice = "摘要已保存，但当前任务与附件保留后上下文未缩小；已暂停重复自动压缩。若仍达到 Token 阈值，将暂停下一次请求。请调整阈值、手动压缩或关闭策略后重试。"
            preserveToolCountCompactionDiagnostic()
        }
        return true
    }
}

@MainActor struct ToolCountCompactionControls: View {
    @ObservedObject var vm: AIChatViewModel
    @State private var showModes = false

    var body: some View {
        HStack(spacing: 3) {
            Button { showModes = true } label: {
                Text("自动").foregroundStyle(vm.toolAutomationMode == .off ? ChatColors.secondaryText : Color.orange)
            }
            .disabled(vm.isCompacting)
            .accessibilityLabel("自动压缩：\(vm.toolAutomationMode.title)")
            .sheet(isPresented: $showModes) {
                ContextAutomationSettingsView(vm: vm) { showModes = false }
            }
            Text("/").foregroundStyle(ChatColors.secondaryText)
            Button("手动") { vm.requestToolbarCompaction() }
                .foregroundStyle(ChatColors.secondaryText)
                .disabled(vm.isCompacting || vm.toolCountManualCompactPending)
                .accessibilityLabel("手动压缩一次")
        }
        .font(.system(size: 10))
        .buttonStyle(.plain)
        .fixedSize()
    }
}
