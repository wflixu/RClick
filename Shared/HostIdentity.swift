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

    static func read(in directory: URL? = nil) throws -> HostIdentity? {
        let url = try fileURL(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(HostIdentity.self, from: data)
    }

    static func write(_ identity: HostIdentity, in directory: URL? = nil) throws {
        let url = try fileURL(in: directory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(identity)
        try data.write(to: url, options: .atomic)
    }

    private static func fileURL(in directory: URL?) throws -> URL {
        guard let directory = directory ?? FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedAppGroup.identifier
        ) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return directory.appendingPathComponent(fileName)
    }
}
