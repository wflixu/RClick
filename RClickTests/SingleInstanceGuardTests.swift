import Foundation
import Testing

@testable import RClick

/// 更新检查和单实例收敛共用 `Version.compare`。两边规则一旦分叉，会出现
/// 「更新器认为有新版本、实例守护认为旧副本更新」这种自相矛盾的行为，所以把
/// 比较规则本身钉住。版本比较仍服务于实例选优。
struct VersionTests {
    @Test func comparesNumericSegments() {
        #expect(Version.compare("2.3.3", "2.3.2") == .orderedDescending)
        #expect(Version.compare("2.3.10", "2.3.9") == .orderedDescending)
        #expect(Version.compare("2.4", "2.3.9") == .orderedDescending)
        #expect(Version.compare("2.3.3", "2.4") == .orderedAscending)
    }

    @Test func treatsMissingSegmentsAsZero() {
        #expect(Version.compare("2.3", "2.3.0") == .orderedSame)
        #expect(Version.compare("2.3", "2.3.1") == .orderedAscending)
    }

    @Test func equalVersionsCompareSame() {
        #expect(Version.compare("2.3.3", "2.3.3") == .orderedSame)
    }
}

/// 更新后旧副本可能还活着（废纸篓、下载目录、挂载的 DMG）。两个进程都会响应
/// Finder 扩展的点击，必须收敛成一个。这里钉住"谁留下"的判定，以及锁被其他进程
/// 占住时不会超时接管。
@MainActor
struct SingleInstanceGuardTests {
    private let earlier = Date(timeIntervalSince1970: 1_000)
    private let later = Date(timeIntervalSince1970: 2_000)

    private func info(_ version: String, _ launchDate: Date, _ pid: pid_t) -> SingleInstanceGuard.InstanceInfo {
        .init(version: version, launchDate: launchDate, pid: pid)
    }

    @Test func newestVersionWins() {
        #expect(SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.3", earlier, 200),
            other: info("2.3.0", later, 100)
        ))
    }

    @Test func olderVersionQuits() {
        #expect(!SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.0", later, 100),
            other: info("2.3.3", earlier, 200)
        ))
    }

    @Test func sameVersionKeepsTheLaterLaunch() {
        // 用户刚打开的副本才该留下：从 Xcode 跑 Debug 构建不该被正式版挤掉
        #expect(SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.3", later, 200),
            other: info("2.3.3", earlier, 100)
        ))
        #expect(!SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.3", earlier, 100),
            other: info("2.3.3", later, 200)
        ))
    }

    @Test func sameVersionAndLaunchTimeKeepsLowerPID() {
        // 同时启动时用 PID 决胜，保证两个进程不会互相终止
        #expect(SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.3", earlier, 100),
            other: info("2.3.3", earlier, 200)
        ))
        #expect(!SingleInstanceGuard.shouldKeepSelf(
            current: info("2.3.3", earlier, 200),
            other: info("2.3.3", earlier, 100)
        ))
    }

    @Test func loserReturnsWithoutWaitingEvenIfItCouldHoldTheLock() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let guardObject = makeGuard(directory: directory, peers: {
            [SingleInstanceGuard.Competitor(
                info: .init(version: "9.0.0", launchDate: earlier, pid: 10),
                bundlePath: "/Applications/Newer RClick.app"
            )]
        })
        let started = Date()
        let acquired = try await guardObject.acquire()
        #expect(!acquired)
        #expect(guardObject.phase == .alreadyRunning)
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(!guardObject.acceptsRequests(for: guardObject.instanceID))
    }

    @Test func doesNotTakeOverWhileAnOlderCopyIsStillListed() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = "/Users/example/Old RClick.app"
        let guardObject = makeGuard(directory: directory, peers: {
            [SingleInstanceGuard.Competitor(
                info: .init(version: "0.1.0", launchDate: earlier, pid: 10),
                bundlePath: path
            )]
        })
        let task = Task { try await guardObject.acquire() }
        try await Task.sleep(for: .milliseconds(800))
        #expect(guardObject.phase == .waitingForExit(bundlePath: path))
        task.cancel()
        _ = try? await task.value
        #expect(guardObject.phase == .waitingForExit(bundlePath: path))
    }

    @Test func crashedLockHolderReleasesTheLock() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lockPath = directory.appendingPathComponent("main-instance.lock").path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c",
            """
            import fcntl, os, sys, time
            fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            sys.stdout.write("locked\\n")
            sys.stdout.flush()
            time.sleep(60)
            """,
            lockPath,
        ]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readData(ofLength: 7)
        #expect(String(data: data, encoding: .utf8) == "locked\n")

        let guardObject = makeGuard(directory: directory, peers: { [] })
        let task = Task { try await guardObject.acquire() }
        try await Task.sleep(for: .milliseconds(700))
        #expect(guardObject.phase == .waitingForExit(bundlePath: ""))

        kill(pid_t(process.processIdentifier), SIGKILL)
        process.waitUntilExit()

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if case .acquired = guardObject.phase { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(guardObject.phase == .acquired)
        let acquired = try await task.value
        #expect(acquired)
        #expect(!guardObject.acceptsRequests(for: guardObject.instanceID))
    }

    @Test func testHostDoesNotReplaceTheSavedHostIdentity() async throws {
        let directory = try makeTemporaryDirectory()
        defer {
            HostIdentityStore.setDirectoryOverrideForTesting(nil)
            try? FileManager.default.removeItem(at: directory)
        }
        HostIdentityStore.setDirectoryOverrideForTesting(directory)
        let guardObject = SingleInstanceGuard(
            containerURL: directory,
            participatesInElection: false,
            terminatesProcess: false
        )
        let acquired = try await guardObject.acquire()
        #expect(acquired)
        let activated = try guardObject.activate()
        #expect(activated)
        let recorded = try HostIdentityStore.read()
        #expect(recorded == nil)
    }

    @Test func acceptsRequestsOnlyAfterActivation() async throws {
        let directory = try makeTemporaryDirectory()
        defer {
            HostIdentityStore.setDirectoryOverrideForTesting(nil)
            try? FileManager.default.removeItem(at: directory)
        }
        HostIdentityStore.setDirectoryOverrideForTesting(directory)
        let guardObject = makeGuard(directory: directory, peers: { [] })
        let acquired = try await guardObject.acquire()
        #expect(acquired)
        #expect(!guardObject.acceptsRequests(for: guardObject.instanceID))
        let activated = try guardObject.activate()
        #expect(activated)
        #expect(guardObject.acceptsRequests(for: guardObject.instanceID))
        #expect(!guardObject.acceptsRequests(for: UUID()))
        guardObject.beginTermination()
        #expect(!guardObject.acceptsRequests(for: guardObject.instanceID))
        #expect(guardObject.phase == .yielding)
    }

    @Test func activeInstanceYieldsWhenANewerCopyAppears() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var peers: [SingleInstanceGuard.Competitor] = []
        let guardObject = makeGuard(directory: directory, peers: { peers })
        defer { guardObject.beginTermination() }

        let acquired = try await guardObject.acquire()
        try #require(acquired)
        HostIdentityStore.setDirectoryOverrideForTesting(directory)
        let activated: Bool
        do {
            defer { HostIdentityStore.setDirectoryOverrideForTesting(nil) }
            activated = try guardObject.activate()
        }
        try #require(activated)

        peers = [.init(
            info: .init(version: "9999.0.0", launchDate: later, pid: 10),
            bundlePath: "/Applications/Newer RClick.app"
        )]
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while guardObject.phase == .active && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(guardObject.phase == .yielding)
        #expect(!guardObject.acceptsRequests(for: guardObject.instanceID))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeGuard(
        directory: URL,
        peers: @escaping () -> [SingleInstanceGuard.Competitor]
    ) -> SingleInstanceGuard {
        SingleInstanceGuard(
            containerURL: directory,
            participatesInElection: true,
            terminatesProcess: false,
            peers: peers
        )
    }
}
