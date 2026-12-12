import CryptoKit
import Foundation
import XCTest

@testable import MagnetLinkerCore

final class QBittorrentClientTests: XCTestCase {
  func testAddsMagnetWithConfiguredMovieSavePath() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      let body = request.url?.path.hasSuffix("/auth/login") == true ? "Ok." : ""
      return (200, Data(body.utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let client = makeClient()
    var settings = AppSettings()
    settings.moviesDirectory = "/movies"
    let result = try await client.addMagnet(
      "magnet:?xt=urn:btih:abc123&dn=Film",
      url: "http://localhost:8080/",
      credentials: Credentials(username: "user", password: "p@ss"),
      settings: settings,
      kind: .movie
    )

    XCTAssertEqual(result, .added)
    let addRequest = try XCTUnwrap(
      requests.first { $0.url?.path.hasSuffix("/torrents/add") == true })
    let body = String(decoding: try XCTUnwrap(requestBody(of: addRequest)), as: UTF8.self)
    XCTAssertEqual(addRequest.httpMethod, "POST")
    XCTAssertTrue(body.contains("savepath=%2Fmovies"))
    XCTAssertTrue(body.contains("category=radarr"))
    XCTAssertTrue(body.contains("urls=magnet%3A%3Fxt%3Durn%3Abtih%3Aabc123%26dn%3DFilm"))
    let login = try XCTUnwrap(requests.first { $0.url?.path.hasSuffix("/auth/login") == true })
    XCTAssertEqual(
      String(decoding: try XCTUnwrap(requestBody(of: login)), as: UTF8.self),
      "password=p%40ss&username=user"
    )
  }

  func testRejectsFailedLoginInsteadOfSendingTorrent() async {
    var addWasSent = false
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/torrents/add") == true { addWasSent = true }
      return (200, Data("Fails.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    do {
      _ = try await makeClient().addMagnet(
        "magnet:?xt=urn:btih:abc",
        url: "http://localhost:8080",
        credentials: Credentials(username: "user", password: "bad"),
        settings: AppSettings(),
        kind: .series
      )
      XCTFail("Expected invalid credentials to be rejected")
    } catch let error as QBittorrentError {
      XCTAssertEqual(error, .loginFailed("Fails."))
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
    XCTAssertFalse(addWasSent)
  }

  func testAcceptsNoContentLoginResponse() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (204, Data())
      }
      return (200, Data("5.0".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let version = try await makeClient().checkConnection(
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass")
    )

    XCTAssertEqual(version, "5.0")
    XCTAssertEqual(requests.count, 2)
    XCTAssertTrue(requests[0].url?.path.hasSuffix("/auth/login") == true)
    XCTAssertTrue(requests[1].url?.path.hasSuffix("/app/version") == true)
  }

  func testListsQBittorrentCategoriesAndSavePaths() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      return (
        200,
        Data(
          #"{"tv-sonarr":{"name":"tv-sonarr","savePath":"/downloads/tv"},"radarr":{"name":"radarr","savePath":"/downloads/movies"}}"#
            .utf8
        )
      )
    }
    defer { StubURLProtocol.handler = nil }

    let categories = try await makeClient().listCategories(
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass")
    )

    XCTAssertEqual(
      categories,
      [
        QBittorrentCategory(name: "radarr", savePath: "/downloads/movies"),
        QBittorrentCategory(name: "tv-sonarr", savePath: "/downloads/tv"),
      ]
    )
    XCTAssertEqual(requests.count, 2)
    XCTAssertTrue(requests[1].url?.path.hasSuffix("/torrents/categories") == true)
    XCTAssertEqual(requests[1].httpMethod, "GET")
  }

  func testConnectionNetworkFailureIncludesActionableGuidance() async {
    StubURLProtocol.networkError = URLError(.cannotConnectToHost)
    defer { StubURLProtocol.networkError = nil }

    do {
      _ = try await makeClient().checkConnection(
        url: "http://localhost:8080",
        credentials: nil
      )
      XCTFail("Expected the unreachable server to fail")
    } catch let error as QBittorrentError {
      XCTAssertEqual(
        error,
        .networkFailure(action: "Could not reach qBittorrent", code: .cannotConnectToHost)
      )
      XCTAssertTrue(error.localizedDescription.contains("Verify qBittorrent is running"))
      XCTAssertTrue(error.localizedDescription.contains("host and port"))
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testRejectsMissingCredentialsBeforeNetworkRequest() async {
    StubURLProtocol.handler = { _ in
      XCTFail("No request should be sent")
      return (500, Data())
    }
    defer { StubURLProtocol.handler = nil }

    do {
      _ = try await makeClient().addMagnet(
        "magnet:?xt=urn:btih:abc",
        url: "http://localhost:8080",
        credentials: nil,
        settings: AppSettings(),
        kind: .movie
      )
      XCTFail("Expected missing credentials to be rejected")
    } catch let error as QBittorrentError {
      XCTAssertEqual(error, .missingCredentials)
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testUsesConfiguredSeriesPath() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      let body = request.url?.path.hasSuffix("/auth/login") == true ? "Ok." : ""
      return (200, Data(body.utf8))
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.seriesDirectory = "/series"
    _ = try await makeClient().addMagnet(
      "magnet:?xt=urn:btih:abc",
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: settings,
      kind: .series
    )

    let addRequest = try XCTUnwrap(
      requests.first { $0.url?.path.hasSuffix("/torrents/add") == true })
    let body = String(decoding: try XCTUnwrap(requestBody(of: addRequest)), as: UTF8.self)
    XCTAssertTrue(body.contains("savepath=%2Fseries"))
    XCTAssertTrue(body.contains("category=tv-sonarr"))
  }

  func testUsesCustomCategoriesFromSettings() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.moviesCategory = "films-custom"
    settings.seriesCategory = "shows-custom"
    let client = makeClient()
    for kind in [ContentKind.movie, .series] {
      _ = try await client.addMagnet(
        "magnet:?xt=urn:btih:abc",
        url: "http://localhost:8080",
        credentials: Credentials(username: "user", password: "pass"),
        settings: settings,
        kind: kind
      )
    }

    let addBodies =
      try requests
      .filter { $0.url?.path.hasSuffix("/torrents/add") == true }
      .map { String(decoding: try XCTUnwrap(requestBody(of: $0)), as: UTF8.self) }
    XCTAssertEqual(addBodies.count, 2)
    XCTAssertTrue(addBodies[0].contains("category=films-custom"))
    XCTAssertTrue(addBodies[1].contains("category=shows-custom"))
  }

  func testCategorySavePathModeOmitsExplicitSavePath() async throws {
    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.useMoviesCategorySavePath = true
    settings.useSeriesCategorySavePath = true
    let client = makeClient()
    for kind in [ContentKind.movie, .series] {
      _ = try await client.addMagnet(
        "magnet:?xt=urn:btih:abc",
        url: "http://localhost:8080",
        credentials: Credentials(username: "user", password: "pass"),
        settings: settings,
        kind: kind
      )
    }

    let addBodies =
      try requests
      .filter { $0.url?.path.hasSuffix("/torrents/add") == true }
      .map { String(decoding: try XCTUnwrap(requestBody(of: $0)), as: UTF8.self) }
    XCTAssertEqual(addBodies.count, 2)
    XCTAssertTrue(addBodies[0].contains("category=radarr"))
    XCTAssertTrue(addBodies[1].contains("category=tv-sonarr"))
    XCTAssertFalse(addBodies[0].contains("savepath="))
    XCTAssertFalse(addBodies[1].contains("savepath="))
  }

  func testTorrentFileCanUseItsCategorySavePath() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let torrentURL = directory.appendingPathComponent("sample.torrent")
    try Data("torrent-bytes".utf8).write(to: torrentURL)

    var addRequest: URLRequest?
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/torrents/add") == true {
        addRequest = request
      }
      let response = request.url?.path.hasSuffix("/auth/login") == true ? "Ok." : ""
      return (200, Data(response.utf8))
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.useSeriesCategorySavePath = true
    _ = try await makeClient().addTorrentFile(
      at: torrentURL,
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: settings,
      kind: .series
    )

    let request = try XCTUnwrap(addRequest)
    let body = String(decoding: try XCTUnwrap(requestBody(of: request)), as: UTF8.self)
    XCTAssertTrue(body.contains("name=\"category\""))
    XCTAssertTrue(body.contains("\r\n\r\ntv-sonarr\r\n"))
    XCTAssertFalse(body.contains("name=\"savepath\""))
  }

  func testAddsTorrentFileAsMultipartFormData() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let torrentURL = directory.appendingPathComponent("sample.torrent")
    try Data("torrent-bytes".utf8).write(to: torrentURL)

    var requests: [URLRequest] = []
    StubURLProtocol.handler = { request in
      requests.append(request)
      let body = request.url?.path.hasSuffix("/auth/login") == true ? "Ok." : ""
      return (200, Data(body.utf8))
    }
    defer { StubURLProtocol.handler = nil }

    _ = try await makeClient().addTorrentFile(
      at: torrentURL,
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: AppSettings(),
      kind: .movie
    )

    let request = try XCTUnwrap(requests.first { $0.url?.path.hasSuffix("/torrents/add") == true })
    let body = String(decoding: try XCTUnwrap(requestBody(of: request)), as: UTF8.self)
    XCTAssertTrue(
      request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=")
        == true)
    XCTAssertTrue(body.contains("name=\"torrents\"; filename=\"sample.torrent\""))
    XCTAssertTrue(body.contains("name=\"savepath\""))
    XCTAssertTrue(body.contains("name=\"category\""))
    XCTAssertTrue(body.contains("\r\n\r\nradarr\r\n"))
    XCTAssertTrue(body.contains("/movies"))
    XCTAssertTrue(body.contains("torrent-bytes"))
  }

  func testReportsExistingMagnetWithoutSendingItAgain() async throws {
    var addWasSent = false
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data(#"[{"name":"Already Added"}]"#.utf8))
      }
      addWasSent = true
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let result = try await makeClient().addMagnet(
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: AppSettings(),
      kind: .movie
    )

    XCTAssertEqual(result, .alreadyExists(name: "Already Added"))
    XCTAssertFalse(addWasSent)
  }

  func testDetectsDuplicateTorrentFileFromMetainfoHash() async throws {
    let torrentData = Data("d4:infod4:name4:Testee".utf8)
    let infoHash = try XCTUnwrap(QBittorrentClient.TorrentInfoHash.fromTorrentFile(torrentData))
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let torrentURL = directory.appendingPathComponent("sample.torrent")
    try torrentData.write(to: torrentURL)

    var addWasSent = false
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        let queryHash = request.url.flatMap {
          URLComponents(url: $0, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "hashes" })?.value
        }
        XCTAssertEqual(queryHash, infoHash)
        return (200, Data(#"[{"name":"Already Added"}]"#.utf8))
      }
      addWasSent = true
      return (200, Data("Ok.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    let result = try await makeClient().addTorrentFile(
      at: torrentURL,
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: AppSettings(),
      kind: .movie
    )

    XCTAssertEqual(result, .alreadyExists(name: "Already Added"))
    XCTAssertFalse(addWasSent)
  }

  func testReportsRejectedSavePathFromQBittorrent() async {
    StubURLProtocol.handler = { request in
      if request.url?.path.hasSuffix("/auth/login") == true {
        return (200, Data("Ok.".utf8))
      }
      if request.url?.path.hasSuffix("/torrents/info") == true {
        return (200, Data("[]".utf8))
      }
      return (200, Data("Fails.".utf8))
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.moviesDirectory = "/remote/movies"
    do {
      _ = try await makeClient().addMagnet(
        "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
        url: "http://localhost:8080",
        credentials: Credentials(username: "user", password: "pass"),
        settings: settings,
        kind: .movie
      )
      XCTFail("Expected qBittorrent to reject the configured path")
    } catch let error as QBittorrentError {
      XCTAssertEqual(error, .torrentRejected(savePath: "/remote/movies"))
      XCTAssertTrue(error.localizedDescription.contains("qBittorrent machine"))
      XCTAssertTrue(error.localizedDescription.contains("/remote/movies"))
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testParsesHexAndBase32MagnetHashes() {
    XCTAssertEqual(
      QBittorrentClient.TorrentInfoHash.fromMagnet(
        "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"),
      "0123456789abcdef0123456789abcdef01234567"
    )
    XCTAssertEqual(
      QBittorrentClient.TorrentInfoHash.fromMagnet(
        "magnet:?xt=urn:btih:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
      String(repeating: "0", count: 40)
    )
  }

  func testHashesV2TorrentMetainfoWithSHA256() throws {
    let infoDictionary = Data("d12:meta versioni2e4:name4:Teste".utf8)
    let metainfo = Data("d4:info".utf8) + infoDictionary + Data("e".utf8)
    let expectedHash = SHA256.hash(data: infoDictionary)
      .map { String(format: "%02x", $0) }
      .joined()

    XCTAssertEqual(
      QBittorrentClient.TorrentInfoHash.fromTorrentFile(metainfo),
      expectedHash
    )
  }

  func testUpdateTorrentKindWithCustomSavePathSetsCategoryAndLocation() async throws {
    var categoryBody: String?
    var locationBody: String?
    var autoMgmtCalled = false

    StubURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      if path.hasSuffix("/auth/login") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/setCategory") {
        categoryBody = self.requestBody(of: request).flatMap { String(data: $0, encoding: .utf8) }
        return (200, Data())
      }
      if path.hasSuffix("/torrents/setLocation") {
        locationBody = self.requestBody(of: request).flatMap { String(data: $0, encoding: .utf8) }
        return (200, Data())
      }
      if path.hasSuffix("/torrents/setAutoManagement") {
        autoMgmtCalled = true
        return (200, Data())
      }
      return (200, Data())
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.seriesCategory = "tv-sonarr"
    settings.seriesDirectory = "/media/tv"
    settings.useSeriesCategorySavePath = false

    try await makeClient().updateTorrentKind(
      hash: "0123456789abcdef0123456789abcdef01234567",
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: settings,
      kind: .series
    )

    XCTAssertEqual(
      categoryBody,
      "category=tv-sonarr&hashes=0123456789abcdef0123456789abcdef01234567"
    )
    XCTAssertEqual(
      locationBody,
      "hashes=0123456789abcdef0123456789abcdef01234567&location=%2Fmedia%2Ftv"
    )
    XCTAssertFalse(autoMgmtCalled)
  }

  func testUpdateTorrentKindWithCategorySavePathEnablesAutoManagement() async throws {
    var categoryBody: String?
    var autoMgmtBody: String?
    var locationCalled = false

    StubURLProtocol.handler = { request in
      let path = request.url?.path ?? ""
      if path.hasSuffix("/auth/login") {
        return (200, Data("Ok.".utf8))
      }
      if path.hasSuffix("/torrents/setCategory") {
        categoryBody = self.requestBody(of: request).flatMap { String(data: $0, encoding: .utf8) }
        return (200, Data())
      }
      if path.hasSuffix("/torrents/setLocation") {
        locationCalled = true
        return (200, Data())
      }
      if path.hasSuffix("/torrents/setAutoManagement") {
        autoMgmtBody = self.requestBody(of: request).flatMap { String(data: $0, encoding: .utf8) }
        return (200, Data())
      }
      return (200, Data())
    }
    defer { StubURLProtocol.handler = nil }

    var settings = AppSettings()
    settings.moviesCategory = "radarr"
    settings.useMoviesCategorySavePath = true

    try await makeClient().updateTorrentKind(
      hash: "0123456789abcdef0123456789abcdef01234567",
      url: "http://localhost:8080",
      credentials: Credentials(username: "user", password: "pass"),
      settings: settings,
      kind: .movie
    )

    XCTAssertEqual(
      categoryBody,
      "category=radarr&hashes=0123456789abcdef0123456789abcdef01234567"
    )
    XCTAssertEqual(
      autoMgmtBody,
      "enable=true&hashes=0123456789abcdef0123456789abcdef01234567"
    )
    XCTAssertFalse(locationCalled)
  }

  private func makeClient() -> QBittorrentClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    return QBittorrentClient(session: URLSession(configuration: configuration))
  }

  private func requestBody(of request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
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
    let (status, data) = handler(request)
    let response = HTTPURLResponse(
      url: request.url!,
      statusCode: status,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "text/plain"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
