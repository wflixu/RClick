import Foundation

/// 主应用与 Finder 扩展共用的宿主消息判定。扩展用它丢掉旧实例的迟到消息，主应用用它拒绝错误目标的点击。
nonisolated enum HostMessageRouting {
    static func acceptsHostDirectedMessage(messageInstanceID: UUID, recordedInstanceID: UUID?) -> Bool {
        messageInstanceID == recordedInstanceID
    }

    static func acceptsClick(targetInstanceID: UUID, activeInstanceID: UUID, isActive: Bool) -> Bool {
        isActive && targetInstanceID == activeInstanceID
    }
}

/// 每个点击单独等待自己的 ack。完成一个请求不会取消其他请求。
nonisolated struct PendingAckWaits: Equatable {
    private var requests: Set<UUID> = []

    mutating func start(_ requestID: UUID) {
        requests.insert(requestID)
    }

    @discardableResult
    mutating func finish(_ requestID: UUID) -> Bool {
        requests.remove(requestID) != nil
    }

    func isWaiting(_ requestID: UUID) -> Bool {
        requests.contains(requestID)
    }
}

/// 离线时选择要拉起的宿主包。只接受记录里的路径，或从当前 appex 上溯得到并核对 bundle ID 的包。
nonisolated enum HostLaunchSelection {
    struct RunningProcess: Equatable, Sendable {
        let processID: Int32
        let launchDate: Date
        let bundleURL: URL
    }

    static let hostBundleID = "cn.wflixu.RClick"

    static func launchURL(
        recorded: HostIdentity?,
        runningProcesses: [RunningProcess],
        appexBundleURL: URL,
        bundleIdentifierAt: (URL) -> String?
    ) -> URL? {
        if let recorded,
           runningProcesses.contains(where: { matches($0, identity: recorded) }) {
            return recorded.bundleURL
        }
        if let recorded, bundleIdentifierAt(recorded.bundleURL) == hostBundleID {
            return recorded.bundleURL
        }
        let walked = appexBundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if bundleIdentifierAt(walked) == hostBundleID {
            return walked
        }
        return nil
    }

    private static func matches(_ process: RunningProcess, identity: HostIdentity) -> Bool {
        process.processID == identity.processID
            && process.bundleURL.standardizedFileURL.path == identity.bundleURL.standardizedFileURL.path
            && abs(process.launchDate.timeIntervalSince(identity.launchDate)) < 1
    }
}
