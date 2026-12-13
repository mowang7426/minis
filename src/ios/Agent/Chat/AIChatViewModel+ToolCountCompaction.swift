import Foundation
import SwiftUI

/// Threshold checks use the same active, visible tool blocks as FloatingToolBar.
extension AIChatViewModel {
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
        guard !isCompacting, !isHelper,
              toolCountManualCompactPending
                || (!toolCountAutomaticCompactionSuppressed
                    && (toolAutomationMode.threshold.map { activeToolPreviewCount >= $0 } ?? false))
        else { return false }
        try Task.checkCancellation()
        if userDidCancel { throw CancellationError() }
        guard let anchor = messages.last(where: {
            $0.role != .compactDivider && $0.role != .systemInfo && !$0.isCompactedHistory
        })?.id else { return false }

        chatRunMetrics.observeTools(toolPreviewBlocks)
        toolCountManualCompactPending = false
        let previous = cachedLatestMarker?.id
        await compactBefore(anchor, allowDuringProcessing: true)
        try Task.checkCancellation()
        if userDidCancel { throw CancellationError() }
        guard cachedLatestMarker?.id != previous else {
            toolCountAutomaticCompactionSuppressed = true
            let diagnostic = messages.last(where: { $0.role == .systemInfo && $0.content.localizedCaseInsensitiveContains("compaction") })?.content
                ?? "摘要标记未更新；原始会话未删除。可检查会话中的压缩状态行或重试。"
            toolCountCompactionSkipNotice = "工具次数自动压缩未完成，已跳过本会话后续自动压缩。任务将按原流程继续；可手动压缩或重选模式后重试。\n\n诊断详情：\n\(diagnostic)"
            preserveToolCountCompactionDiagnostic()
            clearCompactStatusRows()
            transientNotice = "已跳过自动压缩，保留当前会话。"
            return false
        }
        resetToolCountCompactionSuppression()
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
                NavigationView {
                    List {
                        ForEach(ToolCountAutomationMode.allCases, id: \.rawValue) { mode in
                            Button {
                                vm.setToolAutomationMode(mode)
                                showModes = false
                            } label: {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(mode.title).foregroundStyle(.primary)
                                        Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if vm.toolAutomationMode == mode { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                        }
                        Section {
                            Text("工具栏显示当前未压缩工具数。压缩只在完整工具批次结束后执行，不会中断正在运行的工具。")
                                .font(.footnote).foregroundStyle(.secondary)
                            Text("当前：\(vm.activeToolPreviewCount) 个未压缩工具；会话累计：\(vm.totalToolCount) 个")
                                .font(.footnote).monospacedDigit()
                            Button("立即手动压缩") {
                                vm.requestToolbarCompaction()
                                showModes = false
                            }.disabled(vm.isCompacting)
                        }
                    }
                    .navigationTitle("自动压缩")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showModes = false } } }
                }.navigationViewStyle(.stack)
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
