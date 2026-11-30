import Foundation

/// Finder 扩展用它丢掉旧实例迟到的状态消息。
nonisolated enum HostMessageRouting {
    static func acceptsHostDirectedMessage(messageInstanceID: UUID, recordedInstanceID: UUID?) -> Bool {
        messageInstanceID == recordedInstanceID
    }
}

/// 每个点击等待发送时指定的宿主回复。宿主交接期间，旧请求仍由原宿主确认。
nonisolated struct PendingAckWaits {
    private struct Request {
        let targetInstanceID: UUID
        let timeout: DispatchWorkItem
    }

    private var requests: [UUID: Request] = [:]

    mutating func start(_ requestID: UUID, targetInstanceID: UUID, timeout: DispatchWorkItem) {
        requests[requestID] = Request(targetInstanceID: targetInstanceID, timeout: timeout)
    }

    mutating func acknowledge(_ requestID: UUID, from instanceID: UUID) {
        guard requests[requestID]?.targetInstanceID == instanceID else { return }
        requests.removeValue(forKey: requestID)?.timeout.cancel()
    }

    mutating func expire(_ requestID: UUID) -> Bool {
        requests.removeValue(forKey: requestID) != nil
    }
}

/// 离线时选择要拉起的宿主包。只接受记录里的路径，或从当前 appex 上溯得到并核对 bundle ID 的包。
nonisolated enum HostLaunchSelection {
    struct RunningProcess: Equatable, Sendable {
        let processID: Int32
        let launchDate: Date
        let bundleURL: URL
    }

    static let hostBundleID = RClickIdentity.current.appBundleIdentifier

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
