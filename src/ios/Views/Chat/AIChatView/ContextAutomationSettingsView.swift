import SwiftUI

@MainActor
struct ContextAutomationSettingsView: View {
    @ObservedObject var vm: AIChatViewModel
    let onDone: () -> Void
    @State private var mode: ToolCountAutomationMode = .off
    @State private var tokenWan = "24"
    @State private var turns = "20"
    @State private var loaded = false

    private var tokensValue: Int? { ContextAutomationSettings.parseTokenWan(tokenWan.replacingOccurrences(of: "，", with: ".").replacingOccurrences(of: ",", with: ".")) }
    private var turnsValue: Int? { ContextAutomationSettings.parseTurns(turns) }
    private var valid: Bool {
        mode == .off || (mode == .tokens ? tokensValue != nil : turnsValue != nil)
    }
    private func save() {
        vm.setContextAutomationThresholds(tokens: tokensValue ?? vm.contextTokenThreshold,
                                          turns: turnsValue ?? vm.contextTurnThreshold)
        vm.setToolAutomationMode(mode)
        onDone()
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("触发方式 · 二选一")) {
                    ForEach(ToolCountAutomationMode.allCases, id: \.rawValue) { option in
                        Button { mode = option } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(option.title).foregroundStyle(.primary)
                                    Text(option.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if mode == option { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                            }
                        }
                        .accessibilityValue(mode == option ? "已选中" : "未选中")
                    }
                }
                if mode == .tokens {
                    Section(header: Text("Token 触发阈值"), footer: Text("1 万 = 10,000 Token，支持小数。如果中转站约 27 万就停止，建议设为 24 万或更低，给新输入、工具结果和估算误差留出余量。模型原生安全保护可能更早触发。")) {
                        HStack {
                            Text("上下文达到")
                            TextField("24", text: $tokenWan)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                .accessibilityLabel("Token 阈值，单位万")
                            Text("万 Token").foregroundStyle(.secondary)
                        }
                        if tokensValue == nil { Text("请输入有效正数（最多 100000 万）。").font(.caption).foregroundStyle(.red) }
                    }
                }
                if mode == .turns {
                    Section(header: Text("完整对话轮次"), footer: Text("你发一条消息，AI 正常完成回复算一轮。期间多次工具调用不重复计数，失败或取消不计完成轮次。成功压缩后重新计数；旧版历史从升级后的新完成轮次开始统计。")) {
                        HStack {
                            Text("每完成")
                            TextField("20", text: $turns)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                                .accessibilityLabel("对话轮次阈值")
                            Text("轮").foregroundStyle(.secondary)
                        }
                        Text("当前已完成：\(vm.completedContextTurns) 轮")
                            .font(.caption).foregroundStyle(.secondary)
                        if turnsValue == nil { Text("请输入 1 至 1000000 的整数。").font(.caption).foregroundStyle(.red) }
                    }
                }
                Section {
                    Text("仅在下一次模型请求前或完整工具批次结束后安全压缩，不中断正在运行的工具。工具栏的工具数继续保留显示，但不再作为触发条件。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if UserDefaults.standard.bool(forKey: "contextAutomation.legacyMigrationNotice") {
                        Text("旧版按 90／200／300 个工具触发的设置已停用，请重新选择 Token 或对话轮次；不会把工具次数当作对话轮次。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button("立即手动压缩") { vm.requestToolbarCompaction(); onDone() }
                        .disabled(vm.isCompacting || vm.toolCountManualCompactPending)
                }
            }
            .navigationTitle("自动压缩")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: onDone) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(!valid || vm.isCompacting) }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                vm.loadContextAutomationSettings()
                // Ledger reconciliation belongs to the completed history-load
                // path. Opening settings during load must never erase saved turns.
                mode = vm.toolAutomationMode
                tokenWan = String(format: "%g", Double(vm.contextTokenThreshold) / 10000)
                turns = String(vm.contextTurnThreshold)
            }
        }.navigationViewStyle(.stack)
    }
}
