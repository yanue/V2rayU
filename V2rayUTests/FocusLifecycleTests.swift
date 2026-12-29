import Combine
import SwiftUI
import Testing
@testable import V2rayU

@MainActor @Suite(.serialized) struct FocusLifecycleTests {
    private func makeWindow() -> BaseWindow {
        let window = BaseWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.alphaValue = 0
        return window
    }

    @Test func protocolChangePublishesOneCompleteValue() {
        let model = ProfileModel(editing: ProfileEntity(protocol: .vmess, encryption: "aes-128-gcm", network: .ws, path: "/old"))
        var changes = 0
        let observer = model.objectWillChange.sink { changes += 1 }
        defer { observer.cancel() }
        model.editingProtocol = .tuic
        #expect(changes == 1)
        #expect(model.network == .tcp && model.security == .tls && model.alpn == .h3)
        #expect(model.path.isEmpty && model.encryption.isEmpty)
        model.editingProtocol = .tuic
        #expect(changes == 1)
        model.coreSelection = .singbox
        model.remark = "edited"
        #expect(changes == 3)
        model.editingProtocol = .wireguard
        #expect(model.security == .none && model.network == .tcp)
        #expect(changes == 4)
    }

    @Test func editorDefaultsAreNotAppliedToCoreModels() {
        for kind in [V2rayProtocolOutbound.hysteria2, .anytls, .naive, .tuic] {
            let original = ProfileEntity(protocol: kind, network: .ws)
            #expect(ProfileModel(from: original).entity == original)
            let editor = ProfileModel(editing: original)
            #expect(editor.security == .tls)
            #expect(editor.network == (kind == .hysteria2 ? .hysteria2 : .tcp))
            #expect(editor.alpn == (kind == .hysteria2 || kind == .tuic ? .h3 : .h2h1))
        }
    }

    private func field(in view: NSView, value: String) -> NSTextField? {
        if let input = view as? NSTextField, input.isEditable, input.stringValue == value { return input }
        for child in view.subviews {
            if let input = field(in: child, value: value) { return input }
        }
        return nil
    }

    @Test func disappearingFocusedFieldsCanBeEditedAgain() async throws {
        let window = makeWindow()
        let model = ProfileModel(editing: ProfileEntity(remark: "stable", protocol: .vless, network: .ws))
        model.flow = "flow-marker"
        model.host = "host-marker"
        model.security = .reality
        model.publicKey = "key-marker"
        let host = NSHostingView(rootView: ConfigFormView(item: model, onClose: {}))
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let remark = try #require(field(in: host, value: "stable"))
        let scenarios: [(String, () -> Void, () -> Void)] = [
            ("flow-marker", { model.editingProtocol = .trojan }, { model.editingProtocol = .vless }),
            ("host-marker", { model.network = .tcp }, { model.network = .ws }),
            ("key-marker", { model.security = .tls }, { model.security = .reality })
        ]
        for (marker, hide, restore) in scenarios {
            let input = try #require(field(in: host, value: marker))
            try #require(window.makeFirstResponder(input))
            let editor = try #require(input.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(marker + "-edited", replacementRange: editor.selectedRange())
            hide()
            for _ in 0..<50 {
                host.layoutSubtreeIfNeeded()
                if input.currentEditor() == nil && field(in: host, value: marker + "-edited") == nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(input.currentEditor() == nil)
            #expect(field(in: host, value: marker + "-edited") == nil)
            try #require(window.makeFirstResponder(remark))
            restore()
            for _ in 0..<50 {
                host.layoutSubtreeIfNeeded()
                if field(in: host, value: marker + "-edited") != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let restored = try #require(field(in: host, value: marker + "-edited"))
            try #require(window.makeFirstResponder(restored))
            #expect(restored.currentEditor() != nil)
        }
    }

    @Test func focusedRemarkSurvivesRepeatedFormChanges() async throws {
        let window = makeWindow()
        let model = ProfileModel(editing: ProfileEntity(remark: "focus-marker", protocol: .vmess))
        let host = NSHostingView(rootView: ConfigFormView(item: model, onClose: {}))
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let remark = try #require(field(in: host, value: "focus-marker"))
        try #require(window.makeFirstResponder(remark))
        let editor = try #require(remark.currentEditor())
        let changes: [() -> Void] = [
            { model.editingProtocol = .trojan },
            { model.network = .ws },
            { model.network = .tcp },
            { model.editingProtocol = .vless },
            { model.security = .reality },
            { model.security = .tls },
            { model.editingProtocol = .wireguard },
            { model.editingProtocol = .vmess }
        ]
        for _ in 0..<3 {
            for change in changes {
                change()
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                #expect(field(in: host, value: "focus-marker") === remark)
                #expect(window.firstResponder === editor)
            }
        }
        #expect(window.endPageEditing())
        #expect(remark.currentEditor() == nil)
        try #require(window.makeFirstResponder(remark))
        #expect(window.windowShouldClose(window))
        #expect(remark.currentEditor() == nil)
    }

    @Test func filePanelFollowsAttachedSheet() async throws {
        let window = makeWindow()
        let sheet = makeWindow()
        #expect(visiblePresentationWindow(window) == nil)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        try #require(visiblePresentationWindow(window) === window)
        #expect(openPanelParent(window) === window)
        window.beginSheet(sheet, completionHandler: nil)
        defer { window.endSheet(sheet) }
        for _ in 0..<40 where !sheet.isVisible { try await Task.sleep(for: .milliseconds(10)) }
        #expect(openPanelParent(window) === sheet)
    }
}
