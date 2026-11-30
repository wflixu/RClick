//
//  SettingsWindow.swift
//  RClick
//
//  Created by 李旭 on 2024/9/25.
//

import SwiftData
import SwiftUI

struct SettingsWindow: Scene {
    let appDelegate: AppDelegate

    var body: some Scene {
        Window(AppLocalization.localized("Settings"), id: Constants.settingsWindowID) {
            StartupGate(coordinator: appDelegate.coordinator, appDelegate: appDelegate)
                .frame(minWidth: 700, minHeight: 480)
        }
        .commandsRemoved()
        .windowResizability(.contentSize)
        .defaultSize(width: 700, height: 480)
        // SwiftUI Window scene 默认随 App 启动自动打开——常驻后台工具不该如此。
        // 抑制启动时自动弹出，设置窗口只经由菜单栏图标（openWindow(id:)）
        // 或手动打开 App 时展示；离线提示启动保持静默。
        // restorationBehavior 进一步禁止系统还原
        // 上次会话的窗口状态。
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// 主实例尚未 active 时只显示状态。设置内容和数据库都留在 active 分支里。
private struct StartupGate: View {
    @ObservedObject var coordinator: SingleInstanceGuard
    let appDelegate: AppDelegate

    var body: some View {
        if coordinator.phase == .active, let appState = appDelegate.appState {
            SettingsView()
                .environmentObject(appState)
                .environmentObject(appDelegate.updateController)
                .environmentObject(appDelegate.aboutProject)
                .modelContainer(SharedDataManager.sharedModelContainer)
        } else {
            InstanceStatusView(coordinator: coordinator)
        }
    }
}
