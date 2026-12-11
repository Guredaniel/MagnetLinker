import CommonCrypto
import CryptoKit
import Foundation
import Security

public struct Credentials: Equatable, Sendable {
  public let username: String
  public let password: String

  public init(username: String, password: String) {
    self.username = username
    self.password = password
  }
}

public protocol CredentialStore: Sendable {
  func load() throws -> Credentials?
  func save(_ credentials: Credentials) throws
  func delete() throws
}

public enum CredentialStoreError: Error, Equatable {
  case keychainStatus(OSStatus)
  case invalidStoredCredentials
  case invalidLegacyCredentials
  case legacyCleanupFailed(String)
}

public struct KeychainCredentialStore: CredentialStore {
  private let service: String
  private let account: String
  private let legacyDirectory: URL

  public init(
    service: String = "com.magnetlinker.app",
    account: String = "qBittorrent",
    legacyDirectory: URL? = nil
  ) {
    self.service = service
    self.account = account
    self.legacyDirectory =
      legacyDirectory
      ?? FileManager.default
      .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("MagnetLinker", isDirectory: true)
  }

  public func load() throws -> Credentials? {
    var query = baseQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return try migrateLegacyCredentials() }
    guard status == errSecSuccess else {
      throw CredentialStoreError.keychainStatus(status)
    }
    guard let data = result as? Data,
      let values = try? JSONSerialization.jsonObject(with: data) as? [String: String],
      let username = values["username"],
      let password = values["password"]
    else {
      throw CredentialStoreError.invalidStoredCredentials
    }
    try removeLegacyCredentials()
    return Credentials(username: username, password: password)
  }

  public func save(_ credentials: Credentials) throws {
    let data = try JSONSerialization.data(withJSONObject: [
      "username": credentials.username,
      "password": credentials.password,
    ])
    let attributes: [String: Any] = [kSecValueData as String: data]
    let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var query = baseQuery
      query[kSecValueData as String] = data
      let addStatus = SecItemAdd(query as CFDictionary, nil)
      guard addStatus == errSecSuccess else {
        throw CredentialStoreError.keychainStatus(addStatus)
      }
    } else if status != errSecSuccess {
      throw CredentialStoreError.keychainStatus(status)
    }
  }

  public func delete() throws {
    let status = SecItemDelete(baseQuery as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw CredentialStoreError.keychainStatus(status)
    }
    try removeLegacyCredentials()
  }

  private var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  private func migrateLegacyCredentials() throws -> Credentials? {
    let credentialsURL = legacyDirectory.appendingPathComponent("qbittorrent_credentials.json")
    let keyURL = legacyDirectory.appendingPathComponent("key.key")
    guard FileManager.default.fileExists(atPath: credentialsURL.path),
      FileManager.default.fileExists(atPath: keyURL.path)
    else {
      return nil
    }
    do {
      let keyText = try String(contentsOf: keyURL, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let key = try decodeURLSafeBase64(keyText)
      guard key.count == 32 else { throw CredentialStoreError.invalidLegacyCredentials }
      let json = try Data(contentsOf: credentialsURL)
      guard let values = try JSONSerialization.jsonObject(with: json) as? [String: String],
        let encryptedUsername = values["username"],
        let encryptedPassword = values["password"]
      else {
        throw CredentialStoreError.invalidLegacyCredentials
      }
      let credentials = Credentials(
        username: try decryptFernet(encryptedUsername, key: key),
        password: try decryptFernet(encryptedPassword, key: key)
      )
      try save(credentials)
      try removeLegacyCredentials()
      return credentials
    } catch let error as CredentialStoreError {
      throw error
    } catch {
      throw CredentialStoreError.invalidLegacyCredentials
    }
  }

  private func removeLegacyCredentials() throws {
    let files = [
      legacyDirectory.appendingPathComponent("qbittorrent_credentials.json"),
      legacyDirectory.appendingPathComponent("key.key"),
    ]
    do {
      for file in files where FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.removeItem(at: file)
      }
    } catch {
      throw CredentialStoreError.legacyCleanupFailed(error.localizedDescription)
    }
  }

  private func decodeURLSafeBase64(_ string: String) throws -> Data {
    var value = string.replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    while !value.count.isMultiple(of: 4) {
      value.append("=")
    }
    guard let data = Data(base64Encoded: value) else {
      throw CredentialStoreError.invalidLegacyCredentials
    }
    return data
  }

  private func decryptFernet(_ token: String, key: Data) throws -> String {
    let tokenData = try decodeURLSafeBase64(token)
    guard tokenData.count >= 1 + 8 + 16 + kCCBlockSizeAES128 + 32,
      tokenData.first == 0x80
    else {
      throw CredentialStoreError.invalidLegacyCredentials
    }
    let signedData = Data(tokenData.dropLast(32))
    let signature = Data(tokenData.suffix(32))
    let signingKey = SymmetricKey(data: Data(key.prefix(16)))
    guard
      HMAC<SHA256>.isValidAuthenticationCode(
        signature,
        authenticating: signedData,
        using: signingKey
      )
    else {
      throw CredentialStoreError.invalidLegacyCredentials
    }

    let iv = Data(tokenData[9..<25])
    let ciphertext = Data(tokenData[25..<(tokenData.count - 32)])
    var plaintext = Data(count: ciphertext.count + kCCBlockSizeAES128)
    var outputCount: size_t = 0
    let encryptionKey = Data(key.suffix(16))
    let status = encryptionKey.withUnsafeBytes { keyBytes in
      iv.withUnsafeBytes { ivBytes in
        ciphertext.withUnsafeBytes { inputBytes in
          plaintext.withUnsafeMutableBytes { outputBytes in
            CCCrypt(
              CCOperation(kCCDecrypt),
              CCAlgorithm(kCCAlgorithmAES),
              CCOptions(kCCOptionPKCS7Padding),
              keyBytes.baseAddress,
              kCCKeySizeAES128,
              ivBytes.baseAddress,
              inputBytes.baseAddress,
              ciphertext.count,
              outputBytes.baseAddress,
              outputBytes.count,
              &outputCount
            )
          }
        }
      }
    }
    guard status == kCCSuccess else {
      throw CredentialStoreError.invalidLegacyCredentials
    }
    plaintext.removeSubrange(Int(outputCount)..<plaintext.count)
    guard let value = String(data: plaintext, encoding: .utf8) else {
      throw CredentialStoreError.invalidLegacyCredentials
    }
    return value
  }
}
