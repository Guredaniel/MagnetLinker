import Foundation

public enum ContentKind: Sendable {
  case movie
  case series
}

public enum QBittorrentError: Error, LocalizedError, Equatable {
  case invalidURL
  case missingCredentials
  case loginFailed(String)
  case requestFailed(String)
  case networkFailure(action: String, code: URLError.Code)
  case invalidResponse

  public var errorDescription: String? {
    switch self {
    case .invalidURL:
      return "Enter a valid qBittorrent HTTP or HTTPS URL."
    case .missingCredentials:
      return "Save qBittorrent credentials in Settings before adding torrents."
    case .loginFailed(let message):
      return "qBittorrent login failed: \(message)"
    case .requestFailed(let message):
      return message
    case .networkFailure(let action, let code):
      return "\(action): \(Self.networkFailureReason(for: code))"
    case .invalidResponse:
      return "qBittorrent returned an invalid response."
    }
  }

  private static func networkFailureReason(for code: URLError.Code) -> String {
    switch code {
    case .notConnectedToInternet:
      "This Mac appears to be offline. Check Wi-Fi or the local network."
    case .cannotFindHost, .dnsLookupFailed:
      "The server name could not be found. Check the host in the qBittorrent Web UI URL."
    case .cannotConnectToHost, .networkConnectionLost:
      "The server could not be reached. Verify qBittorrent is running and the URL's host and port are correct."
    case .timedOut:
      "The server did not respond in time. Check the network and qBittorrent Web UI."
    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
      .serverCertificateNotYetValid:
      "The HTTPS certificate could not be verified. Check the URL and the server's certificate."
    default:
      "A network error occurred (URL error \(code.rawValue))."
    }
  }
}

public actor QBittorrentClient {
  private let session: URLSession

  public init(session: URLSession = URLSession(configuration: .ephemeral)) {
    self.session = session
  }

  public func checkConnection(
    url: String,
    credentials: Credentials?
  ) async throws -> String {
    let base = try baseURL(url)
    if let credentials {
      try await login(baseURL: base, credentials: credentials)
    }
    var request = URLRequest(url: endpoint("app/version", baseURL: base))
    request.timeoutInterval = 10
    let (data, response) = try await send(request, action: "Could not reach qBittorrent")
    try validate(response, data: data, action: "qBittorrent connection check failed")
    return String(decoding: data, as: UTF8.self)
  }

  public func addMagnet(
    _ magnet: String,
    url: String,
    credentials: Credentials?,
    settings: AppSettings,
    kind: ContentKind
  ) async throws {
    guard magnet.lowercased().hasPrefix("magnet:?") else {
      throw QBittorrentError.requestFailed("The link is not a valid magnet URI.")
    }
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    try await login(baseURL: base, credentials: credentials)

    var fields = ["urls": magnet]
    if let path = savePath(settings: settings, kind: kind) {
      fields["savepath"] = path
    }
    var request = URLRequest(url: endpoint("torrents/add", baseURL: base))
    request.httpMethod = "POST"
    request.timeoutInterval = 15
    request.setValue(
      "application/x-www-form-urlencoded; charset=utf-8",
      forHTTPHeaderField: "Content-Type"
    )
    request.httpBody = formEncoded(fields)
    let (data, response) = try await send(
      request,
      action: "Could not send the magnet link to qBittorrent"
    )
    try validate(response, data: data, action: "Could not add the magnet link")
  }

  public func addTorrentFile(
    at fileURL: URL,
    url: String,
    credentials: Credentials?,
    settings: AppSettings,
    kind: ContentKind
  ) async throws {
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    guard fileURL.pathExtension.lowercased() == "torrent" else {
      throw QBittorrentError.requestFailed("Choose a .torrent file.")
    }
    try await login(baseURL: base, credentials: credentials)

    let fileData = try Data(contentsOf: fileURL)
    let boundary = "MagnetLinker-\(UUID().uuidString)"
    var body = Data()
    if let path = savePath(settings: settings, kind: kind) {
      body.append("--\(boundary)\r\n".data(using: .utf8)!)
      body.append("Content-Disposition: form-data; name=\"savepath\"\r\n\r\n".data(using: .utf8)!)
      body.append("\(path)\r\n".data(using: .utf8)!)
    }
    body.append("--\(boundary)\r\n".data(using: .utf8)!)
    body.append(
      "Content-Disposition: form-data; name=\"torrents\"; filename=\"\(fileURL.lastPathComponent)\"\r\n"
        .data(using: .utf8)!
    )
    body.append("Content-Type: application/x-bittorrent\r\n\r\n".data(using: .utf8)!)
    body.append(fileData)
    body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

    var request = URLRequest(url: endpoint("torrents/add", baseURL: base))
    request.httpMethod = "POST"
    request.timeoutInterval = 20
    request.setValue(
      "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    let (data, response) = try await send(
      request,
      action: "Could not send the torrent file to qBittorrent"
    )
    try validate(response, data: data, action: "Could not add the torrent file")
  }

  private func login(baseURL: URL, credentials: Credentials) async throws {
    var request = URLRequest(url: endpoint("auth/login", baseURL: baseURL))
    request.httpMethod = "POST"
    request.timeoutInterval = 10
    request.setValue(
      "application/x-www-form-urlencoded; charset=utf-8",
      forHTTPHeaderField: "Content-Type"
    )
    request.httpBody = formEncoded([
      "username": credentials.username,
      "password": credentials.password,
    ])
    let (data, response) = try await send(
      request, action: "Could not contact qBittorrent to log in")
    guard let http = response as? HTTPURLResponse else {
      throw QBittorrentError.invalidResponse
    }
    let message = String(decoding: data, as: UTF8.self).trimmingCharacters(
      in: .whitespacesAndNewlines)
    let acceptedNoContent = http.statusCode == 204 && message.isEmpty
    guard
      (200..<300).contains(http.statusCode),
      message == "Ok." || acceptedNoContent
    else {
      throw QBittorrentError.loginFailed(message.isEmpty ? "HTTP \(http.statusCode)" : message)
    }
  }

  private func baseURL(_ value: String) throws -> URL {
    guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
      let scheme = url.scheme?.lowercased(),
      ["http", "https"].contains(scheme),
      url.host != nil
    else {
      throw QBittorrentError.invalidURL
    }
    return url
  }

  private func endpoint(_ path: String, baseURL: URL) -> URL {
    let components = ["api", "v2"] + path.split(separator: "/").map(String.init)
    return components.reduce(baseURL) { url, component in
      url.appendingPathComponent(component)
    }
  }

  private func validate(_ response: URLResponse, data: Data, action: String) throws {
    guard let http = response as? HTTPURLResponse else {
      throw QBittorrentError.invalidResponse
    }
    guard (200..<300).contains(http.statusCode) else {
      let body = String(decoding: data, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let detail = body.isEmpty ? "HTTP \(http.statusCode)" : "HTTP \(http.statusCode): \(body)"
      throw QBittorrentError.requestFailed("\(action): \(detail)")
    }
  }

  private func send(_ request: URLRequest, action: String) async throws -> (Data, URLResponse) {
    do {
      return try await session.data(for: request)
    } catch {
      let nsError = error as NSError
      guard nsError.domain == NSURLErrorDomain else {
        throw QBittorrentError.requestFailed("\(action): \(error.localizedDescription)")
      }
      throw QBittorrentError.networkFailure(
        action: action,
        code: URLError.Code(rawValue: nsError.code)
      )
    }
  }

  private func savePath(settings: AppSettings, kind: ContentKind) -> String? {
    let path: String
    switch kind {
    case .movie:
      path = settings.moviesDirectory
    case .series:
      path = settings.seriesDirectory
    }
    return path.isEmpty ? nil : path
  }

  private func formEncoded(_ values: [String: String]) -> Data {
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    let string = values.keys.sorted().map { key in
      let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
      let encodedValue =
        values[key, default: ""].addingPercentEncoding(withAllowedCharacters: allowed)
        ?? values[key, default: ""]
      return "\(encodedKey)=\(encodedValue)"
    }
    .joined(separator: "&")
    return Data(string.utf8)
  }
}
