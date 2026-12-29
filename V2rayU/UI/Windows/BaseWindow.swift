//
//  BaseWindow.swift
//  V2rayU
//
//  Created by yanue on 2025/8/6.
//

import SwiftUI
import Foundation

// 自定义窗口: 监听快捷键及窗口关闭事件
class BaseWindow: NSWindow, NSWindowDelegate {
    /// 内容区最小尺寸. NSHostingController 会改写 contentMinSize, 单设它拦不住拖拽缩小, 这里在缩放时再卡一次
    var minimumContentSize: NSSize = .zero {
        didSet { contentMinSize = minimumContentSize }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard minimumContentSize != .zero else { return frameSize }
        let minFrame = frameRect(forContentRect: NSRect(origin: .zero, size: minimumContentSize)).size
        return NSSize(width: max(frameSize.width, minFrame.width), height: max(frameSize.height, minFrame.height))
    }

    // 因使用 NSStatusItem 自定义显示tray, 导致打开窗口无法自动监听相关快捷键, 这种手动监听对应的快捷键
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]) == .command,
              let chars = event.charactersIgnoringModifiers?.lowercased()
        else {
            return super.performKeyEquivalent(with: event)
        }

        switch chars {
        case "w":
            self.performClose(nil)
            return true

        case "q":
            NSApp.terminate(nil)
            return true

        default:
            return super.performKeyEquivalent(with: event)
        }
    }
    
    @discardableResult
    func endPageEditing() -> Bool {
        guard attachedSheet == nil, firstResponder is NSTextView else { return true }
        return makeFirstResponder(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        endPageEditing()
        return true
    }
    
    // 监听窗口关闭事件, 所有窗口关闭时,隐藏 dock 图标
    func windowWillClose(_ notification: Notification) {
        crashBreadcrumb("close window \(title)")
        // 延迟检查剩余的窗口
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            // 当前已打开的窗口
            let windows = NSApplication.shared.windows
            // 过滤出用户可见的普通窗口
            let visibleMainWindows = windows.filter { window in
                window.isVisible && window.level == .normal && window.canBecomeMain
            }
            // 如果没有可见的主窗口
            if visibleMainWindows.isEmpty {
                // 隐藏 Dock 图标
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
