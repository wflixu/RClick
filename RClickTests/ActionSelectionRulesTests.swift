import Foundation
import Testing

@testable import RClick

/// 菜单显隐规则：压缩只对单个文件夹、解压只对单个 ZIP 文件。
struct ActionSelectionRulesTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rclick-selection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func zipActionsDeclareTheirSelectionRequirements() {
        #expect(ActionSelectionRules.requirement(forActionID: "zip-compress") == .singleFolder)
        #expect(ActionSelectionRules.requirement(forActionID: "zip-extract-here") == .singleZipFile)
        #expect(ActionSelectionRules.requirement(forActionID: "zip-extract-to") == .singleZipFile)
        #expect(ActionSelectionRules.requirement(forActionID: "copy-path") == .any)
        #expect(ActionSelectionRules.requirement(forActionID: "unknown-action") == .any)
    }

    @Test func compressRequiresExactlyOneFolder() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folderA = root.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = root.appendingPathComponent("FolderB", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: file)

        #expect(ActionSelectionRules.isSatisfied(.singleFolder, by: [folderA]))
        #expect(!ActionSelectionRules.isSatisfied(.singleFolder, by: []))
        #expect(!ActionSelectionRules.isSatisfied(.singleFolder, by: [folderA, folderB]))
        #expect(!ActionSelectionRules.isSatisfied(.singleFolder, by: [file]))
    }

    @Test func extractRequiresExactlyOneZipFile() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let zip = root.appendingPathComponent("Archive.zip")
        let upperZip = root.appendingPathComponent("ARCHIVE.ZIP")
        let folderNamedZip = root.appendingPathComponent("Folder.zip", isDirectory: true)
        let text = root.appendingPathComponent("notes.txt")
        try Data([0x50, 0x4b]).write(to: zip)
        try Data([0x50, 0x4b]).write(to: upperZip)
        try FileManager.default.createDirectory(at: folderNamedZip, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: text)

        #expect(ActionSelectionRules.isSatisfied(.singleZipFile, by: [zip]))
        #expect(ActionSelectionRules.isSatisfied(.singleZipFile, by: [upperZip]))
        #expect(!ActionSelectionRules.isSatisfied(.singleZipFile, by: [zip, upperZip]))
        #expect(!ActionSelectionRules.isSatisfied(.singleZipFile, by: [folderNamedZip]))
        #expect(!ActionSelectionRules.isSatisfied(.singleZipFile, by: [text]))
        #expect(!ActionSelectionRules.isSatisfied(.singleZipFile, by: []))
    }
}
