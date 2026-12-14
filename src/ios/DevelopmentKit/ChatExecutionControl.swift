import Foundation
import Combine

/// Tool scheduling only. Native permission/confirmation checks remain downstream.
enum ChatExecutionMode: String, CaseIterable, Identifiable {
    case auto, step, plan
    var id: String { rawValue }
}

enum ChatThinkingStyle: String, CaseIterable, Identifiable {
    case userDefault, automatic
    var id: String { rawValue }
    var title: String { self == .userDefault ? "用户默认" : "按任务自动" }
}

@MainActor
final class ChatExecutionControl: ObservableObject {
    static let shared = ChatExecutionControl()
    enum BatchDecision { case automatic, approved(UUID), plan }
    struct PendingBatch: Identifiable {
        let id: UUID
        let sessionID: String
        let tools: [(id: String, name: String)]
    }
    private struct Waiter {
        let batch: PendingBatch
        let continuation: CheckedContinuation<BatchDecision, Error>
    }
    @Published private(set) var modes: [String: ChatExecutionMode] = [:]
    @Published private(set) var thinkingStyles: [String: ChatThinkingStyle] = [:]
    @Published private(set) var pendingBatches: [String: PendingBatch] = [:]
    @Published private(set) var runningBatches = Set<String>()
    private var waiters: [String: Waiter] = [:]
    private var activeTickets: [String: UUID] = [:]
    private var cancelled = Set<String>()
    private init() {}

    func mode(for sessionID: String) -> ChatExecutionMode { modes[sessionID] ?? .auto }
    func thinkingStyle(for sessionID: String) -> ChatThinkingStyle { thinkingStyles[sessionID] ?? .userDefault }
    func setThinkingStyle(_ style: ChatThinkingStyle, for sessionID: String) { thinkingStyles[sessionID] = style }

    /// Compute only for a real agent request attempt. User-default retains the
    /// exact persisted level; automatic never mutates inference configuration.
    func requestThinkingLevel(sessionID: String, entry: ModelEntry?, messages: [AgentMessage], userLevel: ThinkingLevel) -> ThinkingLevel {
        guard thinkingStyle(for: sessionID) == .automatic else { return userLevel }
        guard let entry else { return userLevel }
        let levels = entry.selectableThinkingLevels.sorted()
        guard entry.model.supportsReasoning != false, entry.effectiveMaxThinkingLevel != .off, !levels.isEmpty else { return .off }
        let recentParts = messages.suffix(8).flatMap(\.parts)
        let failed = recentParts.contains { if case .toolResult(_, _, _, let isError, _, _, _, _, _) = $0 { return isError }; return false }
        let toolCount = recentParts.filter { if case .toolUse = $0 { return true }; return false }.count
        let currentTaskText = messages.last(where: { $0.role == .user && $0.parts.contains { if case .text = $0 { return true }; return false } })?.parts
        let task = currentTaskText?
            .compactMap { if case .text(let text) = $0 { return text }; return nil }
            .joined(separator: " ").lowercased() ?? ""
        let complex = task.count > 900 || ["调试", "架构", "重构", "并发", "推导", "证明", "迁移", "排查", "debug", "refactor", "architecture", "migration", "race condition", "prove"].contains(where: task.contains)
        let target: ThinkingLevel = failed || complex ? .high : (toolCount > 0 || task.count > 180 ? .medium : .low)
        let selected = levels.last(where: { $0 <= target }) ?? levels[0]
        return min(selected, entry.effectiveMaxThinkingLevel)
    }

    func setMode(_ mode: ChatExecutionMode, for sessionID: String) {
        modes[sessionID] = mode
        guard let waiter = waiters.removeValue(forKey: sessionID) else { return }
        pendingBatches.removeValue(forKey: sessionID)
        if mode == .plan { waiter.continuation.resume(returning: .plan) }
        else if mode == .auto { waiter.continuation.resume(returning: .automatic) }
        else { waiters[sessionID] = waiter; pendingBatches[sessionID] = waiter.batch }
    }

    /// One approval releases exactly this complete batch; TaskGroup remains responsible for parallelism.
    func approveBatch(for sessionID: String) {
        guard !runningBatches.contains(sessionID), !cancelled.contains(sessionID),
              let waiter = waiters.removeValue(forKey: sessionID) else { return }
        runningBatches.insert(sessionID)
        activeTickets[sessionID] = waiter.batch.id
        pendingBatches.removeValue(forKey: sessionID)
        waiter.continuation.resume(returning: .approved(waiter.batch.id))
    }

    func waitForBatch(sessionID: String, tools: [(id: String, name: String)]) async throws -> BatchDecision {
        try Task.checkCancellation()
        guard !cancelled.contains(sessionID) else { throw CancellationError() }
        switch mode(for: sessionID) {
        case .auto: return .automatic
        case .plan: return .plan
        case .step: break
        }
        let batch = PendingBatch(id: UUID(), sessionID: sessionID, tools: tools)
        let decision: BatchDecision = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled, !cancelled.contains(sessionID), mode(for: sessionID) == .step,
                      waiters[sessionID] == nil else {
                    continuation.resume(throwing: CancellationError()); return
                }
                waiters[sessionID] = Waiter(batch: batch, continuation: continuation)
                pendingBatches[sessionID] = batch
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(sessionID: sessionID, batchID: batch.id) }
        }
        try Task.checkCancellation()
        guard !cancelled.contains(sessionID) else { throw CancellationError() }
        return decision
    }

    func finishBatch(_ ticket: UUID?, sessionID: String) {
        guard let ticket, activeTickets[sessionID] == ticket else { return }
        activeTickets.removeValue(forKey: sessionID)
        runningBatches.remove(sessionID)
    }

    func promoteDraftSession(draftID: String, to sessionID: String) {
        if modes[sessionID] == nil, let mode = modes[draftID] { modes[sessionID] = mode }
        if thinkingStyles[sessionID] == nil, let style = thinkingStyles[draftID] { thinkingStyles[sessionID] = style }
        modes.removeValue(forKey: draftID)
        thinkingStyles.removeValue(forKey: draftID)
        // No stale session cancellation should be cleared during draft promotion;
        // the new session's run loop owns its own beginRun transition.
        // Deliberately do not move waiters, pending UI approval, or active permits.
        cancelPending(for: draftID)
    }

    /// Stop immediately resumes suspended approval waits and blocks further starts until beginRun.
    func cancelPending(for sessionID: String) {
        cancelled.insert(sessionID)
        pendingBatches.removeValue(forKey: sessionID)
        if let waiter = waiters.removeValue(forKey: sessionID) {
            waiter.continuation.resume(throwing: CancellationError())
        }
    }
    func beginRun(for sessionID: String) { cancelled.remove(sessionID) }
    func finishRun(for sessionID: String) {
        // Waiter cleanup is owned by the continuation cancellation handler;
        // Stop calls cancelPending directly. Avoid canceling another overlapping run.
    }
    private func cancelWaiter(sessionID: String, batchID: UUID) {
        guard let waiter = waiters[sessionID], waiter.batch.id == batchID else { return }
        waiters.removeValue(forKey: sessionID)
        pendingBatches.removeValue(forKey: sessionID)
        waiter.continuation.resume(throwing: CancellationError())
    }
}

extension AIChatViewModel {
    /// Draft VMs have their own stable identity until promoted; permits are never migrated.
    var executionControlSessionID: String { sessionId ?? "execution-draft-\(vmInstanceId)" }
}
