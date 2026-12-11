import Foundation
import MagnetLinkerCore
import XCTest

final class CredentialMigrationTests: XCTestCase {
  func testImportsFernetCredentialsIntoKeychainAndRemovesLegacyFiles() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let credentialsURL = directory.appendingPathComponent("qbittorrent_credentials.json")
    let keyURL = directory.appendingPathComponent("key.key")
    try """
    {"username":"gAAAAABrG98yhKpn7mIRQvZmiON47eaEkrQ1KJQ-USWWcCx7emTtqJ6L6XvlpCbLVER2TVQCG0zB8z1pzRdK9IkTRv86k7fRdg==","password":"gAAAAABrG98yOKKjXHpFOBZuaAxI9iv8-vobG-GreZPxMntVY5R1yta8ZqdpBiwIB4iBDwb1aBZZX1nx07HE7s_VR3s8I_sezA=="}
    """.data(using: .utf8)!.write(to: credentialsURL)
    try "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=".write(
      to: keyURL, atomically: true, encoding: .utf8)

    let store = KeychainCredentialStore(
      service: "com.magnetlinker.test.\(UUID().uuidString)",
      legacyDirectory: directory
    )
    defer { try? store.delete() }

    let migrated = try store.load()

    XCTAssertEqual(migrated, Credentials(username: "alice", password: "correct-horse"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: credentialsURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: keyURL.path))
    XCTAssertEqual(try store.load(), migrated)
  }

  func testRejectsTamperedLegacyCredentialWithoutRemovingSourceFiles() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let credentialsURL = directory.appendingPathComponent("qbittorrent_credentials.json")
    let keyURL = directory.appendingPathComponent("key.key")
    try #"{"username":"not-a-valid-token","password":"not-a-valid-token"}"#
      .write(to: credentialsURL, atomically: true, encoding: .utf8)
    try "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
      .write(to: keyURL, atomically: true, encoding: .utf8)

    let store = KeychainCredentialStore(
      service: "com.magnetlinker.test.\(UUID().uuidString)",
      legacyDirectory: directory
    )
    defer { try? store.delete() }

    XCTAssertThrowsError(try store.load()) { error in
      XCTAssertEqual(error as? CredentialStoreError, .invalidLegacyCredentials)
    }
    XCTAssertTrue(FileManager.default.fileExists(atPath: credentialsURL.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: keyURL.path))
  }

  func testClearingCredentialsAlsoRemovesUnmigratedLegacyFiles() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let credentialsURL = directory.appendingPathComponent("qbittorrent_credentials.json")
    let keyURL = directory.appendingPathComponent("key.key")
    try Data("legacy".utf8).write(to: credentialsURL)
    try Data("key".utf8).write(to: keyURL)

    let store = KeychainCredentialStore(
      service: "com.magnetlinker.test.\(UUID().uuidString)",
      legacyDirectory: directory
    )
    defer { try? store.delete() }

    try store.delete()

    XCTAssertFalse(FileManager.default.fileExists(atPath: credentialsURL.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: keyURL.path))
  }
}
