import SwiftUI

@MainActor struct ChatRunControlPanel: View {
    @ObservedObject var vm: AIChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section("本轮任务") {
                    HStack {
                        Text(vm.isProcessing ? "工作中" : "空闲")
                        Spacer()
                        if vm.isProcessing { ProgressView().scaleEffect(0.85) }
                    }
                    Text("工具栏右侧分母用于自动压缩阈值；批次结束后才会压缩。")
                        .font(.caption).foregroundStyle(.secondary)
                    if vm.isProcessing {
                        Button("停止当前任务", role: .destructive) { vm.stopCurrentCommand(); dismiss() }
                    } else if vm.canResume {
                        Button("继续任务") { vm.resume(); dismiss() }
                    }
                }
                Section("工具次数自动压缩") {
                    ToolCountCompactionControls(vm: vm)
                    Text("只有模型上下文接近容量上限时触发的自动压缩，仍遵循现有上下文策略。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("运行控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.navigationViewStyle(.stack)
    }
}
