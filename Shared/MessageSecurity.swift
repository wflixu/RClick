//
//  MessageSecurity.swift
//  RClick
//
//  IPC 消息安全模块 - 防止消息伪造
//  基于：HMAC-SHA256 签名算法
//

import CryptoKit
import Darwin
import Foundation
import OSLog
import Security

// MARK: - 消息签名管理器

/// 为 IPC 消息提供 HMAC-SHA256 签名验证。
/// 签名密钥每次安装随机生成，保存在 App Group 容器中，主程序与扩展共享。
nonisolated enum MessageSecurity {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "RClick",
        category: "MessageSecurity"
    )
    private static let keyFileName = "ipc-hmac.key"
    private static let keyByteCount = 32
    /// 2.4.0 之前版本使用的固定密钥。仅用于识别旧扩展并提示用户重载，
    /// 绝不能用它验证、解码或执行任何业务消息。
    private static let legacyKey = "RClick_IPC_SharedKey_2026_v1"

    private enum KeyError: Error {
        case missingAppGroupContainer
        case randomGenerationFailed
        case writeFailed
    }

    /// 只解码签名信封，不解析 `payload`。业务数据只从已验签的 `jsonData` 解码。
    private struct SignedEnvelope: Decodable {
        let signature: String
        let jsonData: String
    }

    /// 每安装一份的签名密钥文件路径（App Group 容器内）。
    static func defaultKeyURL() throws -> URL {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedAppGroup.identifier
        ) else {
            throw KeyError.missingAppGroupContainer
        }
        return container.appendingPathComponent(keyFileName)
    }

    /// 为消息载荷添加 HMAC 签名
    /// - Parameter payload: 需要签名的消息载荷
    /// - Returns: 带签名的消息结构
    /// - Throws: 如果编码失败则抛出错误
    static func sign<T: Codable>(_ payload: T) throws -> SignedPayload<T> {
        try sign(payload, keyFileURL: try defaultKeyURL())
    }

    static func sign<T: Codable>(_ payload: T, keyFileURL: URL) throws -> SignedPayload<T> {
        let data = try JSONEncoder().encode(payload)
        let key = try symmetricKey(at: keyFileURL)
        let hmac = HMAC<SHA256>.authenticationCode(for: data, using: key)

        return SignedPayload(
            payload: payload,
            signature: Data(hmac).base64EncodedString(),
            data: data
        )
    }

    /// 验证消息签名
    /// - Parameter signed: 带签名的消息结构
    /// - Returns: 签名是否有效
    static func verify<T: Codable>(_ signed: SignedPayload<T>) -> Bool {
        guard let keyURL = try? defaultKeyURL() else { return false }
        return verify(signed, keyFileURL: keyURL)
    }

    static func verify<T: Codable>(_ signed: SignedPayload<T>, keyFileURL: URL) -> Bool {
        verify(
            signature: signed.signature,
            jsonDataBase64: signed.jsonData,
            keyFileURL: keyFileURL
        )
    }

    /// 验证签名并从已验签的 `jsonData` 解码业务数据。
    /// 不信任 `SignedPayload.payload`——篡改它不会改变解码结果。
    static func decode<T: Codable>(_ signedData: Data, keyFileURL: URL? = nil) -> T? {
        do {
            let envelope = try JSONDecoder().decode(SignedEnvelope.self, from: signedData)
            let keyURL = try keyFileURL ?? defaultKeyURL()
            guard let raw = Data(base64Encoded: envelope.jsonData),
                  verify(
                      signature: envelope.signature,
                      jsonDataBase64: envelope.jsonData,
                      keyFileURL: keyURL
                  )
            else {
                logger.warning("Message signature verification failed, dropping message")
                return nil
            }
            return try JSONDecoder().decode(T.self, from: raw)
        } catch {
            logger.error("Failed to decode signed data: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func verify(signature: String, jsonDataBase64: String, keyFileURL: URL) -> Bool {
        guard let signatureData = Data(base64Encoded: signature),
              let payloadData = Data(base64Encoded: jsonDataBase64)
        else {
            logger.error("Failed to decode signature or jsonData from base64")
            return false
        }

        guard let keyData = try? loadOrCreateKey(at: keyFileURL) else {
            logger.error("Failed to load IPC signing key")
            return false
        }
        let key = SymmetricKey(data: keyData)

        // 计算预期的 HMAC（使用保存的原始数据）
        let expectedHMAC = HMAC<SHA256>.authenticationCode(for: payloadData, using: key)

        // 比较签名（常数时间比较，防止时序攻击）
        let isValid = signatureData.elementsEqual(Data(expectedHMAC))

        // 添加详细日志
        logger.debug("Signature verification: \(isValid ? "PASSED" : "FAILED")")
        logger.debug("Signature prefix: \(signature.prefix(20))...")
        logger.debug("Payload data hash: \(MessageSecurity.hash(payloadData).prefix(16))...")

        return isValid
    }

    private static func symmetricKey(at url: URL) throws -> SymmetricKey {
        SymmetricKey(data: try loadOrCreateKey(at: url))
    }

    /// 判断消息是否由旧版固定密钥签名。仅用于提示「Finder 仍在使用旧扩展」。
    static func hasLegacySignature(_ signedData: Data?) -> Bool {
        guard let signedData,
              let envelope = try? JSONDecoder().decode(SignedEnvelope.self, from: signedData),
              let signatureData = Data(base64Encoded: envelope.signature),
              let payloadData = Data(base64Encoded: envelope.jsonData)
        else {
            return false
        }
        let key = SymmetricKey(data: Data(legacyKey.utf8))
        let expected = HMAC<SHA256>.authenticationCode(for: payloadData, using: key)
        return signatureData.elementsEqual(Data(expected))
    }

    /// 读取或原子创建每安装一份的随机密钥。
    private static func loadOrCreateKey(at url: URL) throws -> Data {
        if let existing = try? Data(contentsOf: url), existing.count == keyByteCount {
            return existing
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var randomBytes = [UInt8](repeating: 0, count: keyByteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes) == errSecSuccess else {
            throw KeyError.randomGenerationFailed
        }
        let keyData = Data(randomBytes)

        // 先写临时文件再原子 link 发布；若另一进程抢先创建，直接读取已有密钥。
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent("ipc-hmac-\(UUID().uuidString).tmp")
        guard fileManager.createFile(
            atPath: temporaryURL.path,
            contents: keyData,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw KeyError.writeFailed
        }
        defer { try? fileManager.removeItem(at: temporaryURL) }
        if link(temporaryURL.path, url.path) == 0 {
            return keyData
        }
        guard let existing = try? Data(contentsOf: url), existing.count == keyByteCount else {
            throw KeyError.writeFailed
        }
        return existing
    }
}

// MARK: - 带签名的消息载荷

/// 包装原始载荷并添加 HMAC 签名
nonisolated struct SignedPayload<T: Codable>: Codable {
    /// 原始消息载荷
    let payload: T

    /// Base64 编码的 HMAC-SHA256 签名
    let signature: String

    /// Base64 编码的原始 JSON 数据（用于验证）
    let jsonData: String

    init(payload: T, signature: String, jsonData: String) {
        self.payload = payload
        self.signature = signature
        self.jsonData = jsonData
    }

    /// 内部初始化器 - 从签名操作创建
    init(payload: T, signature: String, data: Data) {
        self.payload = payload
        self.signature = signature
        self.jsonData = data.base64EncodedString()
    }
}

// MARK: - 消息完整性检查

extension MessageSecurity {

    /// 计算消息的 SHA256 哈希（用于日志脱敏和去重）
    /// - Parameter data: 消息数据
    /// - Returns: SHA256 哈希的十六进制字符串
    nonisolated static func hash(_ data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }

    /// 计算消息的 SHA256 哈希（用于日志脱敏和去重）
    /// - Parameter string: 消息字符串
    /// - Returns: SHA256 哈希的十六进制字符串
    nonisolated static func hash(_ string: String) -> String {
        guard let data = string.data(using: .utf8) else {
            return ""
        }
        return hash(data)
    }
}
