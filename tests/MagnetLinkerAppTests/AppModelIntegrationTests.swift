import AppKit
import Foundation
import MagnetLinkerCore
import XCTest

@testable import MagnetLinkerAppModel

@MainActor
final class AppModelIntegrationTests: XCTestCase {
  func testClipboardDetectorIgnoresUnchangedAndRepeatedMagnet() {
    var detector = ClipboardMagnetDetector()
    let magnet = "magnet:?xt=urn:btih:abc123"
    var contentReadCount = 0

    XCTAssertNil(
      detector.detect(changeCount: 1) {
        contentReadCount += 1
        return "not a magnet"
      })
    XCTAssertEqual(
      detector.detect(changeCount: 2) {
        contentReadCount += 1
        return magnet
      },
      magnet
    )
    XCTAssertNil(
      detector.detect(changeCount: 2) {
        contentReadCount += 1
        return "another magnet"
      })
    XCTAssertNil(
      detector.detect(changeCount: 3) {
        contentReadCount += 1
        return magnet
      })
    XCTAssertEqual(contentReadCount, 3)
  }

  func testDeniedClipboardAccessExplainsHowToAllowIt() {
    let message = ClipboardAccessGuidance.message(for: .alwaysDeny)

    XCTAssertEqual(message, ClipboardAccessGuidance.blockedMessage)
    XCTAssertTrue(message?.contains("Privacy & Security > Pasteboard") == true)
    XCTAssertNil(ClipboardAccessGuidance.message(for: .default))
    XCTAssertNil(ClipboardAccessGuidance.message(for: .ask))
    XCTAssertNil(ClipboardAccessGuidance.message(for: .alwaysAllow))
  }

  func testSettingsUpdatePersistsAndTogglesLoginItem() throws {
    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let loginManager = TestLoginLaunchManager()
    let model = makeModel(settingsStore: store, loginLaunchManager: loginManager)

    model.update(\.moviesDirectory, to: "/media/movies")
    model.update(\.autoLaunchEnabled, to: true)
    model.update(\.autoLaunchEnabled, to: false)

    let persisted = try store.load()
    XCTAssertEqual(persisted.moviesDirectory, "/media/movies")
    XCTAssertFalse(persisted.autoLaunchEnabled)
    XCTAssertEqual(loginManager.removeLegacyLaunchAgentCount, 2)
    XCTAssertEqual(loginManager.registerCount, 1)
    XCTAssertEqual(loginManager.unregisterCount, 1)
  }

  func testConnectionFeedbackReportsSuccess() async throws {
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (204, Data())
      }
      return (200, Data("5.0".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.testConnection()

    XCTAssertTrue(model.isTestingConnection)
    XCTAssertEqual(model.connectionTestMessage, "Testing connection…")
    await waitForConnectionTest(model)

    XCTAssertFalse(model.isTestingConnection)
    XCTAssertTrue(model.connectionTestSucceeded == true)
    XCTAssertEqual(model.connectionTestMessage, "Connected to qBittorrent")
  }

  func testSettingsCanLoadCategoriesFromQBittorrent() async throws {
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      return (
        200,
        Data(#"{"radarr":{"name":"radarr","savePath":"/movies"}}"#.utf8)
      )
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.loadQBittorrentCategories()
    await waitForCategoryLoad(model)

    XCTAssertEqual(
      model.qbittorrentCategories,
      [
        QBittorrentCategory(name: "radarr", savePath: "/movies")
      ])
    XCTAssertEqual(model.categoryLoadMessage, "Loaded 1 categories")
  }

  func testConnectionFeedbackReportsLoginFailure() async throws {
    StubURLProtocol.handler = { _ in
      (200, Data("Fails.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.testConnection()
    await waitForConnectionTest(model)

    XCTAssertFalse(model.isTestingConnection)
    XCTAssertFalse(model.connectionTestSucceeded ?? true)
    XCTAssertEqual(model.connectionTestMessage, "qBittorrent login failed: Fails.")
  }

  func testConnectionFeedbackExplainsNetworkFailure() async throws {
    StubURLProtocol.networkError = URLError(.cannotConnectToHost)
    defer { StubURLProtocol.networkError = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.testConnection()
    await waitForConnectionTest(model)

    XCTAssertFalse(model.connectionTestSucceeded ?? true)
    XCTAssertTrue(model.connectionTestMessage.contains("Verify qBittorrent is running"))
    XCTAssertTrue(model.connectionTestMessage.contains("host and port"))
  }

  func testNetworkFailureOffersRetryAndRetrySubmitsTheSameMagnet() async throws {
    StubURLProtocol.networkError = URLError(.cannotConnectToHost)
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data("[]".utf8))
      }
      return (200, Data("Ok.".utf8))
    }
    defer {
      StubURLProtocol.networkError = nil
      StubURLProtocol.handler = nil
    }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")
    let magnet = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"

    model.submitMagnet(magnet, kind: .movie)
    await waitForSubmission(model)

    XCTAssertTrue(model.canRetryLastSubmission)
    XCTAssertTrue(model.status.contains("Retry Last Submission"))

    StubURLProtocol.networkError = nil
    model.retryLastSubmission()
    await waitForSubmission(model)

    XCTAssertFalse(model.canRetryLastSubmission)
    XCTAssertEqual(model.status, "Torrent sent to qBittorrent")
  }

  func testDuplicateSubmissionIsReportedByAppModel() async throws {
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data(#"[{"name":"Existing Film"}]"#.utf8))
      }
      XCTFail("An existing torrent should not be submitted again")
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    var presentedInformation: String?
    var notifications: [String] = []
    let model = makeModel(
      settingsStore: store,
      client: makeClient(),
      informationPresenter: { presentedInformation = $0 },
      notificationSender: { message, completion in
        notifications.append(message)
        completion(nil)
      }
    )
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.submitMagnet(
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
      kind: .movie
    )
    await waitForSubmission(model)

    XCTAssertEqual(model.status, "Already in qBittorrent: Existing Film")
    XCTAssertNil(presentedInformation)
    XCTAssertEqual(notifications, ["Already in qBittorrent: Existing Film"])
    XCTAssertFalse(model.canRetryLastSubmission)
  }

  func testAutoGuessRoutesSeriesMagnetWithoutPrompt() async throws {
    var addedCategory: String?
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data("[]".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/add") == true {
        let bodyData =
          request.httpBody
          ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
              let count = stream.read(buffer, maxLength: 4096)
              if count <= 0 { break }
              data.append(buffer, count: count)
            }
            return data
          }
        if let bodyData, let text = String(data: bodyData, encoding: .utf8),
          text.contains("tv-sonarr")
        {
          addedCategory = "tv-sonarr"
        }
        return (200, Data("Ok.".utf8))
      }
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    var notifications: [String] = []
    let model = makeModel(
      settingsStore: store,
      client: makeClient(),
      notificationSender: { message, completion in
        notifications.append(message)
        completion(nil)
      }
    )
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.processMagnet(
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Severance.S02E01.1080p"
    )
    await waitForSubmission(model)

    XCTAssertEqual(addedCategory, "tv-sonarr")
    XCTAssertEqual(model.status, "Added to Series: Severance.S02E01.1080p")
    XCTAssertEqual(notifications, ["Added to Series: Severance.S02E01.1080p"])
  }

  func testHandleIncomingURLsRoutesMagnetAndTorrentFile() async throws {
    var addedCategories: [String] = []
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data("[]".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/add") == true {
        let bodyData =
          request.httpBody
          ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
              let count = stream.read(buffer, maxLength: 4096)
              if count <= 0 { break }
              data.append(buffer, count: count)
            }
            return data
          }
        if let bodyData, let text = String(data: bodyData, encoding: .utf8) {
          if text.contains("tv-sonarr") {
            addedCategories.append("tv-sonarr")
          } else if text.contains("radarr") {
            addedCategories.append("radarr")
          }
        }
        return (200, Data("Ok.".utf8))
      }
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    let magnetURL = try XCTUnwrap(
      URL(
        string:
          "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Severance.S02E01.1080p")
    )
    model.handleIncomingURLs([magnetURL])
    await waitForSubmission(model)
    XCTAssertEqual(addedCategories, ["tv-sonarr"])

    let torrentURL = directory.appendingPathComponent("Dune.Part.Two.2024.1080p.torrent")
    // Minimal valid bencoded torrent dictionary: d4:infod4:name4:testee
    try Data("d4:infod4:name4:testee".utf8).write(to: torrentURL)
    model.handleIncomingURLs([torrentURL])
    await waitForSubmission(model)
    XCTAssertEqual(addedCategories, ["tv-sonarr", "radarr"])
  }

  func testSwitchLastAddedTorrentKindTogglesBetweenMovieAndSeries() async throws {
    var updatedCategories: [String] = []
    var updatedLocations: [String] = []
    StubURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      if path.hasSuffix("/auth/login") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/info") {
        return (200, Data("[]".utf8))
      }
      if path.hasSuffix("/torrents/add") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/setCategory") {
        if let text = Self.requestBodyText(request) {
          updatedCategories.append(text)
        }
        return (200, Data())
      }
      if path.hasSuffix("/torrents/setLocation") {
        if let text = Self.requestBodyText(request) {
          updatedLocations.append(text)
        }
        return (200, Data())
      }
      return (200, Data())
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    var notifications: [String] = []
    let model = makeModel(
      settingsStore: store,
      client: makeClient(),
      notificationSender: { message, completion in
        notifications.append(message)
        completion(nil)
      }
    )
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.processMagnet(
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Bad+Day+2026+WEB-DL"
    )
    await waitForSubmission(model)
    XCTAssertEqual(model.lastAddedTorrent?.kind, .movie)

    model.switchLastAddedTorrentKind()
    for _ in 0..<200 {
      if !model.isSwitchingKind { break }
      try? await Task.sleep(for: .milliseconds(10))
    }

    XCTAssertEqual(model.lastAddedTorrent?.kind, .series)
    XCTAssertEqual(model.status, "Switched to Series: Bad Day 2026 WEB-DL")
    XCTAssertTrue(updatedCategories.last?.contains("category=tv-sonarr") == true)
    XCTAssertTrue(updatedLocations.last?.contains("location=%2Ftv") == true)

    model.switchLastAddedTorrentKind()
    for _ in 0..<200 {
      if !model.isSwitchingKind { break }
      try? await Task.sleep(for: .milliseconds(10))
    }

    XCTAssertEqual(model.lastAddedTorrent?.kind, .movie)
    XCTAssertEqual(model.status, "Switched to Movies: Bad Day 2026 WEB-DL")
    XCTAssertTrue(updatedCategories.last?.contains("category=radarr") == true)
    XCTAssertTrue(updatedLocations.last?.contains("location=%2Fmovies") == true)
    XCTAssertEqual(
      notifications,
      [
        "Added to Movies: Bad Day 2026 WEB-DL",
        "Switched to Series: Bad Day 2026 WEB-DL",
        "Switched to Movies: Bad Day 2026 WEB-DL",
      ]
    )
  }

  func testAutoGuessSettingPersistsAcrossReload() throws {
    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }

    let model = makeModel(settingsStore: store)
    XCTAssertTrue(model.settings.autoGuessContentType)
    model.update(\.autoGuessContentType, to: false)

    let reloaded = try store.load()
    XCTAssertFalse(reloaded.autoGuessContentType)
  }

  func testSwitchLastAddedTorrentKindKeepsPreviousKindOnServerFailure() async throws {
    StubURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      if path.hasSuffix("/auth/login") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/info") {
        return (200, Data("[]".utf8))
      }
      if path.hasSuffix("/torrents/add") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/setCategory") {
        return (500, Data("Server error".utf8))
      }
      return (200, Data())
    }
    defer { StubURLProtocol.handler = nil }

    let (store, directory) = try makeSettingsStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = makeModel(settingsStore: store, client: makeClient())
    model.update(\.qbittorrentURL, to: "http://localhost:8080")

    model.processMagnet(
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Severance.S02E01.1080p"
    )
    await waitForSubmission(model)
    XCTAssertEqual(model.lastAddedTorrent?.kind, .series)

    model.switchLastAddedTorrentKind()
    for _ in 0..<200 {
      if !model.isSwitchingKind { break }
      try? await Task.sleep(for: .milliseconds(10))
    }

    XCTAssertEqual(model.lastAddedTorrent?.kind, .series)
    XCTAssertTrue(model.status.contains("HTTP 500"))
  }

  private func makeModel(
    settingsStore: SettingsStore,
    client: QBittorrentClient = QBittorrentClient(),
    loginLaunchManager: TestLoginLaunchManager? = nil,
    informationPresenter: ((String) -> Void)? = nil,
    notificationSender: ((String, @escaping @Sendable (Error?) -> Void) -> Void)? = nil
  ) -> AppModel {
    AppModel(
      settingsStore: settingsStore,
      credentialStore: TestCredentialStore(
        credentials: Credentials(username: "user", password: "pass")
      ),
      client: client,
      loginLaunchManager: loginLaunchManager ?? TestLoginLaunchManager(),
      errorPresenter: { _ in },
      informationPresenter: informationPresenter ?? { _ in },
      notificationSender: notificationSender ?? { _, completion in completion(nil) }
    )
  }

  private func makeSettingsStore() throws -> (SettingsStore, URL) {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (SettingsStore(fileURL: directory.appendingPathComponent("settings.json")), directory)
  }

  private func makeClient() -> QBittorrentClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    return QBittorrentClient(session: URLSession(configuration: configuration))
  }

  private func waitForConnectionTest(_ model: AppModel) async {
    for _ in 0..<200 {
      if !model.isTestingConnection && model.connectionTestSucceeded != nil { return }
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Connection test did not finish")
  }

  private func waitForSubmission(_ model: AppModel) async {
    for _ in 0..<200 {
      if !model.isSubmitting { return }
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Torrent submission did not finish")
  }

  private static func requestBodyText(_ request: URLRequest) -> String? {
    let bodyData =
      request.httpBody
      ?? request.httpBodyStream.map { stream in
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
          let count = stream.read(buffer, maxLength: 4096)
          if count <= 0 { break }
          data.append(buffer, count: count)
        }
        return data
      }
    return bodyData.flatMap { String(data: $0, encoding: .utf8) }
  }

  private func waitForCategoryLoad(_ model: AppModel) async {
    for _ in 0..<200 {
      if !model.isLoadingCategories
        && model.categoryLoadMessage != "Loading qBittorrent categories…"
      {
        return
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Category loading did not finish")
  }
}

private struct TestCredentialStore: CredentialStore {
  let credentials: Credentials?

  func load() throws -> Credentials? { credentials }
  func save(_ credentials: Credentials) throws {}
  func delete() throws {}
}

@MainActor
private final class TestLoginLaunchManager: LoginLaunchManaging {
  private(set) var removeLegacyLaunchAgentCount = 0
  private(set) var registerCount = 0
  private(set) var unregisterCount = 0

  func removeLegacyLaunchAgent() throws {
    removeLegacyLaunchAgentCount += 1
  }

  func register() throws {
    registerCount += 1
  }

  func unregister() throws {
    unregisterCount += 1
  }
}

private final class StubURLProtocol: URLProtocol {
  static var handler: ((URLRequest) -> (Int, Data))?
  static var networkError: URLError?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    if let error = Self.networkError {
      client?.urlProtocol(self, didFailWithError: error)
      return
    }
    guard let handler = Self.handler else {
      XCTFail("Missing URL protocol handler")
      return
    }
    let (statusCode, data) = handler(request)
    let response = HTTPURLResponse(
      url: request.url!,
      statusCode: statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "text/plain"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
