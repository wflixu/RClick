import Foundation
import Testing

@testable import RClick

@Suite(.serialized)
struct HostIdentityTests {
    @Test func roundTripsEveryField() throws {
        try withTemporaryStore { directory in
            let identity = HostIdentity(
                instanceID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                processID: 4321,
                launchDate: Date(timeIntervalSince1970: 1_700_000_000),
                bundleURL: URL(fileURLWithPath: "/Applications/RClick.app")
            )
            try HostIdentityStore.write(identity)
            let recorded = try HostIdentityStore.read()
            #expect(recorded == identity)
            #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("main-instance.lock").path) == false)
        }
    }

    @Test func missingRecordReadsAsNil() throws {
        try withTemporaryStore { _ in
            let recorded = try HostIdentityStore.read()
            #expect(recorded == nil)
        }
    }

    @Test func corruptRecordThrows() throws {
        try withTemporaryStore { directory in
            let url = directory.appendingPathComponent("main-instance.json")
            try Data("not-json".utf8).write(to: url)
            #expect(throws: DecodingError.self) {
                _ = try HostIdentityStore.read()
            }
        }
    }

    @Test func writingIdentityDoesNotTouchTheLockFile() throws {
        try withTemporaryStore { directory in
            let lockURL = directory.appendingPathComponent("main-instance.lock")
            let original = Data("lock-bytes".utf8)
            try original.write(to: lockURL)
            try HostIdentityStore.write(HostIdentity(
                instanceID: UUID(),
                processID: 7,
                launchDate: Date(timeIntervalSince1970: 10),
                bundleURL: URL(fileURLWithPath: "/tmp/RClick.app")
            ))
            let preserved = try Data(contentsOf: lockURL)
            #expect(preserved == original)
        }
    }

    private func withTemporaryStore(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        HostIdentityStore.setDirectoryOverrideForTesting(directory)
        defer {
            HostIdentityStore.setDirectoryOverrideForTesting(nil)
            try? FileManager.default.removeItem(at: directory)
        }
        try body(directory)
    }
}
