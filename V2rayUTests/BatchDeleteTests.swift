import Combine
import GRDB
import SwiftUI
import Testing
@testable import V2rayU

/// 列表批量删除: 一个事务删完 (#1674)
/// 用内存数据库, 不碰 ~/.V2rayU 里的真实数据
struct BatchDeleteTests {
    private func makeStore() throws -> ProfileStore {
        ProfileStore(database: try AppDatabase(DatabaseQueue()))
    }

    private func seed(_ store: ProfileStore, _ uuids: [String]) throws {
        try store.dbWriter.write { db in
            for (index, uuid) in uuids.enumerated() {
                var p = ProfileEntity(uuid: uuid, remark: uuid)
                p.sort = index
                try p.insert(db)
            }
        }
    }

    @Test("Deletes only the given rows")
    func deleteSelected() throws {
        let store = try makeStore()
        try seed(store, ["a", "b", "c", "d", "e"])
        #expect(store.delete(uuids: ["b", "d", "not-exist"]))
        #expect(store.fetchAll().map(\.uuid) == ["a", "c", "e"])
    }

    @Test func duplicatesRespectConnectionAndSubscriptionBoundaries() {
        let original = ProfileEntity(protocol: .vless, address: "example.org", port: 443, security: .reality)
        let changes: [(inout ProfileEntity) -> Void] = [
            { $0.security = .tls }, { $0.sni = "other.org" }, { $0.publicKey = "key" },
            { $0.shortId = "01" }, { $0.flow = "vision" }, { $0.encryption = "none" },
            { $0.extra = "{}" }, { $0.subid = "another" }, { $0.coreType = .singbox }
        ]
        var profiles = [original]
        for change in changes {
            var variant = original
            variant.uuid = UUID().uuidString
            change(&variant)
            profiles.append(variant)
        }
        var copy = original
        copy.uuid = "copy"
        copy.remark = "renamed"
        copy.speed = 25
        copy.totalDown = 100
        #expect(ProfileStore.duplicateUUIDs(in: profiles + [copy]) == ["copy"])
    }

    @Test func duplicateConfirmationOnlyDeletesUnchangedDuplicates() throws {
        let store = try makeStore()
        try seed(store, ["first", "edited", "duplicate"])
        let confirmed = Set(ProfileStore.duplicateUUIDs(in: store.fetchAll()))
        var edited = try #require(store.fetchOne(uuid: "edited"))
        edited.address = "different.example"
        try #require(store.upsert(edited))
        try #require(store.insert(ProfileEntity(uuid: "later", sort: 3)))
        let deleted = try store.deleteDuplicates(confirmed: confirmed)
        #expect(deleted == ["duplicate"])
        #expect(store.fetchAll().map(\.uuid) == ["first", "edited", "later"])
    }

    @MainActor @Test("Deleting focused tail rows keeps the same table through repeated refreshes")
    func deleteTail() async throws {
        let database = try AppDatabase(DatabaseQueue())
        let store = ProfileStore(database: database)
        let ids = (0..<60).map { "row-\($0)" }
        try seed(store, ids)
        let model = ProfileViewModel(database: database)
        let host = NSHostingView(rootView: ProfileListView(viewModel: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func findTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = findTable(child) { return table }
            }
            return nil
        }
        func currentTable() async throws -> NSTableView {
            for _ in 0..<40 {
                host.layoutSubtreeIfNeeded()
                if let table = findTable(host), table.numberOfRows == model.list.count { return table }
                try await Task.sleep(for: .milliseconds(10))
            }
            return try #require(findTable(host))
        }
        for deleted in [["row-59"], Array(ids[50..<59]), Array(ids.prefix(50))] {
            let table = try await currentTable()
            try #require(table.numberOfRows == model.list.count && table.numberOfRows > 0)
            table.scrollRowToVisible(table.numberOfRows - 1)
            try #require(window.makeFirstResponder(table))
            table.selectRowIndexes(IndexSet(integer: table.numberOfRows - 1), byExtendingSelection: false)
            table.layoutSubtreeIfNeeded()
            #expect(store.delete(uuids: deleted))
            model.getList()
            model.getList()
            let refreshed = try await currentTable()
            #expect(refreshed === table)
            #expect(refreshed.selectedRowIndexes.isEmpty)
            #expect(refreshed.numberOfRows == model.list.count)
        }
        #expect(model.list.isEmpty)
    }

    @MainActor @Test("One coherent update for deleted profiles and their groups, none for a duplicate refresh")
    func profileRefresh() throws {
        let database = try AppDatabase(DatabaseQueue())
        let store = ProfileStore(database: database)
        let model = ProfileViewModel(database: database)
        var updates = 0
        let observer = model.objectWillChange.sink { updates += 1 }
        defer { observer.cancel() }
        try #require(SubscriptionStore(database: database).insert(SubscriptionEntity(uuid: "sub", remark: "Group")))
        try #require(store.insert(ProfileEntity(uuid: "tail", remark: "tail", subid: "sub")))
        model.getList()
        #expect(model.groups == ["Group"])
        #expect(model.groupNameMap == ["tail": "Group"])
        #expect(updates == 1)
        try #require(store.delete(uuid: "tail"))
        model.getList()
        model.getList()
        #expect(model.groups.isEmpty && model.groupNameMap.isEmpty && model.list.isEmpty)
        #expect(updates == 2)
    }

    @MainActor @Test("Removed editors cannot overwrite a shifted group or move a deleted hop")
    func staleGroupBinding() {
        let first = CombinedInboundOutboundGroup(port: 1080)
        let last = CombinedInboundOutboundGroup(port: 1081, outboundProfileUUIDs: ["a", "b"])
        var groups = [first, last]
        let binding = Binding(get: { groups }, set: { groups = $0 })
        let removed = binding.binding(for: first)
        let shifted = binding.binding(for: last)
        groups.removeFirst()
        removed.port.wrappedValue = 9999
        #expect(groups == [last])
        shifted.wrappedValue.moveProfile("b", by: -1)
        #expect(groups.first?.outboundProfileUUIDs == ["b", "a"])
        groups[0].outboundProfileUUIDs.removeLast()
        shifted.wrappedValue.moveProfile("a", by: -1)
        shifted.wrappedValue.moveProfile("b", by: 1)
        #expect(groups.first?.outboundProfileUUIDs == ["b"])
        groups.removeAll()
        shifted.port.wrappedValue = 8888
        #expect(groups.isEmpty)
        #expect(shifted.wrappedValue == last)
    }

    @Test("Empty list is a no-op")
    func deleteEmpty() throws {
        let store = try makeStore()
        try seed(store, ["a", "b"])
        #expect(store.delete(uuids: []))
        #expect(store.fetchAll().map(\.uuid) == ["a", "b"])
    }

    @Test("Deleting every row leaves the table empty")
    func deleteAll() throws {
        let store = try makeStore()
        let uuids = (0..<200).map { "p\($0)" }
        try seed(store, uuids)
        #expect(store.delete(uuids: uuids))
        #expect(store.fetchAll().isEmpty)
    }
}
