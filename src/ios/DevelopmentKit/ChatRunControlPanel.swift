import SwiftUI

@MainActor struct ChatRunControlPanel: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject private var execution = ChatExecutionControl.shared
    @ObservedObject private var jobs = AgentJobRegistry.shared
    @ObservedObject private var slots = SessionConcurrencyManager.shared
    @ObservedObject private var connection = ChatSessionConnectionStatus.shared
    @Environment(\.dismiss) private var dismiss

    private var sessionID: String { vm.executionControlSessionID }
    private var snapshot: ChatRunStatusSnapshot { ChatRunStatusMetrics.snapshot(vm: vm) }
    private var pendingBatch: ChatExecutionControl.PendingBatch? { execution.pendingBatches[sessionID] }
    private var childJobs: [AgentJob] { jobs.activeChildren(parent: sessionID) }
    private var queuedDelegations: [AgentJobRegistry.QueuedDelegation] {
        jobs.queuedDelegations.filter { $0.parentSessionId == sessionID }
    }

    /// Use only non-queued user input as the turn boundary. `toolPreviewBlocks`
    /// already omits compacted history; intersecting IDs avoids showing old turns.
    private var currentTurnTools: [AssistantBlock] {
        let start = vm.messages.lastIndex {
            $0.role == .user && !$0.isQueued && !$0.isInternalBridge && !$0.isCompactedHistory
        }
        let turnIDs = Set(vm.messages.dropFirst(start.map { $0 + 1 } ?? vm.messages.count)
            .filter { $0.role == .assistant && !$0.isCompactedHistory }
            .flatMap(\.blocks).filter { $0.toolStatus != nil }.map(\.id))
        return vm.toolPreviewBlocks.filter { turnIDs.contains($0.id) }
    }

    var body: some View {
        NavigationView {
            List {
                overviewSection
                executionSection
                thinkingSection
                toolsSection
                agentsSection
                permissionsSection
                compactionSection
            }
            .navigationTitle("运行控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
    }

    private var overviewSection: some View {
        Section("本轮概览") {
            HStack {
                Label(snapshot.stateTitle, systemImage: stateSymbol)
                Spacer()
                if snapshot.state == .working { ProgressView().scaleEffect(0.85) }
            }
            LabeledContent("工具", value: "\(snapshot.completedTools) / \(snapshot.totalTools) 已结束")
            LabeledContent("上下文占用", value: percent(snapshot.contextFraction))
            LabeledContent("本轮输出 Token", value: snapshot.outputTokens.map(String.init) ?? "暂无数据")
            LabeledContent("输出速度", value: snapshot.tokensPerSecond.map { String(format: "%.1f Token/秒", $0) } ?? "暂无数据")
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let status = connection.status(for: sessionID)
                let longWait = status.phase == .waiting && timeline.date.timeIntervalSince(status.since) >= 30
                LabeledContent("模型连接", value: longWait ? "仍在等待模型响应" : status.detail)
            }
            if let sid = vm.sessionId, let position = slots.suspendedSessions.firstIndex(of: sid) {
                Label("等待运行名额 · 队列第 \(position + 1) 位", systemImage: "hourglass")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("工具结束比例不是整个任务的预计完成百分比；没有数据时不会估算。")
                .font(.caption).foregroundStyle(.secondary)
            if vm.isProcessing {
                Button("停止当前任务", role: .destructive) { vm.cancel(scope: .everything); dismiss() }
            } else if vm.canResume {
                Button("继续任务") { vm.resume(); dismiss() }
            }
        }
    }

    private var executionSection: some View {
        Section("执行方式") {
            Picker("工具执行", selection: Binding(
                get: { execution.mode(for: sessionID) },
                set: { execution.setMode($0, for: sessionID) }
            )) {
                ForEach(ChatExecutionMode.allCases) { mode in
                    Text(modeTitle(mode)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(executionDescription)
                .font(.caption).foregroundStyle(.secondary)
            if let batch = pendingBatch {
                VStack(alignment: .leading, spacing: 8) {
                    Label("等待批准：\(batch.tools.count) 个工具组成的并行批次", systemImage: "hand.raised.fill")
                        .font(.subheadline.weight(.semibold))
                    ForEach(Array(batch.tools.enumerated()), id: \.offset) { entry in
                        Text("• \(entry.element.name)").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("批准执行此并行批次") { execution.approveBatch(for: sessionID) }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var thinkingSection: some View {
        Section("思考档位") {
            Picker("选择方式", selection: Binding(
                get: { execution.thinkingStyle(for: sessionID) },
                set: { execution.setThinkingStyle($0, for: sessionID) }
            )) {
                ForEach(ChatThinkingStyle.allCases) { style in Text(style.title).tag(style) }
            }
            .pickerStyle(.segmented)
            Text(execution.thinkingStyle(for: sessionID) == .userDefault
                 ? "遵循当前会话的用户思考档位；切换只影响后续请求。"
                 : "每次真实模型请求按当前任务选择档位，并按该请求所用模型能力限制；不修改用户设置或在途请求。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var toolsSection: some View {
        Section("本轮工具") {
            if currentTurnTools.isEmpty {
                Text("本轮尚无工具调用") .foregroundStyle(.secondary)
            } else {
                ForEach(currentTurnTools) { block in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: toolSymbol(block.toolStatus))
                            .foregroundStyle(toolColor(block.toolStatus)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(block.toolDescription.isEmpty ? "工具" : block.toolDescription)
                                .font(.subheadline).lineLimit(2)
                            Text(toolStatusTitle(block.toolStatus))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var agentsSection: some View {
        Section("子任务与队列") {
            if childJobs.isEmpty && queuedDelegations.isEmpty {
                Text("当前没有运行中的子任务或排队委派").foregroundStyle(.secondary)
            }
            ForEach(childJobs) { job in
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title).font(.subheadline)
                    Text(job.state.rawValue.capitalized)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(queuedDelegations, id: \.toolUseId) { item in
                Label("等待启动的委派 · \(item.toolUseId.prefix(8))", systemImage: "clock")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var permissionsSection: some View {
        Section("权限说明") {
            Text("执行方式只控制工具的调度方式，不会授予或绕过系统、应用及工具自身的权限与确认要求。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var compactionSection: some View {
        Section("工具次数自动压缩") {
            ToolCountCompactionControls(vm: vm)
            Text("只有模型上下文接近容量上限时触发的自动压缩，仍遵循现有上下文策略。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var stateSymbol: String {
        switch snapshot.state {
        case .working: "arrow.trianglehead.2.clockwise"
        case .waitingForConfirmation: "hand.raised"
        case .failed: "exclamationmark.circle"
        case .idle: "pause.circle"
        }
    }

    private func modeTitle(_ mode: ChatExecutionMode) -> String {
        switch mode {
        case .auto: "自动"
        case .step: "逐批确认"
        case .plan: "计划（不执行）"
        }
    }

    private var executionDescription: String {
        switch execution.mode(for: sessionID) {
        case .auto: "工具批次自动执行；系统和工具本身的确认仍照常生效。"
        case .step: "每次批准会放行当前完整并行批次，不会把并行调用改成串行。"
        case .plan: "生成计划结果，不执行工具；切换方式仅影响后续待处理批次。"
        }
    }

    private func percent(_ value: Double?) -> String { value.map { String(format: "%.0f%%", $0 * 100) } ?? "暂无数据" }

    private func toolStatusTitle(_ status: ToolBlockStatus?) -> String {
        guard let status else { return "未知状态" }
        return switch status {
        case .streaming: "正在生成调用参数"
        case .running: "执行中"
        case .success: "已完成"
        case .failed: "失败"
        case .cancelled: "已取消"
        }
    }

    private func toolSymbol(_ status: ToolBlockStatus?) -> String {
        guard let status else { return "questionmark.circle" }
        return switch status {
        case .streaming, .running: "arrow.trianglehead.2.clockwise"
        case .success: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .cancelled: "minus.circle"
        }
    }

    private func toolColor(_ status: ToolBlockStatus?) -> Color {
        guard let status else { return .secondary }
        return switch status {
        case .streaming, .running: .orange
        case .success: .green
        case .failed: .red
        case .cancelled: .secondary
        }
    }
}
