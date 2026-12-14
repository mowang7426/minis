import SwiftUI

/// Read-only context occupancy, separate from cumulative billable usage.
/// The shared snapshot is refreshed by request/compaction boundaries, not by body.
@MainActor
struct ChatContextProgressBar: View {
    @ObservedObject var vm: AIChatViewModel
    @State private var showsExplanation = false

    private var snapshot: ContextCompactionProgress { vm.contextCompactionProgress }
    private var fraction: Double? {
        guard let used = snapshot.usedTokens, let limit = snapshot.limitTokens, limit > 0 else { return nil }
        return Double(used) / Double(limit)
    }
    private var tint: Color {
        guard let fraction else { return .secondary }
        return fraction >= 0.95 ? .red : fraction >= 0.8 ? .orange : .green
    }
    private var amount: String {
        guard let used = snapshot.usedTokens else { return "未知" }
        let prefix = snapshot.isEstimated ? "≈" : ""
        return prefix + String(format: "%.1fk", Double(used) / 1000)
    }
    private var percentage: String {
        guard let fraction else { return "—" }
        return String(format: "%.0f%%", min(fraction, 999) * 100)
    }
    private var explanation: String {
        let limit = snapshot.limitTokens.map { String(format: "%.1f 万 Token", Double($0) / 10000) } ?? "未知"
        return "当前上下文：\(amount) Token。进度基准：\(limit)。Token 模式以自定义触发阈值与模型安全上限中的较小值为基准；其他模式以模型上下文窗口为基准。≈ 表示本机估算，不是累计账单用量。中转站实际限制可能低于模型标称窗口，工具结果和新增消息也可能使上下文突然增长，请为阈值预留余量。"
    }

    var body: some View {
        Button { showsExplanation = true } label: {
            HStack(spacing: 9) {
                Text("上下文").font(.system(size: 11, weight: .medium))
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.16))
                        Capsule().fill(tint)
                            .frame(width: geometry.size.width * CGFloat(min(max(fraction ?? 0, 0), 1)))
                    }
                }
                .frame(minWidth: 24, maxWidth: .infinity)
                .frame(height: 4)
                Text("\(percentage) · \(amount)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.bottom, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("上下文使用量")
        .accessibilityValue("\(percentage)，\(amount) Token")
        .accessibilityHint("点按查看进度基准及估算说明")
        .alert("上下文用量", isPresented: $showsExplanation) {
            Button("知道了", role: .cancel) {}
        } message: { Text(explanation) }
    }
}
