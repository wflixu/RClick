import Foundation

/// 当前负责 Finder 操作的主应用身份。退出后文件保留，作为最近一次成功工作的宿主路径。
nonisolated struct HostIdentity: Codable, Equatable, Sendable {
    let instanceID: UUID
    let processID: Int32
    let launchDate: Date
    let bundleURL: URL
}

/// 在 App Group 容器里原子读写 `main-instance.json`。不创建、不修改 `main-instance.lock`。
nonisolated enum HostIdentityStore {
    private static let fileName = "main-instance.json"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var directoryOverride: URL?

    /// 测试把记录写到临时目录，避免改到用户正在使用的宿主记录。
    static func setDirectoryOverrideForTesting(_ url: URL?) {
        lock.lock()
        directoryOverride = url
        lock.unlock()
    }

    static func read() throws -> HostIdentity? {
        let url = try fileURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(HostIdentity.self, from: data)
    }

    static func write(_ identity: HostIdentity) throws {
        let url = try fileURL()
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(identity)
        try data.write(to: url, options: .atomic)
    }

    private static func fileURL() throws -> URL {
        try containerURL().appendingPathComponent(fileName)
    }

    private static func containerURL() throws -> URL {
        lock.lock()
        let override = directoryOverride
        lock.unlock()
        if let override { return override }
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedAppGroup.identifier
        ) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
}
