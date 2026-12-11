import Foundation
import MagnetLinkerCore
import XCTest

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
    try await client.addMagnet(
      "magnet:?xt=urn:btih:abc123&dn=Film",
      url: "http://localhost:8080/",
      credentials: Credentials(username: "user", password: "p@ss"),
      settings: settings,
      kind: .movie
    )

    let addRequest = try XCTUnwrap(
      requests.first { $0.url?.path.hasSuffix("/torrents/add") == true })
    let body = String(decoding: try XCTUnwrap(requestBody(of: addRequest)), as: UTF8.self)
    XCTAssertEqual(addRequest.httpMethod, "POST")
    XCTAssertTrue(body.contains("savepath=%2Fmovies"))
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
      try await makeClient().addMagnet(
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
      try await makeClient().addMagnet(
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
    try await makeClient().addMagnet(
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

    try await makeClient().addTorrentFile(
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
    XCTAssertTrue(body.contains("/movies"))
    XCTAssertTrue(body.contains("torrent-bytes"))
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
