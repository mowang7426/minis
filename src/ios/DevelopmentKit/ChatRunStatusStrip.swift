import SwiftUI

/// Presentation-only settings shared by the status strip and floating badge.
enum ChatRunOutputPreferences {
    static let tokensVisibleKey = "chat.statusStrip.outputTokensVisible"
    static let speedVisibleKey = "chat.statusStrip.outputSpeedVisible"
    static let placementKey = "chat.statusStrip.outputMetricPlacement"
    enum Placement: String { case tokensInBadge, speedInBadge }
}

/// Compact, evidence-based run metrics strip; nil values show a dash, not fake progress.
@MainActor struct ChatRunStatusStrip: View {
    @AppStorage(ChatRunOutputPreferences.tokensVisibleKey) private var tokensVisible = true
    @AppStorage(ChatRunOutputPreferences.speedVisibleKey) private var speedVisible = true
    @AppStorage(ChatRunOutputPreferences.placementKey) private var outputPlacement = ChatRunOutputPreferences.Placement.tokensInBadge.rawValue
    @ObservedObject var vm: AIChatViewModel
    @Environment(\.sizeCategory) private var sizeCategory
    @State private var showDetails = false
    @State private var showControls = false

    private var state: ChatRunStatusSnapshot { ChatRunStatusMetrics.snapshot(vm: vm) }
    private var largeType: Bool { sizeCategory.isAccessibilityCategory }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let snapshot = state
            GeometryReader { geometry in
                Group {
                    if geometry.size.width < 360 || largeType {
                        VStack(spacing: 8) {
                            HStack(spacing: 9) { lightning; counter(snapshot); status(snapshot); Spacer(minLength: 0) }
                            HStack(spacing: 8) { rings(snapshot); changes(snapshot); Spacer(); outputMetric(snapshot) }
                        }
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                    } else {
                        HStack(spacing: 8) {
                            lightning
                            separator
                            counter(snapshot)
                            separator
                            status(snapshot)
                            Spacer(minLength: 3)
                            rings(snapshot)
                            separator
                            changes(snapshot)
                            separator
                            outputMetric(snapshot)
                        }
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 17)
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(height: largeType ? 78 : 44)
            .background {
                Capsule().fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay(Capsule().fill(Color.black.opacity(0.32)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8))
            }
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            .sheet(isPresented: $showDetails) { details }
            .sheet(isPresented: $showControls) { ChatRunControlPanel(vm: vm) }
        }
        .accessibilityElement(children: .contain)
    }

    private var lightning: some View {
        Button { showControls = true } label: {
            Image(systemName: "bolt.fill").font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.yellow).frame(width: 30, height: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("运行与自动压缩控制")
    }

    private var separator: some View { Rectangle().fill(Color.white.opacity(0.24)).frame(width: 1, height: 18) }

    private func counter(_ value: ChatRunStatusSnapshot) -> some View {
        Button { showDetails = true } label: {
            Text("\(value.completedTools)/\(value.totalTools)").monospacedDigit().fixedSize()
        }.buttonStyle(.plain).accessibilityLabel("已结束工具 \(value.completedTools)，共 \(value.totalTools)")
    }

    private func status(_ value: ChatRunStatusSnapshot) -> some View {
        let color: Color
        switch value.stateKind {
        case .working: color = .green
        case .waitingForConfirmation: color = .yellow
        case .failed: color = .red
        case .idle: color = .gray
        }
        return Button { showDetails = true } label: {
            HStack(spacing: 6) { Circle().fill(color).frame(width: 8, height: 8); Text(value.stateTitle).lineLimit(1) }
        }.buttonStyle(.plain).accessibilityLabel("运行状态：" + value.stateTitle)
    }

    private func rings(_ value: ChatRunStatusSnapshot) -> some View {
        HStack(spacing: 6) {
            ring(value.contextFraction, color: .green, label: "上下文占用")
            ring(value.toolFraction, color: .cyan, label: "本轮工具结束比例")
        }
    }

    private func ring(_ fraction: Double?, color: Color, label: String) -> some View {
        Button { showDetails = true } label: {
            ZStack {
                Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.5)
                if let fraction {
                    Circle().trim(from: 0, to: min(1, max(0, fraction)))
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else { Text("—").font(.system(size: 8)) }
            }.frame(width: 19, height: 19)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(fraction.map { String(format: "%.0f%%", $0 * 100) } ?? "暂无数据")
    }

    private func changes(_ value: ChatRunStatusSnapshot) -> some View {
        Button { showDetails = true } label: {
            HStack(spacing: 5) {
                Text(value.addedLines.map { "+\($0)" } ?? "+—")
                Text(value.removedLines.map { "−\($0)" } ?? "−—")
            }.monospacedDigit().fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("可验证代码变更；当前没有完整行数数据")
    }

    private func speed(_ value: ChatRunStatusSnapshot) -> some View {
        Button { showDetails = true } label: {
            Text(value.tokensPerSecond.map { String(format: "%.1f tok/s", $0) } ?? "— tok/s")
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.buttonStyle(.plain).accessibilityLabel("输出速度，\(value.tokensPerSecond.map { String(format: "每秒 %.1f Token", $0) } ?? "暂无数据")")
    }

    private var showsTokensInBadge: Bool {
        ChatRunOutputPreferences.Placement(rawValue: outputPlacement) != .speedInBadge
    }

    @ViewBuilder
    private func outputMetric(_ value: ChatRunStatusSnapshot) -> some View {
        if showsTokensInBadge ? speedVisible : tokensVisible {
            if showsTokensInBadge { speed(value) } else { tokens(value) }
        }
    }

    private func tokens(_ value: ChatRunStatusSnapshot) -> some View {
        Button { showDetails = true } label: {
            Text(value.outputTokens.map { "\($0) ↓" } ?? "— ↓")
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.buttonStyle(.plain).accessibilityLabel("本轮输出 Token 数，\(value.outputTokens.map(String.init) ?? "暂无数据")")
    }

    private var details: some View {
        NavigationView {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let value = state
                List {
                    Section("实际运行状态") {
                        Text(value.stateTitle)
                        Text("本轮工具：已结束 \(value.completedTools) / 共 \(value.totalTools)")
                        Text("工具结束比例不是整个任务的预计完成百分比。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("上下文与输出") {
                        Text("上下文占用：\(percent(value.contextFraction))")
                        Text("工具结束比例：\(percent(value.toolFraction))")
                        Text("本轮输出 Token：\(value.outputTokens.map { String($0) } ?? "暂无数据")")
                        Text("输出速度：\(value.tokensPerSecond.map { String(format: "%.1f Token/秒", $0) } ?? "暂无数据")")
                    }
                    Section("输出显示") {
                        Toggle("显示 Token 数", isOn: $tokensVisible)
                            .disabled(tokensVisible && !speedVisible)
                        Toggle("显示输出速度", isOn: $speedVisible)
                            .disabled(speedVisible && !tokensVisible)
                        Toggle("在徽章显示速度", isOn: Binding(
                            get: { !showsTokensInBadge },
                            set: { outputPlacement = $0 ? ChatRunOutputPreferences.Placement.speedInBadge.rawValue : ChatRunOutputPreferences.Placement.tokensInBadge.rawValue }))
                        Text("Token 数与速度至少保留一项。这里只改变显示，不修改模型、会话或统计数据。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("代码行数") {
                        Text("新增：\(value.addedLines.map(String.init) ?? "暂无可验证数据")")
                        Text("删除：\(value.removedLines.map(String.init) ?? "暂无可验证数据")")
                        Text("只有拿到完整文件前后差异时才显示数字，不根据工具名称猜测。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("运行指标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showDetails = false } } }
        }.navigationViewStyle(.stack)
    }

    private func percent(_ value: Double?) -> String { value.map { String(format: "%.0f%%", $0 * 100) } ?? "暂无数据" }
}
