//
//  EditAppSheetView.swift
//  RClick
//
//  Created by Claude on 2026/06/28.
//

import SwiftUI

struct EditAppSheetView: View {
    let app: OpenWithApp
    let appState: AppState

    @Environment(\.dismiss) private var dismiss

    @State private var itemName: String
    @State private var opensNewInstance: Bool
    @State private var opensContainingDir: Bool?

    init(app: OpenWithApp, appState: AppState) {
        self.app = app
        self.appState = appState
        _itemName = State(initialValue: app.itemName)
        _opensNewInstance = State(initialValue: app.opensNewInstance)
        _opensContainingDir = State(initialValue: app.opensContainingDir)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(appLocalized: "Edit App Properties")
                .font(.headline)
                .padding(.top, 20)
                .padding(.bottom, 12)

            Form {
                Section {
                    TextField(AppLocalization.localized("Display Name"), text: $itemName)
                        .textFieldStyle(.roundedBorder)
                } header: {
                    Text(appLocalized: "Display Name")
                }

                Section {
                    Toggle(isOn: $opensNewInstance) {
                        Text(appLocalized: "Open in a new window")
                    }
                } header: {
                    Text(appLocalized: "Window")
                } footer: {
                    Text(appLocalized: "For browser-like apps, launch a new instance instead of opening a new tab in the running one")
                        .foregroundColor(.secondary)
                }

                Section {
                    Picker(selection: $opensContainingDir) {
                        Text(appLocalized: "Follow App Preset").tag(nil as Bool?)
                        Text(appLocalized: "On").tag(true as Bool?)
                        Text(appLocalized: "Off").tag(false as Bool?)
                    } label: {
                        Text(appLocalized: "Open Containing Folder")
                    }
                } footer: {
                    Text(appLocalized: "When a file is selected, open its containing folder instead")
                        .foregroundColor(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button(AppLocalization.localized("Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.escape)

                Button(AppLocalization.localized("Save")) {
                    saveChanges()
                    dismiss()
                }
                .keyboardShortcut(.return)
            }
            .padding(.bottom, 20)
        }
        .frame(width: 400, height: 480)
    }

    private func saveChanges() {
        appState.updateApp(
            id: app.id,
            itemName: itemName,
            // 沙盒下无法可靠地把参数/环境变量传给被启动的 App，输入入口暂时隐藏；
            // 保留已有存储值，避免编辑其他字段时把它们清空。
            arguments: app.arguments,
            environment: app.environment,
            opensNewInstance: opensNewInstance
        )
        appState.updateAppOpensContainingDir(id: app.id, value: opensContainingDir)
        notifyHostStillRunning()
    }
}
