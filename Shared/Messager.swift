//
//  Messager.swift
//  RClick
//
//  进程间通信（IPC）管理器
//  基于：DistributedNotificationCenter + Codable 协议
//

import Foundation
import OSLog
import AppKit
import CryptoKit

// MARK: - 消息类型枚举

/// 主程序发送给 Extension 的消息类型
enum MainToExtensionAction: String, Codable {
    /// 发送完整菜单配置
    case menuConfig = "menu-config"
    /// 主程序启动通知
    case running = "running"
    /// 主程序退出通知
    case quit = "quit"
    /// 确认已收到点击事件（用于扩展判断主程序是否可通信）
    case actionAck = "action-ack"
}

/// Extension 发送给主程序的消息类型
enum ExtensionToMainAction: String, Codable {
    /// 菜单点击事件
    case click = "click"
    /// 心跳消息
    case heartbeat = "heartbeat"
    /// 请求菜单配置
    case requestConfig = "request-config"
}

// MARK: - 消息载荷

/// 菜单配置消息载荷
struct MenuConfigPayload: Codable {
    /// 菜单版本号，用于防重复和防乱序
    let version: Int
    /// 动作菜单项列表
    let actions: [ActionMenuItem]
    /// 应用菜单项列表
    let apps: [AppMenuItem]
    /// 新建文件菜单项列表
    let newFiles: [NewFileMenuItem]
    /// 常用目录菜单项列表
    let commonDirs: [CommonDirMenuItem]
    /// 是否折叠动作菜单（默认 false）
    let actionsCollapsed: Bool
    /// 是否折叠应用菜单（默认 false）
    let appsCollapsed: Bool
    /// 是否折叠新建文件菜单（默认 true）
    let newFilesCollapsed: Bool
    /// 是否折叠常用目录菜单（默认 true）
    let commonDirsCollapsed: Bool
    /// 应用图标样式：0=无图标 1=简单图标（单色 template） 2=原始图标（默认）
    let iconStyle: Int

    init(
        version: Int = 1,
        actions: [ActionMenuItem] = [],
        apps: [AppMenuItem] = [],
        newFiles: [NewFileMenuItem] = [],
        commonDirs: [CommonDirMenuItem] = [],
        actionsCollapsed: Bool = false,
        appsCollapsed: Bool = false,
        newFilesCollapsed: Bool = true,
        commonDirsCollapsed: Bool = true,
        iconStyle: Int = RCAppIconStyle.simple.rawValue
    ) {
        self.version = version
        self.actions = actions
        self.apps = apps
        self.newFiles = newFiles
        self.commonDirs = commonDirs
        self.actionsCollapsed = actionsCollapsed
        self.appsCollapsed = appsCollapsed
        self.newFilesCollapsed = newFilesCollapsed
        self.commonDirsCollapsed = commonDirsCollapsed
        self.iconStyle = iconStyle
    }

    private enum CodingKeys: String, CodingKey {
        case version, actions, apps, newFiles, commonDirs
        case actionsCollapsed, appsCollapsed, newFilesCollapsed, commonDirsCollapsed
        case iconStyle
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        actions = try values.decode([ActionMenuItem].self, forKey: .actions)
        apps = try values.decode([AppMenuItem].self, forKey: .apps)
        newFiles = try values.decode([NewFileMenuItem].self, forKey: .newFiles)
        commonDirs = try values.decode([CommonDirMenuItem].self, forKey: .commonDirs)
        actionsCollapsed = try values.decode(Bool.self, forKey: .actionsCollapsed)
        appsCollapsed = try values.decode(Bool.self, forKey: .appsCollapsed)
        newFilesCollapsed = try values.decode(Bool.self, forKey: .newFilesCollapsed)
        commonDirsCollapsed = try values.decode(Bool.self, forKey: .commonDirsCollapsed)
        // Payloads produced before icon styles existed used original app icons.
        iconStyle = try values.decodeIfPresent(Int.self, forKey: .iconStyle) ?? RCAppIconStyle.original.rawValue
    }

}

/// 点击事件消息载荷
struct ClickEventPayload: Codable {
    /// 点击的菜单项 ID
    let itemId: String
    /// 菜单项类型
    let itemType: MenuItemType
    /// 目标文件/目录路径列表
    let target: [String]
    /// 触发来源
    let trigger: MenuTrigger
    /// 点击时是否按住 Option。「直接删除」据此跳过确认
    let optionKeyPressed: Bool?

    init(
        itemId: String,
        itemType: MenuItemType,
        target: [String] = [],
        trigger: MenuTrigger,
        optionKeyPressed: Bool? = nil
    ) {
        self.itemId = itemId
        self.itemType = itemType
        self.target = target
        self.trigger = trigger
        self.optionKeyPressed = optionKeyPressed
    }
}

// MARK: - 辅助类型

/// 运行状态消息载荷（用于通知 Extension 主程序运行状态）
struct RunningPayload: Codable {
    /// 监听目录列表
    let directories: [String]

    init(directories: [String] = []) {
        self.directories = directories
    }
}

/// 菜单项类型
enum MenuItemType: String, Codable {
    case action = "action"  // 动作菜单
    case app = "app"  // 应用菜单
    case newFile = "new-file"  // 新建文件
    case commonDir = "common-dir"  // 常用目录
}

/// 触发来源
enum MenuTrigger: String, Codable {
    /// 选中文件/文件夹右键
    case contextualItems = "ctx-items"
    /// 空白处右键
    case contextualContainer = "ctx-container"
    /// 侧边栏右键
    case contextualSidebar = "ctx-sidebar"
    /// 工具栏
    case toolbar = "toolbar"
}

/// 项目类型（文件/文件夹）
enum ItemType: String, Codable {
    case file = "file"
    case folder = "folder"
    case unknown = "unknown"
}

// MARK: - 消息结构

/// 主程序发给扩展的一封信。扩展用 instanceID 核对宿主，用 requestID 结束对应点击的等待。
struct MainAppMessage {
    let instanceID: UUID
    let requestID: UUID?
    let signedData: Data?
}

/// 扩展发给主程序的一封信。点击的 requestID 就是这封信的 id。
struct ExtensionMessage {
    let requestID: UUID
    let targetInstanceID: UUID?
    let signedData: Data?
}

/// 主程序发送给 Extension 的消息（带签名）
struct MainToExtensionMessage: Codable {
    /// 消息 ID，用于追踪和去重
    let id: UUID
    /// 发出这封消息的主实例
    let instanceID: UUID
    /// 点击确认回带扩展生成的请求 ID；其他消息为空
    let requestID: UUID?
    /// 消息类型
    let action: MainToExtensionAction
    /// JSON 编码的签名载荷数据（SignedPayload）
    let signedData: Data?

    init<T: Codable>(
        id: UUID = UUID(),
        action: MainToExtensionAction,
        instanceID: UUID,
        requestID: UUID? = nil,
        data: T? = nil
    ) {
        self.id = id
        self.instanceID = instanceID
        self.requestID = requestID
        self.action = action

        // 对 payload 进行签名
        if let data = data {
            do {
                let signedPayload = try MessageSecurity.sign(data)
                self.signedData = try? JSONEncoder().encode(signedPayload)
            } catch {
                self.signedData = nil
            }
        } else {
            self.signedData = nil
        }
    }
}

/// Extension 发送给主程序的消息（带签名）
struct ExtensionToMainMessage: Codable {
    /// 消息 ID。点击消息里它同时是 requestID。
    let id: UUID
    /// 消息类型
    let action: ExtensionToMainAction
    /// 点击要交给的主实例。心跳和配置请求不指定目标。
    let targetInstanceID: UUID?
    /// JSON 编码的签名载荷数据（SignedPayload）
    let signedData: Data?

    init<T: Codable>(
        id: UUID = UUID(),
        action: ExtensionToMainAction,
        targetInstanceID: UUID? = nil,
        data: T? = nil
    ) {
        self.id = id
        self.action = action
        self.targetInstanceID = targetInstanceID

        // 对 payload 进行签名
        if let data = data {
            do {
                let signedPayload = try MessageSecurity.sign(data)
                self.signedData = try? JSONEncoder().encode(signedPayload)
            } catch {
                self.signedData = nil
            }
        } else {
            self.signedData = nil
        }
    }
}

// MARK: - Logger

/// Logger for Messager operations
private let logger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "RClick",
    category: "Messager"
)

// MARK: - 消息管理器

/// 消息管理器 - 处理主程序和 Extension 之间的通信
class Messager: @unchecked Sendable {
    static let shared = Messager()

    // 消息处理器存储
    // 写入：启动阶段主线程注册；读取：DistributedNotificationCenter 回调线程。
    // Swift 6 严格并发下用锁保护，避免数据竞争（原 nonisolated(unsafe) 无同步）。
    private let handlersLock = NSLock()
    nonisolated(unsafe) private var mainToExtensionHandlers: [MainToExtensionAction: (MainAppMessage) -> Void] = [:]
    nonisolated(unsafe) private var extensionToMainHandlers: [ExtensionToMainAction: (ExtensionMessage) -> Void] = [:]

    // 通知名称
    static let mainToExtensionNotification = "RClick.MainToExtension"
    static let extensionToMainNotification = "RClick.ExtensionToMain"

    private let isExtension: Bool

    private init() {
        // 判断当前是否为 Extension 进程
        let bundleId = Bundle.main.bundleIdentifier ?? ""
        self.isExtension = bundleId.hasSuffix(".FinderSyncExt")

        // Danger note: DistributedNotificationCenter 初始化线程安全
        let center = DistributedNotificationCenter.default()
        if isExtension {
            center.addObserver(
                self,
                selector: #selector(handleMainToExtensionMessage(_:)),
                name: NSNotification.Name(Self.mainToExtensionNotification),
                object: nil
            )
        } else {
            center.addObserver(
                self,
                selector: #selector(handleExtensionToMainMessage(_:)),
                name: NSNotification.Name(Self.extensionToMainNotification),
                object: nil
            )
        }
    }

    // MARK: - 发送消息（nonisolated，不访问 @MainActor 状态）

    /// 主程序发送消息给 Extension
    func sendToExtension<T: Codable>(
        _ action: MainToExtensionAction,
        from instanceID: UUID,
        requestID: UUID? = nil,
        data: T? = nil
    ) {
        let message = MainToExtensionMessage(
            action: action,
            instanceID: instanceID,
            requestID: requestID,
            data: data
        )
        sendMessage(message, via: Self.mainToExtensionNotification)
        logger.debug("Sent to extension: \(action.rawValue)")
    }

    /// Extension 发送消息给主程序
    func sendToMain<T: Codable>(
        _ action: ExtensionToMainAction,
        requestID: UUID = UUID(),
        targetInstanceID: UUID? = nil,
        data: T? = nil
    ) {
        let message = ExtensionToMainMessage(
            id: requestID,
            action: action,
            targetInstanceID: targetInstanceID,
            data: data
        )
        sendMessage(message, via: Self.extensionToMainNotification)
        logger.debug("Sent to main: \(action.rawValue)")
    }

    /// 发送消息到通知中心
    private func sendMessage(_ message: some Encodable, via notificationName: String) {
        guard let jsonData = try? JSONEncoder().encode(message) else {
            logger.error("Failed to encode message")
            return
        }

        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            logger.error("Failed to convert message to string")
            return
        }

        logger.debug("Sending message via \(notificationName)")
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(notificationName),
            object: jsonString,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    // MARK: - 注册处理器

    /// Extension 注册主程序消息处理器
    func onMainMessage(_ action: MainToExtensionAction, handler: @escaping (MainAppMessage) -> Void) {
        handlersLock.lock()
        mainToExtensionHandlers[action] = handler
        handlersLock.unlock()
    }

    /// 主程序注册 Extension 消息处理器
    func onExtensionMessage(_ action: ExtensionToMainAction, handler: @escaping (ExtensionMessage) -> Void) {
        handlersLock.lock()
        extensionToMainHandlers[action] = handler
        handlersLock.unlock()
    }

    /// 清掉主应用注册的扩展消息处理器。已排队的回调在执行前仍要自己再核对身份。
    func removeExtensionHandlers() {
        handlersLock.lock()
        extensionToMainHandlers.removeAll()
        handlersLock.unlock()
    }

    // MARK: - 处理消息

    @objc private func handleMainToExtensionMessage(_ notification: NSNotification) {
        guard let jsonString = notification.object as? String,
              let jsonData = jsonString.data(using: .utf8) else {
            logger.error("Invalid message format")
            return
        }

        do {
            let message = try JSONDecoder().decode(MainToExtensionMessage.self, from: jsonData)
            logger.debug("Received main-to-extension message: \(message.action.rawValue)")

            handlersLock.lock()
            let handler = mainToExtensionHandlers[message.action]
            handlersLock.unlock()

            if let handler {
                handler(MainAppMessage(
                    instanceID: message.instanceID,
                    requestID: message.requestID,
                    signedData: message.signedData
                ))
            } else {
                logger.warning("No handler registered for action: \(message.action.rawValue)")
            }
        } catch {
            logger.error("Failed to decode message: \(error)")
        }
    }

    @objc private func handleExtensionToMainMessage(_ notification: NSNotification) {
        guard let jsonString = notification.object as? String,
              let jsonData = jsonString.data(using: .utf8) else {
            logger.error("Invalid message format")
            return
        }

        do {
            let message = try JSONDecoder().decode(ExtensionToMainMessage.self, from: jsonData)
            logger.debug("Received extension-to-main message: \(message.action.rawValue)")

            handlersLock.lock()
            let handler = extensionToMainHandlers[message.action]
            handlersLock.unlock()

            if let handler {
                handler(ExtensionMessage(
                    requestID: message.id,
                    targetInstanceID: message.targetInstanceID,
                    signedData: message.signedData
                ))
            } else {
                logger.warning("No handler registered for action: \(message.action.rawValue)")
            }
        } catch {
            logger.error("Failed to decode message: \(error)")
        }
    }

    // MARK: - 便捷方法

    /// 主程序发送菜单配置给 Extension
    func sendMenuConfig(_ config: MenuConfigPayload, from instanceID: UUID) {
        sendToExtension(.menuConfig, from: instanceID, data: config)
    }

    /// 发送主程序启动通知
    func sendRunningNotification(from instanceID: UUID, directories: [String] = []) {
        let payload = RunningPayload(directories: directories)
        sendToExtension(.running, from: instanceID, data: payload)
    }

    /// 发送主程序退出通知
    func sendQuitNotification(from instanceID: UUID) {
        sendToExtension(.quit, from: instanceID, data: Optional<Int>.none)
    }

    /// 发送点击事件确认。requestID 必须是扩展当初发出的那一次点击。
    func sendActionAck(requestID: UUID, from instanceID: UUID) {
        sendToExtension(.actionAck, from: instanceID, requestID: requestID, data: Optional<Int>.none)
    }

    /// Extension 发送心跳
    func sendHeartbeat() {
        sendToMain(.heartbeat, data: Optional<Int>.none)
    }

    /// 请求菜单配置
    func requestMenuConfig() {
        sendToMain(.requestConfig, data: Optional<Int>.none)
    }

    /// Extension 发送点击事件。requestID 由扩展生成，主程序原样放进 ack。
    func sendClickEvent(_ event: ClickEventPayload, requestID: UUID, targetInstanceID: UUID) {
        sendToMain(.click, requestID: requestID, targetInstanceID: targetInstanceID, data: event)
    }

    // MARK: - 解码辅助

    /// 解码数据为指定类型
    func decode<T: Codable>(_ data: Data?) -> T? {
        guard let data = data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// 解码并验证签名的数据为指定类型
    func decodeSignedData<T: Codable>(_ signedData: Data?, as type: T.Type = T.self) -> T? {
        guard let signedData = signedData else { return nil }

        do {
            let signedPayload = try JSONDecoder().decode(SignedPayload<T>.self, from: signedData)

            if MessageSecurity.verify(signedPayload) {
                return signedPayload.payload
            } else {
                logger.warning("Message signature verification failed, dropping message")
                return nil
            }
        } catch {
            logger.error("Failed to decode signed data: \(error)")
            return nil
        }
    }
}
