import Foundation
import CryptoKit
import Testing

@testable import RClick

/// IPC 签名必须绑定到最终使用的数据，且密钥是每安装随机生成的。
@MainActor
struct MessageSecurityTests {
    private func makeKeyURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rclick-ipc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("ipc-hmac.key")
    }

    private func makePayload(itemId: String = "copy-path", optionKeyPressed: Bool = false) -> ClickEventPayload {
        ClickEventPayload(
            itemId: itemId,
            itemType: .action,
            target: ["/tmp/report 2026.txt"],
            trigger: .contextualItems,
            optionKeyPressed: optionKeyPressed
        )
    }

    @Test func signedPayloadRoundTrips() throws {
        let keyURL = try makeKeyURL()
        defer { try? FileManager.default.removeItem(at: keyURL.deletingLastPathComponent()) }

        let original = makePayload()
        let signed = try MessageSecurity.sign(original, keyFileURL: keyURL)
        let encoded = try JSONEncoder().encode(signed)
        let decoded: ClickEventPayload? = MessageSecurity.decode(encoded, keyFileURL: keyURL)

        #expect(decoded?.itemId == original.itemId)
        #expect(decoded?.target == original.target)
        #expect(decoded?.optionKeyPressed == false)
    }

    @Test func tamperedPayloadIsIgnored() throws {
        let keyURL = try makeKeyURL()
        defer { try? FileManager.default.removeItem(at: keyURL.deletingLastPathComponent()) }

        let original = makePayload()
        let signed = try MessageSecurity.sign(original, keyFileURL: keyURL)
        // 只替换明文 payload，保留原 signature 和 jsonData。
        let tampered = SignedPayload(
            payload: makePayload(itemId: "delete-direct", optionKeyPressed: true),
            signature: signed.signature,
            jsonData: signed.jsonData
        )
        let encoded = try JSONEncoder().encode(tampered)
        let decoded: ClickEventPayload? = MessageSecurity.decode(encoded, keyFileURL: keyURL)

        #expect(decoded?.itemId == "copy-path")
        #expect(decoded?.optionKeyPressed == false)
    }

    @Test func tamperedSignedDataIsRejected() throws {
        let keyURL = try makeKeyURL()
        defer { try? FileManager.default.removeItem(at: keyURL.deletingLastPathComponent()) }

        let signed = try MessageSecurity.sign(makePayload(), keyFileURL: keyURL)
        let otherData = try JSONEncoder().encode(makePayload(itemId: "delete-direct", optionKeyPressed: true))
        let tampered = SignedPayload(
            payload: makePayload(),
            signature: signed.signature,
            jsonData: otherData.base64EncodedString()
        )
        let encoded = try JSONEncoder().encode(tampered)
        let decoded: ClickEventPayload? = MessageSecurity.decode(encoded, keyFileURL: keyURL)

        #expect(decoded == nil)
    }

    @Test func signatureSignedWithAnotherKeyIsRejected() throws {
        let keyA = try makeKeyURL()
        let keyB = try makeKeyURL()
        defer {
            try? FileManager.default.removeItem(at: keyA.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: keyB.deletingLastPathComponent())
        }

        let signed = try MessageSecurity.sign(makePayload(), keyFileURL: keyA)
        let encoded = try JSONEncoder().encode(signed)
        let decoded: ClickEventPayload? = MessageSecurity.decode(encoded, keyFileURL: keyB)

        #expect(decoded == nil)
    }

    @Test func generatedKeyIsReusedAcrossSignatures() throws {
        let keyURL = try makeKeyURL()
        defer { try? FileManager.default.removeItem(at: keyURL.deletingLastPathComponent()) }

        let first = try MessageSecurity.sign(makePayload(), keyFileURL: keyURL)
        let second = try MessageSecurity.sign(makePayload(), keyFileURL: keyURL)

        #expect(try Data(contentsOf: keyURL).count == 32)
        #expect(MessageSecurity.verify(second, keyFileURL: keyURL))
        #expect(MessageSecurity.verify(first, keyFileURL: keyURL))
    }

    @Test func legacySignedMessageIsOnlyRecognizedForReloadPrompt() throws {
        let keyURL = try makeKeyURL()
        defer { try? FileManager.default.removeItem(at: keyURL.deletingLastPathComponent()) }

        // 2.4.0 之前的旧扩展用这个固定密钥签名。
        let legacyKey = SymmetricKey(data: Data("RClick_IPC_SharedKey_2026_v1".utf8))
        let data = try JSONEncoder().encode(makePayload())
        let hmac = HMAC<SHA256>.authenticationCode(for: data, using: legacyKey)
        let legacy = SignedPayload(
            payload: makePayload(),
            signature: Data(hmac).base64EncodedString(),
            jsonData: data.base64EncodedString()
        )
        let encoded = try JSONEncoder().encode(legacy)

        #expect(MessageSecurity.hasLegacySignature(encoded))
        let decoded: ClickEventPayload? = MessageSecurity.decode(encoded, keyFileURL: keyURL)
        #expect(decoded == nil)
    }
}
