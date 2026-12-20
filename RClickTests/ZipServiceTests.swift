import Foundation
import Testing

@testable import RClick

@MainActor
struct ZipServiceTests {
    private func makeRoot() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rclick-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func availableURLNeverOverwritesExistingItems() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("Archive.zip")
        try Data().write(to: existing)

        let next = ZipOutputNaming.availableURL(in: root, baseName: "Archive", pathExtension: "zip")
        #expect(next.lastPathComponent == "Archive 2.zip")

        let folderNext = ZipOutputNaming.availableURL(in: root, baseName: "Sample")
        #expect(folderNext.lastPathComponent == "Sample")
        try FileManager.default.createDirectory(at: folderNext, withIntermediateDirectories: true)
        let folderAfter = ZipOutputNaming.availableURL(in: root, baseName: "Sample")
        #expect(folderAfter.lastPathComponent == "Sample 2")
    }

    @Test func compressThenExtractRoundTrips() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sample", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: source.appendingPathComponent("hello.txt"))

        let service = ZipService()
        let archive = try await service.compress(folder: source)
        #expect(archive.lastPathComponent == "Sample.zip")
        #expect(FileManager.default.fileExists(atPath: archive.path))

        // 同名 zip 已存在时不覆盖
        let second = try await service.compress(folder: source)
        #expect(second.lastPathComponent == "Sample 2.zip")

        let destination = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let output = try await service.extract(zip: archive, to: destination)
        #expect(output.lastPathComponent == "Sample")
        let text = try String(contentsOf: output.appendingPathComponent("hello.txt"), encoding: .utf8)
        #expect(text == "hello")

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix(".rclick-") }
        #expect(leftovers.isEmpty)
    }

    @Test func runnerDrainsLargeStderrWithoutDeadlocking() async throws {
        let result = try await SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                "i=0; while [ $i -lt 5000 ]; do printf 'line %05d 0123456789abcdef\\n' \"$i\" >&2; i=$((i+1)); done; exit 7",
            ]
        )
        #expect(result.status == 7)
        #expect(result.standardError.count > 100_000)
    }

    @Test func hiddenRootMetadataDoesNotAddAnExtraDirectory() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let sample = source.appendingPathComponent("Sample", isDirectory: true)
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: sample.appendingPathComponent("hello.txt"))
        try Data("ds".utf8).write(to: source.appendingPathComponent(".DS_Store"))

        let archive = root.appendingPathComponent("Archive.zip")
        let created = try await SubprocessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-c", "-k", "--sequesterRsrc", source.path, archive.path]
        )
        #expect(created.status == 0)

        let destination = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let output = try await ZipService().extract(zip: archive, to: destination)

        #expect(output.lastPathComponent == "Sample")
        #expect(FileManager.default.fileExists(atPath: output.appendingPathComponent("hello.txt").path))
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("Archive").path))
    }

    @Test func concurrentCompressionUsesDistinctNames() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sample", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: source.appendingPathComponent("hello.txt"))

        let service = ZipService()
        async let first = service.compress(folder: source)
        async let second = service.compress(folder: source)
        let firstOutput = try await first
        let secondOutput = try await second
        let outputs = [firstOutput, secondOutput]

        #expect(Set(outputs.map(\.lastPathComponent)) == ["Sample.zip", "Sample 2.zip"])
        for output in outputs {
            #expect(FileManager.default.fileExists(atPath: output.path))
        }
    }
}
