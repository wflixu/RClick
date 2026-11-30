import AppKit
import Combine
import Darwin

/// 同一 bundle ID 的多个副本里，只有拿到锁并完成启动的那一个处理 Finder 操作。
///
/// 选优顺序仍是版本、启动时间、PID。当前进程的这三项和 bundle URL 在启动时固定，
/// 不在 bundle 被替换之后重新读取。锁文件描述符一直持有到进程结束，退出时不解锁、不删除。
@MainActor
final class SingleInstanceGuard: ObservableObject {
    enum Phase: Equatable {
        case checking
        case waitingForExit(bundlePath: String)
        case acquired
        case active
        case alreadyRunning
        case yielding
        case failed(String)
    }

    struct InstanceInfo: Codable, Equatable {
        let version: String
        let launchDate: Date
        let pid: pid_t
    }

    struct Competitor: Equatable {
        let info: InstanceInfo
        let bundlePath: String
    }

    struct Snapshot {
        let instanceID: UUID
        let info: InstanceInfo
        let bundleURL: URL
    }

    @Published private(set) var phase: Phase = .checking
    private(set) var didBecomeActive = false
    let snapshot: Snapshot
    var instanceID: UUID { snapshot.instanceID }

    var onPhaseChange: ((Phase) -> Void)?

    private let containerURL: URL?
    private let participatesInElection: Bool
    private let terminatesProcess: Bool
    private let peerProvider: (() -> [Competitor])?
    private var candidateFile: URL?
    private var lockFD: Int32 = -1
    private var holdsLock = false
    private var monitorTask: Task<Void, Never>?

    init(
        containerURL: URL? = nil,
        participatesInElection: Bool? = nil,
        terminatesProcess: Bool = true,
        peers: (() -> [Competitor])? = nil
    ) {
        let bundleURL = Bundle.main.bundleURL
        let version = Bundle(url: bundleURL)?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let pid = ProcessInfo.processInfo.processIdentifier
        snapshot = Snapshot(
            instanceID: UUID(),
            info: InstanceInfo(
                version: version,
                launchDate: NSRunningApplication.current.launchDate ?? .distantPast,
                pid: pid
            ),
            bundleURL: bundleURL
        )
        self.containerURL = containerURL
        self.participatesInElection = participatesInElection ?? !Self.isRunningUnderXCTest
        self.terminatesProcess = terminatesProcess
        self.peerProvider = peers
    }

    /// 版本高者留下；版本相同则后启动的留下；启动时间也相同则 PID 较小者留下。
    static func shouldKeepSelf(current: InstanceInfo, other: InstanceInfo) -> Bool {
        let versionOrder = Version.compare(current.version, other.version)
        if versionOrder != .orderedSame {
            return versionOrder == .orderedDescending
        }
        if current.launchDate != other.launchDate {
            return current.launchDate > other.launchDate
        }
        return current.pid < other.pid
    }

    /// 选优、取锁，并等到没有更该留下、也没有尚未退出的同 bundle 副本。
    /// 自己落败时立刻退出，即使锁已经在手里，也不和对方互相等待。
    func acquire() async throws -> Bool {
        if !participatesInElection {
            setPhase(.acquired)
            return true
        }
        setPhase(.checking)
        try openLockAndRegisterCandidate()
        while !Task.isCancelled {
            let others = competingInstances()
            if others.contains(where: { !Self.shouldKeepSelf(current: snapshot.info, other: $0.info) }) {
                setPhase(.alreadyRunning)
                if terminatesProcess {
                    NSApp.terminate(nil)
                }
                return false
            }
            if !holdsLock {
                holdsLock = flock(lockFD, LOCK_EX | LOCK_NB) == 0
            }
            if !holdsLock || !others.isEmpty {
                setPhase(.waitingForExit(bundlePath: others.first?.bundlePath ?? ""))
                try await Task.sleep(for: .milliseconds(500))
                continue
            }
            setPhase(.acquired)
            return true
        }
        return false
    }

    /// 再次确认自己仍然该留下，然后写下宿主身份。只有这一步成功后才接受 Finder 请求。
    func activate() throws -> Bool {
        guard phase == .acquired else { return false }
        if !participatesInElection {
            didBecomeActive = true
            setPhase(.active)
            return true
        }
        if competingInstances().contains(where: { !Self.shouldKeepSelf(current: snapshot.info, other: $0.info) }) {
            setPhase(.alreadyRunning)
            if terminatesProcess {
                NSApp.terminate(nil)
            }
            return false
        }
        if participatesInElection {
            guard holdsLock else { return false }
        }
        let identity = HostIdentity(
            instanceID: snapshot.instanceID,
            processID: snapshot.info.pid,
            launchDate: snapshot.info.launchDate,
            bundleURL: snapshot.bundleURL
        )
        try HostIdentityStore.write(identity)
        didBecomeActive = true
        setPhase(.active)
        startMonitoring()
        return true
    }

    func acceptsRequests(for instanceID: UUID) -> Bool {
        phase == .active && snapshot.instanceID == instanceID
    }

    /// 进入让位状态并停止接受业务。不关闭锁文件。
    func beginTermination() {
        setPhase(.yielding)
        if let candidateFile {
            try? FileManager.default.removeItem(at: candidateFile)
            self.candidateFile = nil
        }
    }

    private func competingInstances() -> [Competitor] {
        peerProvider?() ?? Self.livePeers(excluding: snapshot.info.pid, candidateDirectory: candidateFile?.deletingLastPathComponent())
    }

    func fail(_ message: String) {
        setPhase(.failed(message))
    }

    private func startMonitoring() {
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.phase == .active else { return }
                let hasPreferredPeer = self.competingInstances().contains {
                    !Self.shouldKeepSelf(current: self.snapshot.info, other: $0.info)
                }
                if hasPreferredPeer {
                    self.beginTermination()
                    if self.terminatesProcess {
                        NSApp.terminate(nil)
                    }
                    return
                }
            }
        }
    }

    private func setPhase(_ newPhase: Phase) {
        guard phase != newPhase else { return }
        if phase == .active {
            monitorTask?.cancel()
            monitorTask = nil
        }
        phase = newPhase
        onPhaseChange?(newPhase)
    }

    private func openLockAndRegisterCandidate() throws {
        guard lockFD < 0 else { return }
        let directory = try resolvedContainerURL()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let candidates = directory.appendingPathComponent("instance-candidates", isDirectory: true)
        try FileManager.default.createDirectory(at: candidates, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("main-instance.lock").path
        let fd = path.withCString { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(0o600)) }
        guard fd >= 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
        if fchmod(fd, mode_t(0o600)) != 0 {
            Darwin.close(fd)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
        lockFD = fd

        // 沙盒可能读不到其他副本的 Info.plist。参与选优的副本各自登记启动时的版本号。
        let file = candidates.appendingPathComponent("\(snapshot.info.pid).json")
        do {
            try JSONEncoder().encode(snapshot.info).write(to: file, options: .atomic)
        } catch {
            Darwin.close(fd)
            lockFD = -1
            throw error
        }
        candidateFile = file
    }

    private func resolvedContainerURL() throws -> URL {
        if let containerURL { return containerURL }
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedAppGroup.identifier
        ) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "The App Group container is not available."
            ])
        }
        return url
    }

    private static func livePeers(excluding pid: pid_t, candidateDirectory: URL?) -> [Competitor] {
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != pid && !$0.isTerminated }
            .map { application in
                let url = application.bundleURL
                let peerPID = application.processIdentifier
                let launchDate = application.launchDate ?? .distantPast
                let recordedVersion = candidateDirectory.flatMap { directory -> String? in
                    let file = directory.appendingPathComponent("\(peerPID).json")
                    guard let data = try? Data(contentsOf: file),
                          let info = try? JSONDecoder().decode(InstanceInfo.self, from: data),
                          info.pid == peerPID,
                          info.launchDate == launchDate else { return nil }
                    return info.version
                }
                let version = recordedVersion ?? url.flatMap {
                    Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                } ?? "0"
                return Competitor(
                    info: InstanceInfo(
                        version: version,
                        launchDate: launchDate,
                        pid: peerPID
                    ),
                    bundlePath: url?.path ?? ""
                )
            }
    }

    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") }
    }
}
