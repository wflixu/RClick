//
//  RClickApp.swift
//  RClick
//
//  Created by 李旭 on 2024/4/4.
//
import AppKit
import ApplicationServices
import Foundation
import SwiftUI
import SwiftData

import FinderSync
import os.log

extension NSNotification.Name {
    static let menuConfigShouldUpdate = NSNotification.Name("RClick.menuConfigShouldUpdate")
    static let hostStillRunningRequested = NSNotification.Name("RClick.hostStillRunningRequested")
    static let openSettingsRequested = NSNotification.Name("RClick.openSettingsRequested")
}

@main
struct RClickApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(Key.showMenuBarExtra, store: .group) private var showMenuBarExtra = true

    @Environment(\.openWindow) var openWindow

    @AppLog(category: "main")
    private var logger

    var body: some Scene {
        SettingsWindow(appDelegate: appDelegate)
            .defaultAppStorage(.group)

        // showMenuBarExtra 为 true 时显示菜单条。label 必须用自定义视图
        // （MenuBarExtraLabel）：openSettingsRequested 的订阅挂在那里，默认的
        // 字符串+图片标签里没有我们的代码可挂。
        MenuBarExtra(
            isInserted: $showMenuBarExtra
        ) {
            MenuBarView()
        } label: {
            MenuBarExtraLabel()
        }
        .defaultAppStorage(.group)
    }
}

@MainActor
func notifyHostStillRunning() {
    NotificationCenter.default.post(name: .hostStillRunningRequested, object: nil)
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    @AppLog(category: "AppDelegate")
    private var logger

    let coordinator = SingleInstanceGuard()
    let updateController = UpdateController()
    let aboutProject = AboutProjectModel()

    /// 取得执行权并完成 bootstrap 之后才赋值。等待和失败界面不能读它。
    private(set) var appState: AppState?
    private var pluginActivity = PeerActivity()
    var pluginRunning: Bool { pluginActivity.isActive() }
    var heartBeatCount = 0

    let messager = Messager.shared
    var showMenuBarExtra = UserDefaults.group.bool(forKey: Key.showMenuBarExtra)
    var settingsWindow: NSWindow!

    private var serviceTasks: [Task<Void, Never>] = []
    private var didStopServices = false
    private var didRegisterHandlers = false
    private var finderExtensionReloadAlert: NSAlert?

    override init() {
        super.init()
    }

    // MARK: - 重连机制状态

    /// 最大重试次数
    private let maxRunningMessageRetryCount: Int = 6

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        logger.info("applicationDidFinishLaunching called")
        coordinator.onPhaseChange = { [weak self] phase in
            guard let self else { return }
            switch phase {
            case .yielding:
                self.stopPrimaryServices()
            case .waitingForExit, .failed:
                self.logger.info("showing instance status for \(String(describing: phase), privacy: .public)")
                NotificationCenter.default.post(name: .openSettingsRequested, object: nil)
            default:
                break
            }
        }

        Task { await startPrimaryServices() }
    }

    func startPrimaryServices() async {
        do {
            let acquired = try await coordinator.acquire()
            guard acquired, coordinator.phase == .acquired else { return }
            try SharedDataManager.bootstrap()
            guard coordinator.phase == .acquired else { return }

            let context = ModelContext(SharedDataManager.sharedModelContainer)
            await SharedDataManager.initializeDefaultData(context: context)
            guard coordinator.phase == .acquired else { return }

            let state = AppState.shared
            state.refresh()
            appState = state
            registerHandlers()
            guard coordinator.phase == .acquired else { return }
            guard try coordinator.activate() else { return }

            migrateLegacyLaunchAtLoginSetting()
            decideInitialWindow()
            publishRunningNotification()
            publishMenuConfiguration()
            startRunningMessageRetry()
            if !Self.isRunningTests {
                updateController.start()
            }
        } catch {
            logger.error("primary services failed: \(error.localizedDescription, privacy: .public)")
            coordinator.fail(error.localizedDescription)
        }
    }

    func stopPrimaryServices() {
        guard !didStopServices else { return }
        didStopServices = true
        let shouldAnnounceQuit = coordinator.didBecomeActive
        let instanceID = coordinator.instanceID
        coordinator.beginTermination()
        for task in serviceTasks {
            task.cancel()
        }
        serviceTasks.removeAll()
        messager.removeExtensionHandlers()
        if shouldAnnounceQuit {
            messager.sendQuitNotification(from: instanceID)
        }
    }

    private func decideInitialWindow() {
        // 设置窗口打开策略。注意 RClick 是 LSUIElement 应用，启动时系统不会
        // 激活它（NSApp.isActive 恒为 false），无法用激活状态区分启动来源，
        // 改用两个显式信号：
        // - 扩展离线提示点击 → OpenConfiguration.environment 带 RC_QUIET_LAUNCH=1，
        //   外加 HintClickLaunch 时间戳（环境变量对已运行的 App 无效，见其注释）
        // - 开机自启 → 系统运行时长 < 3 分钟（实测 SMAppService 登录项与手动
        //   open 的 launchd 标签格式一致，环境变量无法区分，时长是唯一可用信号）
        // 其余（手动 open/双击、崩溃后重启）→ 打开设置窗口
        // App 已运行时再次 open 不会重跑本方法，由 applicationShouldHandleReopen
        // 接住，同样打开设置窗口
        // 时长判定仅在登录项开启时参与：用户没开自启就不存在"开机自启"场景，
        // 开机后手动打开的行为与任何时刻一致
        let processInfo = ProcessInfo.processInfo
        let isHintClickLaunch = processInfo.environment["RC_QUIET_LAUNCH"] == "1" || HintClickLaunch.isRecent()
        let isBootLaunch = LaunchAtLogin.isEnabled && processInfo.systemUptime < 180
        let willOpenSettings = !isHintClickLaunch && !isBootLaunch
        logger.info("launch decision: hintClick=\(isHintClickLaunch, privacy: .public) bootLaunch=\(isBootLaunch, privacy: .public) uptime=\(Int(processInfo.systemUptime), privacy: .public)s openSettings=\(willOpenSettings, privacy: .public)")
        if willOpenSettings {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .openSettingsRequested, object: nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// 用户在 App 已运行时再次打开（Finder 双击 / `open` 命令）：launch 流程不会
    /// 重跑，applicationDidFinishLaunching 不再执行——这正是"App 明明开着，
    /// 再点一次却什么都没发生"的原因。这里把它转成与首次手动启动一致的行为：
    /// 调出设置窗口。订阅方是 MenuBarExtra 的标签视图（MenuBarExtraLabel），
    /// 它从启动起就存在。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 提示点击落在「App 已在运行 / 正在退出收尾」的窗口里时，系统忽略
        // RC_QUIET_LAUNCH 环境变量、只派发 reopen——时间戳是识别这种点击的唯一
        // 信号，此时保持静默，不把设置页弹出来
        if HintClickLaunch.isRecent() {
            logger.info("reopen suppressed: recent hint-click launch")
            return true
        }
        logger.info("reopen: hasVisibleWindows=\(flag, privacy: .public)")
        NotificationCenter.default.post(name: .openSettingsRequested, object: nil)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopPrimaryServices()
        logger.info("applicationWillTerminate")
    }

    /// 迁移旧的"开机登录"设置。
    /// 修复前该开关仅写入 UserDefaults("launchAtLogin")，并未真正调用 SMAppService 注册登录项。
    /// 若检测到旧值为开启，则补齐注册，并清除旧标记避免重复迁移。
    private func migrateLegacyLaunchAtLoginSetting() {
        let legacyKey = "launchAtLogin"
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: legacyKey) else { return }

        defaults.removeObject(forKey: legacyKey)

        if !LaunchAtLogin.isEnabled {
            LaunchAtLogin.isEnabled = true
        }
    }

    // MARK: - Message Handlers

    private func registerHandlers() {
        guard !didRegisterHandlers else { return }
        didRegisterHandlers = true

        NotificationCenter.default.addObserver(
            forName: .menuConfigShouldUpdate,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.publishMenuConfiguration()
            }
        }

        NotificationCenter.default.addObserver(
            forName: .hostStillRunningRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.publishRunningNotification()
            }
        }

        logger.info("Registering message handlers")
        messager.onExtensionMessage(.click) { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                guard self.coordinator.acceptsRequests(for: message.targetInstanceID ?? self.coordinator.instanceID)
                else { return }
                guard let event: ClickEventPayload = self.messager.decodeSignedData(message.signedData) else {
                    self.logger.warning("Invalid click event data")
                    return
                }
                guard message.targetInstanceID != nil else {
                    self.showFinderExtensionReloadAlert()
                    return
                }
                self.messager.sendActionAck(requestID: message.requestID, from: self.coordinator.instanceID)
                await self.handleClickEvent(event)
            }
        }

        messager.onExtensionMessage(.heartbeat) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.coordinator.acceptsRequests(for: self.coordinator.instanceID) else { return }
                self.logger.debug("Received heartbeat from extension")
                let reconnected = self.pluginActivity.receive()
                self.publishRunningNotification()
                if reconnected {
                    self.publishMenuConfiguration()
                }
            }
        }

        messager.onExtensionMessage(.requestConfig) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.coordinator.acceptsRequests(for: self.coordinator.instanceID) else { return }
                self.logger.info("Received menu config request from extension")
                self.publishMenuConfiguration()
            }
        }
    }

    private func showFinderExtensionReloadAlert() {
        guard finderExtensionReloadAlert == nil else { return }
        let alert = NSAlert()
        alert.messageText = AppLocalization.localized("Reload the RClick Finder extension")
        alert.informativeText = AppLocalization.localized(
            "Finder is still using the previous version of the RClick extension. In System Settings, turn off the RClick extension and turn it back on. Then try the Finder action again."
        )
        let settingsButton = alert.addButton(withTitle: AppLocalization.localized("Settings…"))
        settingsButton.target = self
        settingsButton.action = #selector(openFinderSettingsFromAlert)
        let laterButton = alert.addButton(withTitle: AppLocalization.localized("Later"))
        laterButton.target = self
        laterButton.action = #selector(dismissFinderExtensionReloadAlert)
        finderExtensionReloadAlert = alert
        alert.layout()
        NSApp.activate()
        alert.window.makeKeyAndOrderFront(nil)
    }

    @objc private func openFinderSettingsFromAlert() {
        dismissFinderExtensionReloadAlert()
        PermissionChecker.openFinderExtensionSettings()
    }

    @objc private func dismissFinderExtensionReloadAlert() {
        finderExtensionReloadAlert?.window.orderOut(nil)
    }

    func publishRunningNotification(directories: [String] = []) {
        guard coordinator.acceptsRequests(for: coordinator.instanceID) else { return }
        messager.sendRunningNotification(from: coordinator.instanceID, directories: directories)
    }

    func publishMenuConfiguration() {
        guard let appState, coordinator.acceptsRequests(for: coordinator.instanceID) else { return }
        let config = RCRuntime.shared.menuService.buildConfig(from: appState)
        messager.sendMenuConfig(config, from: coordinator.instanceID)
        logger.debug("Sent menu configuration to extension: \(config.actions.count) actions, \(config.apps.count) apps")
    }

    func handleClickEvent(_ event: ClickEventPayload) async {
        // 是否跳过删除确认以扩展在菜单构建时定下的标记为准。主程序不再读取
        // 实时按键状态，避免与扩展显示的菜单标题不一致。旧版扩展未携带该字段
        // 时按 false 处理，即弹出确认框——这是安全方向。
        let optionKeyPressed = event.optionKeyPressed ?? false
        logger.info("Click option: payload=\(String(describing: event.optionKeyPressed)) resolved=\(optionKeyPressed)")
        logger.debug("Handling click event: \(event.itemId) type=\(event.itemType.rawValue) trigger=\(event.trigger.rawValue) target=\(event.target)")

        let actionService = RCRuntime.shared.actionService

        switch event.itemType {
        case .app:
            await actionService.openApp(rid: event.itemId, target: event.target)
        case .action:
            await actionService.actionHandler(
                rid: event.itemId,
                target: event.target,
                trigger: event.trigger.rawValue,
                optionKeyPressed: optionKeyPressed
            )
        case .newFile:
            await actionService.createFile(rid: event.itemId, target: event.target)
        case .commonDir:
            await actionService.openCommonDirs(target: event.target)
        }
    }

    // MARK: - 重连机制

    /// 启动 running 消息重试机制（每 5 秒发送一次，持续 30 秒）
    private func startRunningMessageRetry() {
        let task = Task { @MainActor in
            for retryCount in 0..<self.maxRunningMessageRetryCount {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                guard !self.pluginRunning else { break }
                guard self.coordinator.acceptsRequests(for: self.coordinator.instanceID) else { return }
                self.publishRunningNotification()
                self.logger.debug("Sending running message retry \(retryCount + 1)/\(self.maxRunningMessageRetryCount)")
            }
            self.logger.debug("Running message retry completed")
        }
        serviceTasks.append(task)
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") }
    }
}
