//
//  ProfileListView.swift
//  V2rayU
//
//  Created by yanue on 2024/11/30.
//

import SwiftUI

private enum ActiveSheet: Identifiable {
    case edit(ProfileModel)
    case ping(ProfileModel)
    case pingMultiple([ProfileEntity])
    case share(ProfileModel)
    case export([ProfileEntity])
    case pingAll
    case importServers

    var id: String {
        switch self {
        case .edit(let m):       return "edit-\(m.uuid)"
        case .ping(let m):       return "ping-\(m.uuid)"
        case .pingMultiple(let items):
            let head = items.first?.uuid ?? ""
            let tail = items.last?.uuid ?? ""
            return "pingMulti-\(items.count)-\(head)-\(tail)"
        case .share(let m):      return "share-\(m.uuid)"
        case .export(let items):
            let head = items.first?.uuid ?? ""
            let tail = items.last?.uuid ?? ""
            return "export-\(items.count)-\(head)-\(tail)"
        case .pingAll:           return "pingAll"
        case .importServers:     return "importServers"
        }
    }
}

struct ProfileListView: View {
    @StateObject private var viewModel: ProfileViewModel

    init(viewModel: ProfileViewModel? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel ?? ProfileViewModel())
    }

    @State private var sortOrder: [KeyPathComparator<ProfileEntity>] = []
    @State private var selection: Set<ProfileModel.ID> = []
    @State private var selectGroup: String = ""
    @State private var searchText = ""
    @State private var selectAll: Bool = false
    @State private var activeSheet: ActiveSheet? = nil
    @State private var showDeleteConfirm = false
    @State private var pendingDeleteUUIDs: [String] = []
    @State private var chainWarning = ""
    @State private var showRemoveDuplicatesConfirm = false
    // 只订阅运行中的服务器/组合两个字段: 整个 AppState 里有每秒更新的网速, 观察整个对象会让表格每秒重绘
    @State private var runningProfile: String = AppState.shared.runningProfile
    @State private var runningCombination: String = AppState.shared.runningCombination

    private var isRunningRow: (ProfileEntity) -> Bool {
        { runningCombination.isEmpty && $0.uuid == runningProfile }
    }

    var filteredAndSortedItems: [ProfileEntity] {
        let filteredItems = viewModel.list.filter { item in
            let itemGroupName = viewModel.groupNameMap[item.uuid] ?? item.subid
            return (selectGroup.isEmpty || selectGroup == itemGroupName) &&
                (searchText.isEmpty ||
                 item.address.lowercased().contains(searchText.lowercased()) ||
                 item.remark.lowercased().contains(searchText.lowercased()))
        }

        guard !sortOrder.isEmpty else { return filteredItems }
        return filteredItems.sorted(using: sortOrder)
    }

    private func resolveSelectedItems(for item: ProfileEntity) -> [ProfileEntity] {
        if selection.contains(item.uuid) && selection.count > 1 {
            return filteredAndSortedItems.filter { selection.contains($0.uuid) }
        }
        return [item]
    }

    private func performAfterMenuDismiss(_ action: @escaping () -> Void) {
        // 避免在 AppKit 菜单/右键菜单关闭过程中修改 SwiftUI 状态，
        // 否则可能触发 AttributeGraph 崩溃。
        DispatchQueue.main.async(execute: action)
    }

    private var deleteConfirmMessage: String {
        pendingDeleteUUIDs.count > 1
            ? String(localized: .DeleteMultipleConfirm, arguments: pendingDeleteUUIDs.count)
            : String(localized: .DeleteTip)
    }

    var body: some View {
        VStack {
            PageHeader(
                icon: "globe",
                title: String(localized: .Servers),
                subtitle: String(localized: .ServerSubHead)
            ) {
                HStack(spacing: 8) {
                    Button(action: {
                        let newProxy = ProfileModel.newServer()
                        activeSheet = .edit(newProxy)
                    }) {
                        Label(String(localized: .Add), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)
                    .accessibilityIdentifier(ViewAccessibilityIdentifier.profileAddButton.rawValue)

                    Button(action: {
                        activeSheet = .importServers
                    }) {
                        Label(String(localized: .ImportServers), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .focusable(false)
                    .accessibilityIdentifier(ViewAccessibilityIdentifier.profileImportButton.rawValue)

                    Divider()
                        .frame(height: 20)

                    Menu {
                        Button(action: {
                            performAfterMenuDismiss {
                                activeSheet = .pingAll
                            }
                        }) {
                            Label(String(localized: .LatencyTest), systemImage: "gauge.with.dots.needle.67percent")
                        }
                        .buttonStyle(.borderedProminent)
                        .focusable(false)
                        .disabled(viewModel.list.isEmpty)

                        Button(action: {
                            performAfterMenuDismiss { viewModel.getList() }
                        }) {
                            Label(String(localized: .Refresh), systemImage: "arrow.clockwise")
                        }

                        Divider()

                        Button(action: {
                            performAfterMenuDismiss {
                                pendingDeleteUUIDs = ProfileStore.duplicateUUIDs(in: viewModel.list)
                                chainWarning = CombinedConfigViewModel.chainDeletionWarning(for: pendingDeleteUUIDs)
                                showRemoveDuplicatesConfirm = true
                            }
                        }) {
                            Label(String(localized: .RemoveDuplicateServers), systemImage: "doc.on.doc")
                        }
                        .disabled(viewModel.list.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .focusable(false)
                    .frame(width: 50)
                }
            }

            Spacer()
            VStack {
                Spacer()
                HStack {
                    Picker(String(localized: .SelectGroup), selection: $selectGroup) {
                        Text(String(localized: .AllGroup)).tag("")
                        ForEach(viewModel.groups, id: \.self) { group in
                            Text(group).tag(group)
                        }
                    }
                    .pickerStyle(.menu)
                    .focusable(false)
                    .accessibilityIdentifier(ViewAccessibilityIdentifier.profileGroupPicker.rawValue)
                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                            .font(.system(size: 13))
                        TextField(String(localized: .SearchTip), text: $searchText)
                            .textFieldStyle(.plain)
                            .frame(width: 180)
                            .accessibilityIdentifier(ViewAccessibilityIdentifier.profileSearchField.rawValue)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                    )
                }.padding(.horizontal, 10)
                tableView
                    .fullWidthTable()
            }
            // 不用 cornerRadius 裁剪: 外层有裁剪时列表的拖动排序放不下去
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.1), lineWidth: 1))
        }
        .padding(8)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .edit(let model):
                    ConfigFormView(item: model) {
                        activeSheet = nil
                    }
                case .ping(let model):
                    LatencyTestView(profile: model.toEntity(), isAll: false) {
                        activeSheet = nil
                    }
                case .pingAll:
                    LatencyTestView(profile: nil, isAll: true) {
                        activeSheet = nil
                    }
                case .pingMultiple(let items):
                    LatencyTestView(profiles: items, isAll: false) {
                        activeSheet = nil
                    }
                case .share(let model):
                    ShareQrCodeView(profile: model) {
                        activeSheet = nil
                    }
                case .export(let items):
                    ExportView(items: items) {
                        activeSheet = nil
                    }
                case .importServers:
                    ImportView {
                        activeSheet = nil
                    }
                }
            }
            .crashBreadcrumb("profile sheet \(sheet.id.prefix { $0 != "-" })")
        }
        .alert(String(localized: .DeleteSelectedConfirm), isPresented: $showDeleteConfirm) {
            Button(String(localized: .Delete), role: .destructive) {
                let uuids = pendingDeleteUUIDs
                V2rayU.crashBreadcrumb("profile delete confirmed count=\(uuids.count)")
                pendingDeleteUUIDs = []
                // 等弹窗关闭后再改状态, 避免 AttributeGraph 崩溃;
                // 先清空选中让表格处理完, 再下一轮一次性删除并只重载一次列表 (#1674)
                DispatchQueue.main.async {
                    selection = []
                    DispatchQueue.main.async {
                        viewModel.delete(uuids: uuids)
                        V2rayU.crashBreadcrumb("profile delete returned")
                    }
                }
            }
            Button(String(localized: .Cancel), role: .cancel) {
                pendingDeleteUUIDs = []
            }
        } message: {
            Text([deleteConfirmMessage, chainWarning].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        .alert(String(localized: .RemoveDuplicateServers), isPresented: $showRemoveDuplicatesConfirm) {
            Button(String(localized: .RemoveDuplicateServers), role: .destructive) {
                let uuids = pendingDeleteUUIDs
                pendingDeleteUUIDs = []
                DispatchQueue.main.async {
                    // 被删的行可能正被选中, 先清空选中
                    selection = []
                    let message: String
                    do {
                        let count = try viewModel.deleteDuplicates(confirmed: uuids)
                        message = String(localized: .RemoveDuplicateConfirm, arguments: count)
                    } catch {
                        message = String(localized: .OperationFailed, arguments: error.localizedDescription)
                    }
                    alertDialog(title: String(localized: .RemoveDuplicateServers), message: message)
                }
            }
            Button(String(localized: .Cancel), role: .cancel) { pendingDeleteUUIDs = [] }
        } message: {
            Text([String(localized: .RemoveDuplicateConfirmTip), chainWarning].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        .onChange(of: viewModel.groups) { _, groups in
            if !selectGroup.isEmpty && !groups.contains(selectGroup) { selectGroup = "" }
        }
        .onReceive(AppState.shared.$runningProfile.removeDuplicates()) { runningProfile = $0 }
        .onReceive(AppState.shared.$runningCombination.removeDuplicates()) { runningCombination = $0 }
    }

    func handleDrop(index: Int, rows: [ProfileEntity]) {
        // 放下回调在系统拖动流程里执行, 此时替换列表会把正在拖动的表格行整个换掉, 表格的鼠标跟踪会乱(之后点击像被粘住);
        // 等拖动流程结束后再更新
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let reordered = reorderedAfterDrop(viewModel.list, displayed: filteredAndSortedItems, index: index, moved: rows)
            guard reordered.map(\.uuid) != viewModel.list.map(\.uuid) else { return }
            viewModel.updateSortOrder(reordered)
        }
    }

    @ViewBuilder
    private func contextMenuProvider(item: ProfileEntity) -> some View {
        // 注意：避免在 contextMenu 的 view builder 中创建 ObservableObject（ProfileModel）
        // 或执行大量计算 — SwiftUI 可能在 AttributeGraph 更新过程中重新求值，
        // 每次创建新的 ObservableObject 实例会导致崩溃。将此类操作延迟到 Button 的 action 中执行。
        let isMultiSelect = selection.contains(item.uuid) && selection.count > 1

        Group {
            Button {
                performAfterMenuDismiss {
                    Task { await AppState.shared.switchServer(uuid: item.uuid) }
                }
            } label: {
                Label(String(localized: .SetActive), systemImage: "checkmark.circle")
            }
            .focusable(false)
            .disabled(AppState.shared.isCoreStarting)

            Button {
                performAfterMenuDismiss {
                    if isMultiSelect {
                        let resolved = resolveSelectedItems(for: item)
                        activeSheet = .pingMultiple(resolved)
                    } else {
                        activeSheet = .ping(ProfileModel(from: item))
                    }
                }
            } label: {
                Label(String(localized: .LatencyTest), systemImage: "gauge.with.dots.needle.67percent")
            }
            .focusable(false)

            Button {
                performAfterMenuDismiss {
                    let uuids = isMultiSelect ? resolveSelectedItems(for: item).map(\.uuid) : [item.uuid]
                    noticeTip(title: String(localized: .SpeedTest), informativeText: String(localized: .SpeedTestRunning))
                    Task {
                        await SpeedTestRunner.shared.run(uuids: uuids)
                    }
                }
            } label: {
                Label(String(localized: .SpeedTest), systemImage: "speedometer")
            }
            .focusable(false)

            Divider()

            Button {
                performAfterMenuDismiss {
                    activeSheet = .share(ProfileModel(from: item))
                }
            } label: {
                Label(String(localized: .ShareQrCode), systemImage: "qrcode")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    let resolved = resolveSelectedItems(for: item)
                    activeSheet = .export(resolved)
                }
            } label: {
                Label(String(localized: .Export), systemImage: "square.and.arrow.up")
            }
            .focusable(false)

            Divider()

            Button {
                performAfterMenuDismiss {
                    moveToTop(item: item)
                }
            } label: {
                Label(String(localized: .MoveToTop), systemImage: "arrow.up.to.line")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    moveToBottom(item: item)
                }
            } label: {
                Label(String(localized: .MoveToBottom), systemImage: "arrow.down.to.line")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    moveUp(item: item)
                }
            } label: {
                Label(String(localized: .MoveUp), systemImage: "chevron.up")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    moveDown(item: item)
                }
            } label: {
                Label(String(localized: .MoveDown), systemImage: "chevron.down")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Divider()

            Button {
                performAfterMenuDismiss {
                    duplicateItem(item: ProfileModel(from: item))
                }
            } label: {
                Label(String(localized: .Duplicate), systemImage: "plus.square.on.square")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    activeSheet = .edit(ProfileModel(editing: item))
                }
            } label: {
                Label(String(localized: .Edit), systemImage: "pencil")
            }
            .focusable(false)
            .disabled(isMultiSelect)

            Button {
                performAfterMenuDismiss {
                    pendingDeleteUUIDs = resolveSelectedItems(for: item).map(\.uuid)
                    chainWarning = CombinedConfigViewModel.chainDeletionWarning(for: pendingDeleteUUIDs)
                    V2rayU.crashBreadcrumb("profile delete prompt count=\(pendingDeleteUUIDs.count)")
                    showDeleteConfirm = true
                }
            } label: {
                Label(String(localized: .Delete), systemImage: "trash")
                    .foregroundColor(.red)
            }
            .focusable(false)
        }
    }

    private var tableView: some View {
        Table(of: ProfileEntity.self, selection: $selection, sortOrder: $sortOrder) {
            Group {
                TableColumn("#") { (row: ProfileEntity) in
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

                TableColumn(String(localized: .TableFieldSort)) { (row: ProfileEntity) in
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
                    .onTapGesture { }
                    .onHover { inside in
                        if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                    }
                }
                .width(26)

                TableColumn(String(localized: .TableFieldRemark)) { (row: ProfileEntity) in
                    HStack(spacing: 4) {
                        if isRunningRow(row) {
                            Image(systemName: "square.and.pencil")
                                .foregroundColor(.green)
                                .font(.system(size: 13))
                            Text(row.remark)
                                .fontWeight(.semibold)
                                .foregroundColor(.green)
                        } else {
                            Image(systemName: "square.and.pencil")
                            Text(row.remark)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        performAfterMenuDismiss {
                            activeSheet = .edit(ProfileModel(editing: row))
                        }
                    }
                    .onHover { inside in
                        if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                    }
                }
                .width(min: 150, max: 300)

                TableColumn(String(localized: .TableFieldLatency)) { (row: ProfileEntity) in
                    HStack(spacing: 2) {
                        if !row.serverRegion.isEmpty {
                            Text(countryCodeToEmoji(row.serverRegion))
                        }
                        Text("\(row.speed)")
                            .foregroundColor(Color(getSpeedColor(latency: Double(row.speed))))
                    }
                }
                .width(60)

                TableColumn(String(localized: .TableFieldDownloadSpeed)) { (row: ProfileEntity) in
                    Text(formatDownloadSpeed(row.downloadSpeed))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(row.downloadSpeed > 0 ? .primary : .secondary)
                }
                .width(80)

                TableColumn(String(localized: .TableFieldType)) { row in
                    Text(row.protocol == .shadowsocks ? "ss" : row.protocol.rawValue)
                }
                .width(40)

                TableColumn(String(localized: .TableFieldNetwork)) { row in
                    Text(row.network.rawValue)
                }.width(50)

                TableColumn(String(localized: .TableFieldSecurity)) { row in
                    Text(row.security.rawValue)
                }.width(40)

                TableColumn(String(localized: .TableFieldAddress)) { row in
                    Text(row.address)
                }
                .width(min: 120, max: 300)

                TableColumn(String(localized: .TableFieldPort)) { row in
                    Text("\(row.port)")
                }
                .width(40)
            }
            Group {
                TableColumn(String(localized: .TableFieldTodayDown)) { (row: ProfileEntity) in
                    Text(row.todayDown.humanSize)
                }
                .width(min: 40, max: 100)

                TableColumn(String(localized: .TableFieldTodayUp)) { (row: ProfileEntity) in
                    Text(row.todayUp.humanSize)
                }
                .width(min: 40, max: 100)

                TableColumn(String(localized: .TableFieldTotalDown)) { (row: ProfileEntity) in
                    Text(row.totalDown.humanSize)
                }
                .width(min: 40, max: 100)

                TableColumn(String(localized: .TableFieldTotalUp)) { (row: ProfileEntity) in
                    Text(row.totalUp.humanSize)
                }
                .width(min: 40, max: 100)
            }
        } rows: {
            ForEach(filteredAndSortedItems) { row in
                TableRow(row)
                    .draggable(row)
                    .contextMenu { contextMenuProvider(item: row) }
            }
            .dropDestination(for: ProfileEntity.self, action: handleDrop)
        }
    }

    private func duplicateItem(item: ProfileModel) {
        let newItem = item.clone()
        newItem.remark = newItem.remark + "-" + (String(localized: .Copy))
        newItem.uuid = UUID().uuidString // 新的 UUID
        newItem.entity.subid = "" // 清除分组信息
        // 显示编辑界面
        let newProxy = ProfileModel(editing: newItem.entity)
        activeSheet = .edit(newProxy)
    }

    private func copyItem(item: ProfileEntity) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let profileString = ShareUri.generateShareUri(item: item)
        if pasteboard.setString(profileString, forType: .string) {
            alertDialog(title: String(localized: .Copied), message: "")
        } else {
            alertDialog(title: String(localized: .CopyFailed), message: "")
        }
    }

    private func moveToTop(item: ProfileEntity) {
        move(item: item, toVisibleIndex: 0)
    }

    private func moveToBottom(item: ProfileEntity) {
        move(item: item, toVisibleIndex: max(filteredAndSortedItems.count - 1, 0))
    }

    private func moveUp(item: ProfileEntity) {
        guard let visibleIndex = filteredAndSortedItems.firstIndex(where: { $0.id == item.id }),
              visibleIndex > 0 else { return }
        move(item: item, toVisibleIndex: visibleIndex - 1)
    }

    private func moveDown(item: ProfileEntity) {
        guard let visibleIndex = filteredAndSortedItems.firstIndex(where: { $0.id == item.id }),
              visibleIndex < filteredAndSortedItems.count - 1 else { return }
        move(item: item, toVisibleIndex: visibleIndex + 1)
    }

    private func move(item: ProfileEntity, toVisibleIndex visibleIndex: Int) {
        let visibleItems = filteredAndSortedItems
        guard let sourceVisibleIndex = visibleItems.firstIndex(where: { $0.id == item.id }) else { return }

        let clampedTargetIndex = min(max(visibleIndex, 0), max(visibleItems.count - 1, 0))
        guard sourceVisibleIndex != clampedTargetIndex else { return }

        var reorderedVisibleItems = visibleItems
        let movingItem = reorderedVisibleItems.remove(at: sourceVisibleIndex)
        reorderedVisibleItems.insert(movingItem, at: clampedTargetIndex)

        let reorderedVisibleByUUID = Dictionary(uniqueKeysWithValues: reorderedVisibleItems.enumerated().map { ($1.uuid, $0) })

        let reordered = viewModel.list.sorted { lhs, rhs in
            let lhsVisibleOrder = reorderedVisibleByUUID[lhs.uuid]
            let rhsVisibleOrder = reorderedVisibleByUUID[rhs.uuid]

            switch (lhsVisibleOrder, rhsVisibleOrder) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.sort < rhs.sort
            }
        }

        viewModel.updateSortOrder(reordered)
    }
}

