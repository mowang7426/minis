import SwiftUI

/// Compact model/account strip pinned below the navigation bar. It is a pure
/// presentation surface: provider binding and conversation history stay put.
@MainActor struct ChatTopModelBalanceBar: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject var store: ProviderConfigStore
    @State private var showInlinePicker = false
    @State private var showQuota = false
    @State private var showToday = false

    private var display: SessionModelDisplay {
        SessionModelDisplay(store: store, draftGroupId: vm.initialGroupId, draftEntryId: vm.draftEntryId)
    }
    private var entry: ModelEntry? { vm.resolveCurrentEntry() }
    private var instanceID: String? { entry?.providerInstanceId }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { showInlinePicker = true }) {
                HStack(spacing: 8) {
                    // A model binding is not proof of authentication.
                    Image(systemName: "cpu")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("模型").font(.caption2).foregroundStyle(ChatColors.tertiaryText)
                        Text(display.displayName(for: vm.sessionId))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ChatColors.primaryText)
                            .lineLimit(1).truncationMode(.tail)
                        if let detail = display.resolvedDetail(for: vm.sessionId) {
                            Text("\(detail.providerLabel) · \(detail.modelName)")
                                .font(.system(size: 10)).foregroundStyle(ChatColors.secondaryText)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ChatColors.secondaryText)
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("模型：\(display.displayName(for: vm.sessionId))")
            .accessibilityHint("打开模型选择器")
            .popover(isPresented: $showInlinePicker, arrowEdge: .bottom) {
                NavigationStack {
                    SessionModelPicker(
                        sessionId: vm.sessionId,
                        existingSessionId: { await vm.existingOrPendingSessionId() },
                        onDraftChoice: { vm.chooseModelForDraft($0) },
                        draftGroupId: vm.initialGroupId,
                        draftEntryId: vm.draftEntryId,
                        isInChatPopover: true
                    )
                }
                .frame(width: 360, height: 560)
                .modifier(ModelPickerCompactPopoverAdaptation())
            }

            VStack(spacing: 4) {
                actionPill("余额", symbol: "creditcard") { showQuota = true }
                actionPill("今日", symbol: "chart.bar") { showToday = true }
            }
            .frame(width: 58)
        }
        .frame(maxWidth: 900)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .sheet(isPresented: $showQuota) {
            if let instanceID { QuotaDetailSheet(instanceId: instanceID) }
            else { unavailableSheet("当前模型尚未关联具体供应商账户。") }
        }
        .sheet(isPresented: $showToday) {
            ChatTodaySpendSheet(instanceID: instanceID)
        }
    }

    private func actionPill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "余额" ? "查询当前供应商余额" : "查看今日消耗")
    }

    private func unavailableSheet(_ message: String) -> some View {
        NavigationStack {
            VStack(spacing: 10) {
                Image(systemName: "info.circle").font(.title2).foregroundStyle(.secondary)
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            .padding()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showQuota = false } } }
        }
    }
}

/// Keep the model selector anchored to its button on compact iPhone layouts
/// when supported, rather than adapting the in-chat choice into a full sheet.
private struct ModelPickerCompactPopoverAdaptation: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content
        }
    }
}

/// Today's vendor-reported currency window when available, plus locally recorded
/// tokens for the same provider. Never estimates money from token counts.
@MainActor private struct ChatTodaySpendSheet: View {
    let instanceID: String?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var quota = QuotaStore.shared
    @State private var report: UsageReport?
    @State private var loading = false

    private var dailyMoney: [(String, String, Decimal)] {
        guard let instanceID, let subjectID = quota.subjectId(for: instanceID) else { return [] }
        return quota.pools(of: subjectID).flatMap { pool -> [(String, String, Decimal)] in
            guard case .currency(let code) = pool.unit else { return [] }
            return pool.windows.compactMap { window in
                guard !window.isRolling, window.calendarPeriod == .day,
                      let reset = window.resetsAt, reset > Date(),
                      reset.timeIntervalSinceNow <= 26 * 3600,
                      Calendar.current.isDateInToday(window.observedAt),
                      Date().timeIntervalSince(window.observedAt) >= 0,
                      Date().timeIntervalSince(window.observedAt) <= 15 * 60,
                      let used = window.amounts?.used, used >= 0 else { return nil }
                return (pool.vendorLabel ?? window.id, code, used)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("今日供应商账单") {
                    if dailyMoney.isEmpty {
                        Text("此供应商未提供可确认的今日金额；不会按 Token 数推算费用。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(dailyMoney.enumerated()), id: \.offset) { _, row in
                            LabeledContent(row.0, value: QuotaFormat.amount(row.2, unit: .currency(code: row.1)))
                        }
                    }
                }
                Section("本机记录的 Token") {
                    if loading { ProgressView() }
                    else if let report {
                        LabeledContent(instanceID == nil ? "今日总量" : "今日此供应商", value: UsageFormat.tokens(report.totals.total))
                        Text("Token 来自本机记录；不等于供应商账单金额。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("暂无今日用量记录").foregroundStyle(.secondary)
                    }
                }
                if let instanceID,
                   let instance = ProviderConfigStore.shared.instance(for: instanceID),
                   let url = QuotaConsoleLink.url(for: QuotaStore.descriptor(for: instance)) {
                    Section { Link("打开供应商账单页面", destination: url) }
                }
            }
            .navigationTitle("今日消耗")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await loadUsage() }
            .refreshable {
                if let instanceID { _ = await quota.refresh(instanceId: instanceID, forced: true, reason: "todaySpendRefresh") }
                await loadUsage()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                Task { await loadUsage() }
            }
        }
    }

    private func loadUsage() async {
        loading = true
        defer { loading = false }
        if let instanceID { quota.refreshIfDue(instanceId: instanceID, reason: "todaySpendOpened") }
        var query = UsageQuery(range: .today, timeZone: .current, now: Date())
        query.groupBy = .provider
        query.loadLiveProviders()
        let rows = await ChatStore.shared.fetchUsageRows(since: UsageAggregator.boundedRangeStart(query))
        let relevant = instanceID.map { id in rows.filter { $0.providerInstanceId == id } } ?? rows
        report = await UsageStatsViewModel.aggregate(relevant, query)
    }
}
