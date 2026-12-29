//
//  CombinedListView.swift
//  V2rayU
//
//  Created by yanue on 2026/5/22.
//

import SwiftUI


// MARK: - 组合配置 (Combined inbound + outbound profile groups)

struct CombinedConfigListView: View {
    @StateObject private var viewModel = CombinedConfigViewModel()
    @State private var sortOrder: [KeyPathComparator<CombinedConfigEntity>] = []
    @State private var searchText = ""
    @State private var editingItem: CombinedConfigEntity?
    @State private var pendingDeleteUUID: String?
    @State private var showDeleteConfirm = false

    // 只订阅运行中的组合字段, 不观察整个 AppState(网速每秒更新会让表格重绘)
    @State private var runningCombination: String = AppState.shared.runningCombination

    private var isRunningRow: (CombinedConfigEntity) -> Bool {
        { $0.uuid == runningCombination }
    }

    private var filteredAndSortedItems: [CombinedConfigEntity] {
        let filteredItems: [CombinedConfigEntity]
        if searchText.isEmpty {
            filteredItems = viewModel.list
        } else {
            filteredItems = viewModel.list.filter { item in
                item.remark.lowercased().contains(searchText.lowercased())
            }
        }
        guard !sortOrder.isEmpty else { return filteredItems }
        return filteredItems.sorted(using: sortOrder)
    }

    private func comboColor(_ item: CombinedConfigEntity) -> Color {
        (CombinationColor(rawValue: item.colorName) ?? .blue).color
    }

    private func coreBadge(_ item: CombinedConfigEntity) -> String {
        guard let core = item.coreType, core != .auto else { return "" }
        return core.displayName
    }

    private func strategyLabel(_ item: CombinedConfigEntity) -> String {
        if item.outboundMode == .chain { return String(localized: .OutboundModeChain) }
        switch item.balancerStrategy {
        case "leastPing": return String(localized: .BalancerLeastPing)
        case "random": return String(localized: .BalancerRandom)
        case "leastLoad": return String(localized: .BalancerLeastLoad)
        case "", "roundRobin": return String(localized: .BalancerRoundRobin)
        default: return item.balancerStrategy
        }
    }

    private func inboundSummary(_ item: CombinedConfigEntity, names: [String: String]) -> String {
        item.groups.map { group in
            let inbound = "\(group.inboundType.rawValue.uppercased()):\(group.port)"
            // 链式代理显示链路走向: 入口 → … → 出口
            guard item.isChain(group) else { return "\(inbound)(\(group.outboundProfileUUIDs.count))" }
            return "\(inbound) " + group.outboundProfileUUIDs.map { names[$0] ?? "?" }.joined(separator: " → ")
        }
        .joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                icon: "rectangle.stack.badge.person.crop",
                title: localizedString(.Combinations),
                subtitle: localizedString(.CombinationSubHead)
            ) {
                HStack(spacing: 8) {
                    Button(action: {
                        editingItem = CombinedConfigEntity()
                    }) {
                        Label(String(localized: .Add), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)

                    Button(action: {
                        editingItem = CombinedConfigEntity(outboundMode: .chain)
                    }) {
                        Label(String(localized: .NewChainProxy), systemImage: "link")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)

                    Button(action: { viewModel.getList() }) {
                        Label(String(localized: .Refresh), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)
                }
            }

            // Search bar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                        .font(.system(size: 13))
                    TextField(String(localized: .SearchTip), text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                )
                .frame(width: 200)

                Spacer()

                // Summary stats
                Text(String(localized: .CombinationCountFormat, arguments: viewModel.list.count))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.bottom, 6)

            // Default ports & current node
            HStack(spacing: 12) {
                Label { Text(verbatim: "SOCKS:\(getSocksProxyPort())") } icon: { Image(systemName: "rectangle.connected.to.line.below") }
                Label { Text(verbatim: "HTTP:\(getHttpProxyPort())") } icon: { Image(systemName: "rectangle.connected.to.line.below") }
                Spacer()
                if AppState.shared.v2rayTurnOn, let combo = viewModel.list.first(where: { $0.uuid == AppState.shared.runningCombination }) {
                    // 运行组合时显示组合名，而不是组合内的第一个节点
                    Label(combo.displayName, systemImage: "point.3.connected.trianglepath.dotted")
                        .foregroundColor(.accentColor)
                } else if AppState.shared.v2rayTurnOn, let server = AppState.shared.runningServer {
                    Label(server.remark.isEmpty ? server.address : server.remark,
                          systemImage: "point.3.connected.trianglepath.dotted")
                        .foregroundColor(.accentColor)
                } else {
                    Label("-", systemImage: "point.3.connected.trianglepath.dotted")
                        .foregroundColor(.secondary)
                }
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.06))
            .cornerRadius(6)

            if viewModel.profiles.isEmpty && viewModel.list.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 38))
                        .foregroundColor(.orange)
                    Text(String(localized: .NoAvailableServerConfig))
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                Spacer()
            } else if viewModel.list.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 38))
                        .foregroundColor(.secondary)
                    Text(String(localized: .CombinationSubHead))
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                tableView
                    .fullWidthTable()
                    .padding(.top, 4)
            }
        }
        .padding(8)
        .sheet(item: $editingItem) { item in
            CombinedConfigFormView(
                item: item,
                profiles: viewModel.profiles,
                onSave: { newItem in
                    viewModel.upsert(item: newItem)
                    editingItem = nil
                },
                onCancel: { editingItem = nil }
            )
            .crashBreadcrumb("combined form")
        }
        .alert(String(localized: .DeleteConfirm), isPresented: $showDeleteConfirm) {
            Button(String(localized: .Delete), role: .destructive) {
                let uuid = pendingDeleteUUID
                pendingDeleteUUID = nil
                DispatchQueue.main.async {
                    if let uuid = uuid {
                        viewModel.delete(uuid: uuid)
                    }
                }
            }
            Button(String(localized: .Cancel), role: .cancel) {
                pendingDeleteUUID = nil
            }
        } message: {
            Text(String(localized: .DeleteTip))
        }
        .onReceive(NotificationCenter.default.publisher(for: NOTIFY_PROFILES_CHANGED).receive(on: DispatchQueue.main)) { _ in
            viewModel.getList()
        }
        .onReceive(AppState.shared.$runningCombination.removeDuplicates()) { runningCombination = $0 }
    }

    @ViewBuilder
    private func contextMenuProvider(item: CombinedConfigEntity) -> some View {
        let isRunning = isRunningRow(item)
        Group {
            Button {
                performAfterMenuDismiss {
                    Task {
                        await AppState.shared.switchCombination(uuid: item.uuid)
                    }
                }
            } label: {
                Label(isRunning ? String(localized: .CombinedDeactivate) : String(localized: .SetActive),
                      systemImage: isRunning ? "stop.circle" : "bolt")
            }
            .focusable(false)
            .disabled(AppState.shared.isCoreStarting)

            Divider()

            Button {
                performAfterMenuDismiss {
                    editingItem = item
                }
            } label: {
                Label(String(localized: .Edit), systemImage: "pencil")
            }
            .focusable(false)

            Button {
                performAfterMenuDismiss {
                    pendingDeleteUUID = item.uuid
                    showDeleteConfirm = true
                }
            } label: {
                Label(String(localized: .Delete), systemImage: "trash")
                    .foregroundColor(.red)
            }
            .focusable(false)
        }
    }

    private func performAfterMenuDismiss(_ action: @escaping () -> Void) {
        DispatchQueue.main.async(execute: action)
    }

    private var tableView: some View {
        let names = Dictionary(uniqueKeysWithValues: viewModel.profiles.map { ($0.uuid, $0.remark.isEmpty ? $0.address : $0.remark) })
        return Table(of: CombinedConfigEntity.self, sortOrder: $sortOrder) {
            TableColumn("#") { (row: CombinedConfigEntity) in
                HStack(spacing: 4) {
                    if isRunningRow(row) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.system(size: 13))
                    } else if let idx = viewModel.list.firstIndex(where: { $0.uuid == row.uuid }) {
                        Text("\(idx + 1)")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .width(28)

            TableColumn(String(localized: .TableFieldSort)) { (row: CombinedConfigEntity) in
                HStack(spacing: 5) {
                    if isRunningRow(row) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundColor(.green)
                    } else {
                        Image(systemName: "line.3.horizontal")
                    }
                }
                .contentShape(Rectangle())
                .draggable(row)
                .onHover { inside in
                    if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
            }
            .width(26)

            TableColumn(String(localized: .TableFieldRemark)) { (row: CombinedConfigEntity) in
                HStack(spacing: 4) {
                    if isRunningRow(row) {
                        Image(systemName: "square.and.pencil")
                            .foregroundColor(.green)
                            .font(.system(size: 13))
                        Text(row.displayName)
                            .fontWeight(.semibold)
                            .foregroundColor(.green)
                    } else {
                        Image(systemName: "square.and.pencil")
                        Text(row.displayName)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    performAfterMenuDismiss {
                        editingItem = row
                    }
                }
                .onHover { inside in
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
            }
            .width(min: 120, max: 300)

            TableColumn(String(localized: .CombinedColor)) { (row: CombinedConfigEntity) in
                Circle()
                    .fill(comboColor(row))
                    .frame(width: 10, height: 10)
            }
            .width(36)

            TableColumn(String(localized: .Core)) { (row: CombinedConfigEntity) in
                let badge = coreBadge(row)
                if !badge.isEmpty {
                    Text(badge)
                        .font(.caption2)
                        .foregroundColor(comboColor(row))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(comboColor(row).opacity(0.12))
                        .cornerRadius(3)
                }
            }
            .width(60)

            TableColumn(String(localized: .Combinations)) { (row: CombinedConfigEntity) in
                let summary = inboundSummary(row, names: names)
                Text(summary)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .help(summary)
            }
            .width(min: 100, max: 400)

            TableColumn(String(localized: .CombinedStrategy)) { (row: CombinedConfigEntity) in
                if row.outboundMode == .chain {
                    Label(strategyLabel(row), systemImage: "link")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                } else {
                    Text(strategyLabel(row))
                        .font(.caption)
                }
            }
            .width(80)
        } rows: {
            ForEach(filteredAndSortedItems) { row in
                TableRow(row)
                    .draggable(row)
                    .contextMenu { contextMenuProvider(item: row) }
            }
            .dropDestination(for: CombinedConfigEntity.self, action: handleDrop)
        }
    }

    func handleDrop(index: Int, rows: [CombinedConfigEntity]) {
        // 放下回调在系统拖动流程里执行, 此时替换列表会把正在拖动的表格行整个换掉, 表格的鼠标跟踪会乱(之后点击像被粘住);
        // 等拖动流程结束后再更新
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let reordered = reorderedAfterDrop(viewModel.list, displayed: filteredAndSortedItems, index: index, moved: rows)
            guard reordered.map(\.uuid) != viewModel.list.map(\.uuid) else { return }
            viewModel.list = reordered
            viewModel.updateSortOrderInDB()
        }
    }
}
