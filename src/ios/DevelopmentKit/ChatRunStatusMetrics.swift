import Foundation

/// Snapshot values use nil when the run has no evidence for a metric.
struct ChatRunStatusSnapshot: Equatable {
    enum State: String, Equatable { case working, waitingForConfirmation, failed, idle }
    let state: State
    let completedTools: Int
    let totalTools: Int
    let contextFraction: Double?
    let toolCompletionFraction: Double?
    let addedLines: Int?
    let removedLines: Int?
    let tokensPerSecond: Double?
    let outputTokens: Int?
    let turnDuration: TimeInterval?

    static func formattedDuration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m\(String(format: "%02d", seconds % 60))s" }
        return "\(minutes / 60)h\(String(format: "%02d", minutes % 60))m\(String(format: "%02d", seconds % 60))s"
    }
    var stateKind: State { state }
    var stateTitle: String {
        switch state {
        case .working: "工作中"
        case .waitingForConfirmation: "等待确认"
        case .failed: "失败"
        case .idle: "空闲"
        }
    }
    var toolFraction: Double? { toolCompletionFraction }
    var speedEstimated: Bool { false }
}

/// Run-scoped accounting. We retain actual tool blocks before a compaction can
/// move them into hidden history; unknown code deltas remain nil rather than guessed.
struct ChatRunStatusMetrics {
    private(set) var runID: UUID?
    private(set) var active = false
    private var baselineToolIDs = Set<UUID>()
    private var knownTools: [UUID: AssistantBlock] = [:]
    private var outputBaseline = 0
    private var durationBaseline: TimeInterval = 0
    private var frozenCounts: (completed: Int, total: Int)?
    private var frozenTokens: Int?
    private var frozenSpeed: Double?
    private var turnStartedAt: Date?
    private var frozenTurnDuration: TimeInterval?

    mutating func begin(run: UUID, existingTools: [AssistantBlock], outputTokens: Int, streamDuration: TimeInterval) {
        runID = run
        active = true
        baselineToolIDs = Set(existingTools.map(\.id))
        knownTools.removeAll()
        outputBaseline = outputTokens
        durationBaseline = streamDuration
        frozenCounts = nil
        frozenTokens = nil
        frozenSpeed = nil
        turnStartedAt = Date()
        frozenTurnDuration = nil
    }

    mutating func observeTools(_ blocks: [AssistantBlock]) {
        guard active else { return }
        for block in blocks where !baselineToolIDs.contains(block.id) { knownTools[block.id] = block }
    }

    mutating func finish(outputTokens: Int, streamDuration: TimeInterval, tools: [AssistantBlock]) {
        guard active else { return }
        observeTools(tools)
        let blocks = Array(knownTools.values)
        frozenCounts = (Self.completedCount(blocks), blocks.count)
        let tokens = max(0, outputTokens - outputBaseline)
        let duration = max(0, streamDuration - durationBaseline)
        frozenTokens = tokens > 0 ? tokens : nil
        frozenSpeed = tokens > 0 && duration > 0 ? Double(tokens) / duration : nil
        frozenTurnDuration = turnStartedAt.map { max(0, Date().timeIntervalSince($0)) }
        active = false
    }

    @MainActor func snapshot(vm: AIChatViewModel) -> ChatRunStatusSnapshot {
        let visible = vm.toolPreviewBlocks
        let blocks: [AssistantBlock]
        let counts: (completed: Int, total: Int)
        if let frozenCounts {
            counts = frozenCounts
            blocks = Array(knownTools.values)
        } else if runID != nil {
            var observed = knownTools
            if active {
                for block in visible where !baselineToolIDs.contains(block.id) { observed[block.id] = block }
            }
            blocks = Array(observed.values)
            counts = (Self.completedCount(blocks), blocks.count)
        } else {
            let start = vm.messages.lastIndex { $0.role == .user && !$0.isQueued && !$0.isInternalBridge }
            let ids = Set(vm.messages.dropFirst(start.map { $0 + 1 } ?? vm.messages.count)
                .filter { $0.role == .assistant }.flatMap(\.blocks).map(\.id))
            blocks = visible.filter { ids.contains($0.id) }
            counts = (Self.completedCount(blocks), blocks.count)
        }
        let tokenCount: Int?
        let speed: Double?
        if let frozenCounts {
            _ = frozenCounts
            tokenCount = frozenTokens
            speed = frozenSpeed
        } else if runID != nil {
            let tokens = max(0, vm.sessionStreamOutputTokens - outputBaseline)
            let duration = max(0, vm.sessionStreamDuration - durationBaseline)
            tokenCount = tokens > 0 ? tokens : nil
            speed = tokens > 0 && duration > 0 ? Double(tokens) / duration : nil
        } else {
            tokenCount = nil
            speed = nil
        }
        let state: ChatRunStatusSnapshot.State
        if vm.sessionId.map({ UserAskCenter.shared.hasPendingAsk(inSession: $0) }) == true { state = .waitingForConfirmation }
        else if vm.isProcessing { state = .working }
        else if vm.errorMessage != nil || vm.messages.last(where: { $0.role == .assistant })?.error != nil { state = .failed }
        else { state = .idle }
        let context = vm.contextUsage.flatMap { Self.fraction(used: $0.usedTokens, total: $0.windowTokens) }
        let turnDuration = frozenTurnDuration ?? (active ? turnStartedAt.map { max(0, Date().timeIntervalSince($0)) } : nil)
        return ChatRunStatusSnapshot(state: state, completedTools: counts.completed, totalTools: counts.total,
            contextFraction: context, toolCompletionFraction: Self.fraction(used: counts.completed, total: counts.total),
            addedLines: nil, removedLines: nil, tokensPerSecond: speed, outputTokens: tokenCount,
            turnDuration: turnDuration)
    }

    static func completedCount(_ blocks: [AssistantBlock]) -> Int {
        blocks.reduce(0) { count, block in
            switch block.toolStatus {
            case .success?, .failed?, .cancelled?: count + 1
            case .streaming?, .running?, nil: count
            }
        }
    }

    static func fraction(used: Int, total: Int) -> Double? {
        guard used >= 0, total > 0 else { return nil }
        return min(1, max(0, Double(used) / Double(total)))
    }

    @MainActor static func snapshot(vm: AIChatViewModel) -> ChatRunStatusSnapshot {
        vm.chatRunMetrics.snapshot(vm: vm)
    }
}
