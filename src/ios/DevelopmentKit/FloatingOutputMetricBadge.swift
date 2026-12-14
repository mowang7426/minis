import SwiftUI

/// A compact presentation surface. It never appends messages, sends scroll
/// commands, or owns a request. Health only describes observed model traffic.
@MainActor struct FloatingOutputMetricBadge: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject private var connection = ChatSessionConnectionStatus.shared
    @AppStorage(ChatRunOutputPreferences.tokensVisibleKey) private var tokensVisible = true
    @AppStorage(ChatRunOutputPreferences.speedVisibleKey) private var speedVisible = true
    @AppStorage(ChatRunOutputPreferences.placementKey) private var placement = ChatRunOutputPreferences.Placement.tokensInBadge.rawValue
    @ScaledMetric(relativeTo: .caption) private var badgeHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var globeSize: CGFloat = 13

    private var showsTokens: Bool {
        ChatRunOutputPreferences.Placement(rawValue: placement) != .speedInBadge
    }
    private var metricVisible: Bool { showsTokens ? tokensVisible : speedVisible }
    private func color(_ phase: ChatSessionConnectionStatus.Phase) -> Color {
        switch phase {
        case .connected: return .green
        case .retrying: return .orange
        case .failed: return .red
        case .waiting, .idle: return .secondary
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let snapshot = ChatRunStatusMetrics.snapshot(vm: vm)
            if vm.isProcessing || snapshot.outputTokens != nil {
                let state = connection.status(for: vm.executionControlSessionID)
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: "globe")
                        .font(.system(size: globeSize, weight: .regular))
                        .foregroundStyle(color(state.phase))
                        .accessibilityLabel("模型连接，" + state.detail)
                    if metricVisible {
                        HStack(spacing: 5) {
                            if showsTokens {
                                Text((snapshot.outputTokens ?? 0).formatted()).monospacedDigit()
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 11, weight: .medium))
                            } else {
                                Text(snapshot.tokensPerSecond.map { String(format: "%.1f tok/s", $0) } ?? "— tok/s")
                                    .monospacedDigit()
                            }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(minHeight: badgeHeight)
                        .background {
                            Capsule().fill(.ultraThinMaterial)
                                .environment(\.colorScheme, .dark)
                                .overlay(Capsule().fill(Color.black.opacity(0.18)))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                        }
                        .clipShape(Capsule())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(showsTokens ? "本轮输出 Token" : "输出速度")
                        .accessibilityValue(showsTokens ? String(snapshot.outputTokens ?? 0) : (snapshot.tokensPerSecond.map { String(format: "%.1f Token/秒", $0) } ?? "暂无数据"))
                    }
                }
                .frame(minHeight: badgeHeight)
                .transaction { $0.animation = nil }
            }
        }
        .allowsHitTesting(false)
    }
}
