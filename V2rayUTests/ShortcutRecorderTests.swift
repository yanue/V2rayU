import AppKit
import KeyboardShortcuts
import SwiftUI
import Testing
@testable import V2rayU

@MainActor @Suite(.serialized) struct ShortcutRecorderTests {
    @Test func recordFromSettingsPage() async throws {
        let navigation = NavigationState.shared
        let oldTab = navigation.mainTab
        let oldSetting = navigation.settingTab
        defer { navigation.mainTab = oldTab; navigation.settingTab = oldSetting }
        navigation.mainTab = .setting
        navigation.settingTab = .shortcuts
        let controller = NSHostingController(rootView: ContentView())
        controller.sizingOptions = []
        let window = BaseWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.delegate = window
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 820, height: 620))
        window.alphaValue = 0
        window.animationBehavior = .none
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(100))
        controller.view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> KeyboardShortcuts.RecorderCocoa? {
            if let field = view as? KeyboardShortcuts.RecorderCocoa, field.shortcutName == .toggleV2rayOnOff { return field }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        let field = try #require(find(controller.view))
        let name = KeyboardShortcuts.Name(UUID().uuidString)
        KeyboardShortcuts.onKeyDown(for: name) {}
        defer {
            KeyboardShortcuts.removeHandler(for: name)
            KeyboardShortcuts.reset(name)
        }
        field.shortcutName = name
        let edit = try #require(field.superview?.subviews.compactMap { $0 as? NSButton }.first)
        for (target, key, code) in [(field as NSView, "k", UInt16(40)), (edit, "j", UInt16(38)), (field, "l", UInt16(37))] {
            let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(100))
            try #require(field.currentEditor() != nil, "hit: \(String(describing: controller.view.hitTest(point)))")
            try #require(field.shortcutName == name)
            let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .shift, .command], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            NSApp.postEvent(down, atStart: false)
            try await Task.sleep(for: .milliseconds(100))
            let expected = try #require(KeyboardShortcuts.Shortcut(event: down))
            #expect(KeyboardShortcuts.getShortcut(for: name) == expected)
            #expect(field.stringValue == expected.description)
            #expect(field.currentEditor() == nil)
        }
    }

    @Test("Record, replace, clear, switch fields and resume after cancellation or focus loss")
    func editShortcut() async throws {
        let name = KeyboardShortcuts.Name(UUID().uuidString)
        let other = KeyboardShortcuts.Name(UUID().uuidString)
        defer { KeyboardShortcuts.reset(name, other) }
        KeyboardShortcuts.setShortcut(.init(.j, modifiers: [.command, .shift]), for: other)
        let host = NSHostingView(rootView: ScrollView {
            VStack {
                ShortcutRecorder(name: name)
                ShortcutRecorder(name: other)
            }.frame(width: 200).padding(8)
        })
        let window = BaseWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.alphaValue = 0
        window.animationBehavior = .none
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        func findRecorder(_ target: KeyboardShortcuts.Name, in view: NSView) -> KeyboardShortcuts.RecorderCocoa? {
            if let field = view as? KeyboardShortcuts.RecorderCocoa, field.shortcutName == target { return field }
            for child in view.subviews {
                if let field = findRecorder(target, in: child) { return field }
            }
            return nil
        }
        let recorder = try #require(findRecorder(name, in: host))
        let second = try #require(findRecorder(other, in: host))
        func click(_ field: KeyboardShortcuts.RecorderCocoa, at rect: NSRect? = nil, dragOut: Bool = false) throws {
            func mouse(_ type: NSEvent.EventType, _ area: NSRect) throws -> NSEvent {
                let point = field.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
                return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            let area = rect ?? field.bounds
            window.sendEvent(try mouse(.leftMouseDown, area))
            window.sendEvent(try mouse(.leftMouseUp, dragOut ? field.bounds : area))
        }
        func record(_ key: String, code: UInt16, in field: KeyboardShortcuts.RecorderCocoa) async throws {
            try click(field)
            try #require(field.currentEditor() != nil)
            func keyEvent(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [.control, .shift, .command], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            }
            let down = try keyEvent(.keyDown)
            let expected = try #require(KeyboardShortcuts.Shortcut(event: down))
            NSApp.postEvent(down, atStart: false)
            NSApp.postEvent(try keyEvent(.keyUp), atStart: false)
            for _ in 0..<50 where field.currentEditor() != nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(KeyboardShortcuts.getShortcut(for: field.shortcutName) == expected)
            #expect(field.currentEditor() == nil)
        }
        try await record("k", code: 40, in: recorder)
        try await record("j", code: 38, in: recorder)
        let cell = try #require(recorder.cell as? NSSearchFieldCell)
        let clear = cell.cancelButtonRect(forBounds: recorder.bounds)
        try click(recorder, at: clear, dragOut: true)
        #expect(KeyboardShortcuts.getShortcut(for: name) != nil)
        try click(recorder, at: clear)
        #expect(KeyboardShortcuts.getShortcut(for: name) == nil)
        #expect(KeyboardShortcuts.getShortcut(for: other) != nil)
        #expect(recorder.stringValue.isEmpty)
        try await record("k", code: 40, in: recorder)
        let saved = KeyboardShortcuts.getShortcut(for: other)
        try click(recorder)
        try click(second)
        #expect(recorder.currentEditor() == nil)
        try #require(second.currentEditor() != nil)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApp.postEvent(escape, atStart: false)
        for _ in 0..<50 where second.currentEditor() != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(second.currentEditor() == nil)
        #expect(KeyboardShortcuts.getShortcut(for: other) == saved)
        let firstSaved = KeyboardShortcuts.getShortcut(for: name)
        try await record("l", code: 37, in: second)
        #expect(KeyboardShortcuts.getShortcut(for: name) == firstSaved)
        try await record("j", code: 38, in: recorder)
        try click(recorder)
        try #require(recorder.currentEditor() != nil)
        window.resignKey()
        #expect(recorder.currentEditor() == nil)
        window.becomeKey()
        await Task.yield()
        try await record("k", code: 40, in: recorder)
    }
}
