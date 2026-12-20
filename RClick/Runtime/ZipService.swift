//
//  ZipService.swift
//  RClick
//
//  ZIP 压缩 / 解压服务：只负责文件操作，权限与界面由 ActionService 处理。
//  使用系统 ditto，行为与 Finder 的「压缩」最接近，也不引入第三方依赖。
//

import Foundation

/// 供 ActionService 注入 mock 的 ZIP 操作接口。
@MainActor
protocol ZipProviding: AnyObject {
    /// 把单个文件夹压成同名 .zip，返回产物 URL。
    func compress(folder: URL) async throws -> URL
    /// 把 zip 解压到 destinationDirectory，返回解压产物 URL。
    func extract(zip: URL, to destinationDirectory: URL) async throws -> URL
}

/// 产物命名：不覆盖已有文件 / 文件夹，重名时追加序号。
nonisolated enum ZipOutputNaming {
    /// 在 directory 中找一个不存在的名字：baseName、baseName 2、baseName 3……
    static func availableURL(in directory: URL, baseName: String, pathExtension: String = "") -> URL {
        let ext = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        let fileManager = FileManager.default
        var index = 1
        while true {
            let name = index == 1 ? "\(baseName)\(ext)" : "\(baseName) \(index)\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }
}

nonisolated enum ZipServiceError: LocalizedError, Sendable {
    case dittoFailed(status: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case .dittoFailed(let status, let message):
            return "ditto exited with status \(status): \(message)"
        }
    }
}

/// 外部命令的结果。
nonisolated struct SubprocessResult: Sendable {
    let status: Int32
    let standardError: String
}

/// 运行外部命令。stderr 重定向到临时文件，避免大量输出填满管道造成死锁。
nonisolated enum SubprocessRunner {
    static func run(executableURL: URL, arguments: [String]) async throws -> SubprocessResult {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            let errorURL = fileManager.temporaryDirectory
                .appendingPathComponent("rclick-subprocess-\(UUID().uuidString).log")
            guard fileManager.createFile(atPath: errorURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            defer { try? fileManager.removeItem(at: errorURL) }

            let errorHandle = try FileHandle(forWritingTo: errorURL)
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errorHandle
            try process.run()
            process.waitUntilExit()
            try? errorHandle.close()

            let data = try Data(contentsOf: errorURL)
            let message = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return SubprocessResult(status: process.terminationStatus, standardError: message)
        }.value
    }
}

@MainActor
final class ZipService: ZipProviding {
    func compress(folder: URL) async throws -> URL {
        let fileManager = FileManager.default
        let parent = folder.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".rclick-zip-\(UUID().uuidString).zip")
        do {
            _ = try await Self.runDitto([
                "-c", "-k", "--sequesterRsrc", "--keepParent",
                folder.path, staging.path,
            ])
            // ditto 完成后再选名字；moveToUniqueName 会在并发命中同名时重新选名重试。
            return try Self.moveToUniqueName(
                staging,
                in: parent,
                baseName: folder.lastPathComponent,
                pathExtension: "zip",
                fileManager: fileManager
            )
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    func extract(zip: URL, to destinationDirectory: URL) async throws -> URL {
        let fileManager = FileManager.default
        // 暂存放目标目录内，保证最后的 move 是同卷重命名。
        let staging = destinationDirectory.appendingPathComponent(".rclick-unzip-\(UUID().uuidString)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            _ = try await Self.runDitto(["-x", "-k", zip.path, staging.path])
            let contents = try fileManager.contentsOfDirectory(
                at: staging,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
            // 与 Finder / Archive Utility 一致：只有单个顶层文件夹时直接用它，
            // 否则新建与 ZIP 同名的文件夹把内容装进去。
            // 分类时忽略隐藏条目（.DS_Store 等）与 __MACOSX，但不删除解出的元数据。
            let visible = contents.filter { item in
                let name = item.lastPathComponent
                return !name.hasPrefix(".") && name != "__MACOSX"
            }
            if visible.count == 1, let only = visible.first, ActionSelectionRules.isDirectory(only) {
                let output = try Self.moveToUniqueName(
                    only,
                    in: destinationDirectory,
                    baseName: only.lastPathComponent,
                    fileManager: fileManager
                )
                // 其余隐藏元数据尽量搬到目标目录，但不覆盖已有同名文件。
                for leftover in contents where leftover != only {
                    let target = destinationDirectory.appendingPathComponent(leftover.lastPathComponent)
                    if !fileManager.fileExists(atPath: target.path) {
                        try? fileManager.moveItem(at: leftover, to: target)
                    }
                }
                try? fileManager.removeItem(at: staging)
                return output
            }
            let baseName = zip.deletingPathExtension().lastPathComponent
            return try Self.moveToUniqueName(
                staging,
                in: destinationDirectory,
                baseName: baseName,
                fileManager: fileManager
            )
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    /// 移动到目录下唯一可用的名字。并发场景下若在选名后被别人抢占，
    /// moveItem 会失败；此时重新选名重试，而不是把已经完成的产物删掉报错。
    private static func moveToUniqueName(
        _ source: URL,
        in directory: URL,
        baseName: String,
        pathExtension: String = "",
        fileManager: FileManager
    ) throws -> URL {
        var lastError: Error?
        for _ in 0..<50 {
            let candidate = ZipOutputNaming.availableURL(
                in: directory,
                baseName: baseName,
                pathExtension: pathExtension
            )
            do {
                try fileManager.moveItem(at: source, to: candidate)
                return candidate
            } catch {
                lastError = error
                if fileManager.fileExists(atPath: candidate.path) { continue }
                throw error
            }
        }
        throw lastError ?? CocoaError(.fileWriteFileExists)
    }

    private nonisolated static func runDitto(_ arguments: [String]) async throws -> String {
        let result = try await SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: arguments
        )
        guard result.status == 0 else {
            throw ZipServiceError.dittoFailed(status: result.status, message: result.standardError)
        }
        return result.standardError
    }
}
