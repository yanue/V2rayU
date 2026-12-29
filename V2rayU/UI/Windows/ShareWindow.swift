//
//  ShareWindow.swift
//  V2rayU
//
//  Created by yanue on 2025/9/19.
//


import SwiftUI

// MARK: - AppKit 窗口控制
@MainActor
class ShareWindowManager {
    static let shared = ShareWindowManager()
    private var windowController: NSWindowController?
    
    func openShareWindow(item: ProfileModel) {
        // 1. 切回常规模式（显示 Dock 图标、主菜单）
        NSApp.setActivationPolicy(.regular)
        // 2. 激活应用，确保接收键盘事件
        NSApp.activate(ignoringOtherApps: true)

        // 3.1 每次重新构建 SwiftUI 内容视图（确保 onAppear 触发 regenerate）
        let contentView = ShareQrCodeView(profile: item) {
            self.windowController?.close()
        }
            .environment(\.locale, LanguageManager.shared.currentLocale)

        let hostingVC = NSHostingController(rootView: contentView)
        if #available(macOS 13.0, *) {
            // Prevent SwiftUI from animating/resizing the NSWindow in
            // response to transient content-size changes during layout.
            hostingVC.sizingOptions = []
        }

        crashBreadcrumb("open share window")
        if let windowController = windowController, let window = windowController.window {
            // 复用窗口：替换 contentViewController。
            // 先放掉输入焦点并移出旧界面, 避免 SwiftUI 在旧界面被拆掉后仍去处理它的焦点(疑似 AttributeGraph 崩溃的触发点)
            window.makeFirstResponder(nil)
            window.contentViewController = nil
            window.contentViewController = hostingVC
            window.setContentSize(NSSize(width: 760, height: 600))
        } else {
            // 第一次：初始化自定义窗口
            let window = BaseWindow(
                contentRect: .zero,
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )

            // 3.3 关键：设置代理，触发 windowWillClose 等
            window.delegate = window

            // 3.4 配置窗口内容和大小
            window.contentViewController = hostingVC
            window.setContentSize(NSSize(width: 760, height: 600))
            window.title = "V2rayU"
            window.center()
            window.isReleasedWhenClosed = false

            // 3.5 包装成 NSWindowController
            windowController = NSWindowController(window: window)
        }
        
        // 4. 显示并确保成为 key window
        if let win = windowController?.window, win.isMiniaturized {
            win.deminiaturize(nil)
        }
        windowController?.showWindow(nil)
        if let win = windowController?.window {
            win.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak win] in
                guard let win, win.isVisible, !win.isMiniaturized else { return }
                win.orderFrontRegardless()
            }
        }
    }
}
