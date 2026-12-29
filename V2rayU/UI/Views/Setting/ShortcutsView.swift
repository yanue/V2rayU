//
//  ShortcutsView.swift
//  V2rayU
//
//  Created by yanue on 2024/12/18.
//

import SwiftUI
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleV2rayOnOff = Self("toggleV2rayOnOff")
    static let switchProxyMode = Self("switchProxyMode")
    static let switchToTunnelMode = Self("switchToTunnelMode")
    static let switchToGlobalMode = Self("switchToGlobalMode")
    static let switchToManualMode = Self("switchToManualMode")
    static let switchToPacMode = Self("switchToPacMode")
    static let viewConfigJson = Self("viewConfigJson")
    static let viewPacFile = Self("viewPacFile")
    static let viewLog = Self("viewLog")
    static let pingSpeed = Self("pingSpeed")
    static let importServers = Self("importServers")
    static let scanQRCode = Self("scanQRCode")
    static let shareQRCode = Self("shareQRCode")
    static let copyHttpProxy = Self("copyHttpProxy")
}

struct ShortcutsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                toggleSection
                proxyModesSection
                viewSection
                toolsSection
            }
            .padding()
        }
    }

    private var toggleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: .Toggle))
                .font(.headline)
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                shortcutRow(
                    label: String(localized: .ToggleV2rayOnOff),
                    name: .toggleV2rayOnOff,
                    icon: "power"
                )

                shortcutRow(
                    label: String(localized: .SwitchProxyMode),
                    name: .switchProxyMode,
                    icon: "arrow.triangle.2.circlepath"
                )
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private var proxyModesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: .ProxyModes))
                .font(.headline)
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                shortcutRow(
                    label: String(localized: .SwitchToTunnelMode),
                    name: .switchToTunnelMode,
                    icon: "network"
                )

                shortcutRow(
                    label: String(localized: .SwitchToGlobalMode),
                    name: .switchToGlobalMode,
                    icon: "globe"
                )

                shortcutRow(
                    label: String(localized: .SwitchToManualMode),
                    name: .switchToManualMode,
                    icon: "hand.raised"
                )

                shortcutRow(
                    label: String(localized: .SwitchToPacMode),
                    name: .switchToPacMode,
                    icon: "doc.text"
                )
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private var viewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: .View))
                .font(.headline)
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                shortcutRow(
                    label: String(localized: .ViewConfigJson),
                    name: .viewConfigJson,
                    icon: "doc.text.magnifyingglass"
                )

                shortcutRow(
                    label: String(localized: .ViewPacFile),
                    name: .viewPacFile,
                    icon: "doc.plaintext"
                )

                shortcutRow(
                    label: String(localized: .ViewCoreLog),
                    name: .viewLog,
                    icon: "list.bullet.rectangle"
                )
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: .Tools))
                .font(.headline)
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                shortcutRow(
                    label: String(localized: .LatencyTest),
                    name: .pingSpeed,
                    icon: "speedometer"
                )

                shortcutRow(
                    label: String(localized: .ImportServersFromClipboard),
                    name: .importServers,
                    icon: "square.and.arrow.down"
                )

                shortcutRow(
                    label: String(localized: .ScanQRCodeFromScreen),
                    name: .scanQRCode,
                    icon: "qrcode.viewfinder"
                )

                shortcutRow(
                    label: String(localized: .ShareQrCode),
                    name: .shareQRCode,
                    icon: "qrcode"
                )

                shortcutRow(
                    label: String(localized: .CopyHttpProxyShellExportLine),
                    name: .copyHttpProxy,
                    icon: "doc.on.clipboard"
                )
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
        }
    }

    private func shortcutRow(label: String, name: KeyboardShortcuts.Name, icon: String) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(.accentColor)
                .frame(width: 20)

            Text(label)
                .frame(maxWidth: .infinity, alignment: .leading)

            ShortcutRecorder(name: name)
                .frame(width: 200)
        }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let name: KeyboardShortcuts.Name

    func makeNSView(context: Context) -> RecorderRow {
        RecorderRow(name: name)
    }

    func updateNSView(_ row: RecorderRow, context: Context) {
        row.recorder.shortcutName = name
    }

    final class RecorderRow: NSStackView {
        let recorder: KeyboardShortcuts.RecorderCocoa
        private var clearing = false

        init(name: KeyboardShortcuts.Name) {
            recorder = KeyboardShortcuts.RecorderCocoa(for: name)
            super.init(frame: .zero)
            orientation = .horizontal
            alignment = .centerY
            recorder.setContentHuggingPriority(.defaultLow, for: .horizontal)
            addArrangedSubview(recorder)
            let edit = NSButton(title: String(localized: .Edit), target: self, action: #selector(beginRecording))
            edit.controlSize = .small
            addArrangedSubview(edit)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            return hit.isDescendant(of: recorder) ? self : hit
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        @objc private func beginRecording() {
            guard let window else { return }
            if recorder.currentEditor() != nil { window.makeFirstResponder(nil) }
            window.makeFirstResponder(recorder)
        }

        private func hitsClear(_ event: NSEvent) -> Bool {
            guard !recorder.stringValue.isEmpty, let cell = recorder.cell as? NSSearchFieldCell else { return false }
            return cell.cancelButtonRect(forBounds: recorder.bounds).contains(recorder.convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            clearing = hitsClear(event)
            if clearing { window?.makeFirstResponder(nil) } else { beginRecording() }
        }

        override func mouseUp(with event: NSEvent) {
            defer { clearing = false }
            guard clearing, hitsClear(event) else { return }
            KeyboardShortcuts.setShortcut(nil, for: recorder.shortcutName)
        }
    }
}
