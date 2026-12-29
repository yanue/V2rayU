//
//  SubscriptionList.swift
//  V2rayU
//
//  Created by yanue on 2024/11/30.
//

import SwiftUI

struct SubscriptionListView: View {
    @StateObject private var viewModel = SubscriptionViewModel()

    @State private var list: [SubscriptionEntity] = []
    @State private var sortOrder: [KeyPathComparator<SubscriptionEntity>] = []
    @State private var selection: Set<SubscriptionModel.ID> = []
    @State private var selectedRow: SubscriptionModel? = nil
    @State private var draggedRow: SubscriptionModel?
    @State private var syncingRow: SubscriptionModel? = nil
    @State private var syncingAll: Bool = false
    @State private var tableOpacity: Double = 1.0
    @State private var showDeleteConfirm = false
    @State private var confirmedDeletion: (uuids: [String], deleteServers: Bool)?
    @State private var pendingDeleteUUIDs: [String] = []
    @State private var pendingDeleteServerCount: Int = 0
    @State private var chainWarning = ""
    @State private var deleteServers: Bool = true

    private var filteredAndSortedItems: [SubscriptionEntity] {
        viewModel.list
    }
    
    private func resolveSelectedItems(for item: SubscriptionEntity) -> [SubscriptionEntity] {
        if selection.contains(item.uuid) && selection.count > 1 {
            return filteredAndSortedItems.filter { selection.contains($0.uuid) }
        }
        return [item]
    }

    private func performAfterMenuDismiss(_ action: @escaping () -> Void) {
        // 避免在 AppKit 右键菜单关闭过程中修改 SwiftUI 状态，
        // 否则可能触发 AttributeGraph 崩溃。
        DispatchQueue.main.async(execute: action)
    }

    private var deleteConfirmMessage: String {
        pendingDeleteUUIDs.count > 1
            ? String(localized: .DeleteMultipleConfirm, arguments: pendingDeleteUUIDs.count)
            : localizedString(.DeleteTip)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                icon: "link.circle",
                title: localizedString(.Subscriptions),
                subtitle: localizedString(.SubscriptionSubHead)
            ) {
                HStack(spacing: 8) {
                    Button(action: { syncingAll = true }) {
                        Label(localizedString(.SyncAll), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .focusable(false)
                    .disabled(viewModel.list.isEmpty)

                    Button(action: { self.selectedRow = SubscriptionModel(from: SubscriptionEntity()) }) {
                        Label(localizedString(.Add), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)

                    Divider()
                        .frame(height: 20)

                    Button(action: {
                        tableOpacity = 0
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            loadData()
                            tableOpacity = 1
                        }
                    }) {
                        Label(String(localized: .Refresh), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)
                }
            }

            Spacer()

            // 将复杂的 Table 表达式提取到单独的计算属性以降低类型检查复杂度
            subscriptionTable
                .fullWidthTable()
                .opacity(tableOpacity)

        }
        .padding(8)
        .sheet(item: $selectedRow, onDismiss: loadData) { row in
            SubscriptionFormView(item: row) {
                selectedRow = nil
            } onSaveAndSync: { [row] in
                Task {
                    await SubscriptionHandler.shared.syncOne(item: row.entity)
                    await LatencyTestRunner.shared.runAll()
                    loadData()
                }
            }
            .crashBreadcrumb("subscription form")
        }
        .sheet(item: $syncingRow) { row in
            SubscriptionSyncView(subscription: row.entity, isAll: false) { syncingRow = nil }
                .crashBreadcrumb("subscription sync")
        }
        .sheet(isPresented: $syncingAll) {
            SubscriptionSyncView(subscription: nil, isAll: true) { syncingAll = false }
                .crashBreadcrumb("subscription sync all")
        }
        .sheet(isPresented: $showDeleteConfirm, onDismiss: finishDeletion) {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text(localizedString(.DeleteConfirm))
                        .font(.headline)
                    Text(deleteConfirmMessage)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    if deleteServers && !chainWarning.isEmpty {
                        ViewThatFits(in: .vertical) {
                            Text(chainWarning).fixedSize(horizontal: false, vertical: true)
                            ScrollView { Text(chainWarning) }
                        }
                        .frame(maxHeight: 120)
                        .foregroundColor(.orange)
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 20)

                Divider()

                Toggle(isOn: $deleteServers) {
                    Text("\(localizedString(.DeleteServers)) (\(pendingDeleteServerCount))")
                }
                .toggleStyle(.switch)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                Divider()

                HStack {
                    Button(String(localized: .Cancel), role: .cancel) {
                        showDeleteConfirm = false
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .focusable(false)

                    Spacer()

                    Button(String(localized: .Delete), role: .destructive) {
                        confirmedDeletion = (pendingDeleteUUIDs, deleteServers)
                        showDeleteConfirm = false
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .focusable(false)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(width: 300)
            .background(Color(NSColor.windowBackgroundColor))
            .crashBreadcrumb("subscription delete")
        }
        .task { loadData() }
    }

    private func finishDeletion() {
        pendingDeleteUUIDs = []
        deleteServers = false
        guard let request = confirmedDeletion else { return }
        confirmedDeletion = nil
        selection = []
        DispatchQueue.main.async {
            viewModel.delete(uuids: request.uuids, deleteServers: request.deleteServers)
        }
    }

    // 处理拖拽排序逻辑:
    // 参考: https://levelup.gitconnected.com/swiftui-enable-drag-and-drop-for-table-rows-with-custom-transferable-aa0e6eb9f5ce
    // 去掉这个没用的状态
    // @State private var list: [SubscriptionEntity] = []

    func handleDrop(index: Int, rows: [SubscriptionEntity]) {
        // 放下回调在系统拖动流程里执行, 此时替换列表会把正在拖动的表格行整个换掉, 表格的鼠标跟踪会乱(之后点击像被粘住);
        // 等拖动流程结束后再更新
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let reordered = reorderedAfterDrop(viewModel.list, displayed: viewModel.list, index: index, moved: rows)
            guard reordered.map(\.uuid) != viewModel.list.map(\.uuid) else { return }
            viewModel.list = reordered
            viewModel.updateSortOrderInDBAsync()
        }
    }

    private func contextMenuProvider(item: SubscriptionEntity) -> some View {
        Group {
            Button {
                performAfterMenuDismiss {
                    self.selectedRow = SubscriptionModel(from: item)
                }
            } label: {
                Label(localizedString(.Edit), systemImage: "pencil")
            }
            .focusable(false)

            Button {
                performAfterMenuDismiss {
                    self.syncingRow = SubscriptionModel(from: item)
                }
            } label: {
                Label(localizedString(.SyncSubscriptionNow), systemImage: "arrow.triangle.2.circlepath")
            }
            .focusable(false)

            Divider()
            Button {
                performAfterMenuDismiss {
                    pendingDeleteUUIDs = resolveSelectedItems(for: item).map(\.uuid)
                    let profiles = pendingDeleteUUIDs.flatMap { ProfileStore.shared.getGroupProfiles(subid: $0) }
                    pendingDeleteServerCount = profiles.count
                    chainWarning = CombinedConfigViewModel.chainDeletionWarning(for: profiles.map(\.uuid))
                    showDeleteConfirm = true
                }
            } label: {
                Label(localizedString(.Delete), systemImage: "trash")
                    .foregroundColor(.red)
            }
            .focusable(false)
        }
    }

    private func loadData() {
        viewModel.getList()
    }

    // 提取的 Table 子视图，减少主视图表达式复杂度
    private var subscriptionTable: some View {
        ZStack {
            Table(of: SubscriptionEntity.self, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("#") { (row: SubscriptionEntity) in
                    HStack(spacing: 4) {
                        if let idx = viewModel.list.firstIndex(where: { $0.uuid == row.uuid }) {
                            Text("\(idx + 1)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .width(10)
                
                TableColumn(String(localized: .TableFieldSort)) { (row: SubscriptionEntity) in
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal")
                    }
                    .contentShape(Rectangle())   // 扩大点击/拖拽区域
                    .draggable(row)              // 整个区域作为拖拽手柄
                    .onTapGesture { }            // 吃掉点击事件，避免触发行选择
                    .onHover { inside in
                        if inside {
                            NSCursor.openHand.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                }
                .width(30)
                
                TableColumn(String(localized: .TableFieldRemark)) { (row: SubscriptionEntity) in
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.pencil")
                        Text(row.remark)
                    }
                    .contentShape(Rectangle())   // 扩大点击/拖拽区域
                    .onTapGesture() {
                        performAfterMenuDismiss {
                            selectedRow = SubscriptionModel(from: row)
                        }
                    }
                    .onHover { inside in
                        if inside {
                            NSCursor.pointingHand.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                }
                .width(min: 100,max: 200)

                TableColumn(String(localized: .TableFieldUrl)) { (row: SubscriptionEntity) in
                    Text(row.url)
                }
                .width(min: 200,max: 400)

                TableColumn(String(localized: .ConfigType)) { (row: SubscriptionEntity) in
                    HStack(spacing: 4) {
                        if row.configType == "clash" {
                            Image(systemName: "bolt.fill")
                                .foregroundColor(.orange)
                                .font(.system(size: 10))
                            Text("Clash")
                                .font(.caption)
                                .foregroundColor(.orange)
                        } else if row.configType == "normal" {
                            Image(systemName: "doc.text")
                                .foregroundColor(.secondary)
                                .font(.system(size: 10))
                            Text("Normal")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text("-")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .width(80)

                TableColumn(String(localized: .TableFieldInterval)) { (row: SubscriptionEntity) in
                    Text(row.updateInterval.localizedInterval(locale: LanguageManager.shared.currentLocale))
                }
                .width(100)

                TableColumn(String(localized: .TableFieldUpdateTime)) { (row: SubscriptionEntity) in
                    Text(row.updateTime.formattedDate)
                }
                .width(150)

                TableColumn(String(localized: .TableFieldTraffic)) { (row: SubscriptionEntity) in
                    SubscriptionTrafficCell(info: row.userInfo)
                }
                .width(min: 120, max: 200)

                TableColumn(String(localized: .TableFieldExpire)) { (row: SubscriptionEntity) in
                    SubscriptionExpireCell(info: row.userInfo)
                }
                .width(90)

            } rows: {
                ForEach(viewModel.list) { row in
                    TableRow(row)
                        .contextMenu { contextMenuProvider(item: row) }
                }
                .dropDestination(for: SubscriptionEntity.self) { index, items in
                    handleDrop(index: index, rows: items)
                }

            }
        }
    }
}

// MARK: - 流量 / 到期单元格

/// "已用 / 总量" 加进度条; 总量未知只显示已用, 没有数据显示 "-"
struct SubscriptionTrafficCell: View {
    let info: SubscriptionUserInfo

    private var barColor: Color {
        guard let ratio = info.usedRatio else { return .accentColor }
        if ratio >= 0.9 { return .red }
        if ratio >= 0.7 { return .orange }
        return .accentColor
    }

    var body: some View {
        if info.hasTraffic {
            VStack(alignment: .leading, spacing: 2) {
                Text(info.trafficText)
                    .font(.caption)
                    .lineLimit(1)
                if let ratio = info.usedRatio {
                    ProgressView(value: ratio)
                        .progressViewStyle(.linear)
                        .tint(barColor)
                        .frame(height: 4)
                }
            }
            .help(trafficHelp)
        } else {
            Text("-").foregroundColor(.secondary)
        }
    }

    private var trafficHelp: String {
        "↑ \(SubscriptionUserInfo.formatBytes(info.upload))  ↓ \(SubscriptionUserInfo.formatBytes(info.download))"
    }
}

/// 到期日期: 已过期红色并标注, 7 天内橙色
struct SubscriptionExpireCell: View {
    let info: SubscriptionUserInfo

    var body: some View {
        if let days = info.daysLeft {
            if info.isExpired {
                Text(localizedString(.Expired))
                    .font(.caption)
                    .foregroundColor(.red)
                    .help(info.expireText)
            } else {
                Text(info.expireText)
                    .font(.caption)
                    .foregroundColor(days <= 7 ? .orange : .primary)
            }
        } else {
            Text("-").foregroundColor(.secondary)
        }
    }
}
