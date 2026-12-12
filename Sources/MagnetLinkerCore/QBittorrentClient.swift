import CryptoKit
import Foundation

public enum ContentKind: Sendable {
  case movie
  case series
}

public struct QBittorrentCategory: Equatable, Identifiable, Sendable {
  public let name: String
  public let savePath: String

  public var id: String { name }

  public init(name: String, savePath: String) {
    self.name = name
    self.savePath = savePath
  }
}

public enum TorrentSubmissionResult: Equatable, Sendable {
  case added
  case alreadyExists(name: String?)
}

public enum QBittorrentError: Error, LocalizedError, Equatable {
  case invalidURL
  case missingCredentials
  case loginFailed(String)
  case requestFailed(String)
  case torrentRejected(savePath: String?)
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
    case .torrentRejected(let savePath):
      if let savePath, !savePath.isEmpty {
        return
          "qBittorrent rejected the torrent. Verify that the configured save path “\(savePath)” exists and is writable on the qBittorrent machine, then check its Web UI for details."
      }
      return
        "qBittorrent rejected the torrent. Check its Web UI for details; the torrent may be invalid or already present."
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

  public func listCategories(
    url: String,
    credentials: Credentials?
  ) async throws -> [QBittorrentCategory] {
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    try await login(baseURL: base, credentials: credentials)

    var request = URLRequest(url: endpoint("torrents/categories", baseURL: base))
    request.timeoutInterval = 10
    let (data, response) = try await send(request, action: "Could not load qBittorrent categories")
    try validate(response, data: data, action: "Could not load qBittorrent categories")
    guard let values = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]]
    else {
      throw QBittorrentError.invalidResponse
    }
    return values.map { key, value in
      QBittorrentCategory(
        name: value["name"] as? String ?? key,
        savePath: value["savePath"] as? String ?? ""
      )
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  public func addMagnet(
    _ magnet: String,
    url: String,
    credentials: Credentials?,
    settings: AppSettings,
    kind: ContentKind
  ) async throws -> TorrentSubmissionResult {
    guard magnet.lowercased().hasPrefix("magnet:?") else {
      throw QBittorrentError.requestFailed("The link is not a valid magnet URI.")
    }
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    try await login(baseURL: base, credentials: credentials)

    if let hash = TorrentInfoHash.fromMagnet(magnet),
      let existingName = try await existingTorrentName(hash: hash, baseURL: base)
    {
      return .alreadyExists(name: existingName)
    }

    var fields = ["urls": magnet]
    let category = category(settings: settings, kind: kind)
    if let category {
      fields["category"] = category
    }
    let path = savePath(settings: settings, kind: kind)
    if let path {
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
    try validateAddResponse(response, data: data, savePath: path)
    return .added
  }

  public static func infoHash(forMagnet magnet: String) -> String? {
    TorrentInfoHash.fromMagnet(magnet)
  }

  public static func infoHash(forTorrentFile data: Data) -> String? {
    TorrentInfoHash.fromTorrentFile(data)
  }

  public func updateTorrentKind(
    hash: String,
    url: String,
    credentials: Credentials?,
    settings: AppSettings,
    kind: ContentKind
  ) async throws {
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    try await login(baseURL: base, credentials: credentials)

    if let category = category(settings: settings, kind: kind) {
      var categoryRequest = URLRequest(url: endpoint("torrents/setCategory", baseURL: base))
      categoryRequest.httpMethod = "POST"
      categoryRequest.timeoutInterval = 15
      categoryRequest.setValue(
        "application/x-www-form-urlencoded; charset=utf-8",
        forHTTPHeaderField: "Content-Type"
      )
      categoryRequest.httpBody = formEncoded([
        "hashes": hash,
        "category": category,
      ])
      let (catData, catResponse) = try await send(
        categoryRequest,
        action: "Could not update the torrent category in qBittorrent"
      )
      try validate(catResponse, data: catData, action: "Could not update the torrent category")
    }

    if let path = savePath(settings: settings, kind: kind) {
      var locationRequest = URLRequest(url: endpoint("torrents/setLocation", baseURL: base))
      locationRequest.httpMethod = "POST"
      locationRequest.timeoutInterval = 15
      locationRequest.setValue(
        "application/x-www-form-urlencoded; charset=utf-8",
        forHTTPHeaderField: "Content-Type"
      )
      locationRequest.httpBody = formEncoded([
        "hashes": hash,
        "location": path,
      ])
      let (locData, locResponse) = try await send(
        locationRequest,
        action: "Could not move the torrent in qBittorrent"
      )
      try validate(locResponse, data: locData, action: "Could not move the torrent")
    } else {
      var autoMgmtRequest = URLRequest(
        url: endpoint("torrents/setAutoManagement", baseURL: base))
      autoMgmtRequest.httpMethod = "POST"
      autoMgmtRequest.timeoutInterval = 15
      autoMgmtRequest.setValue(
        "application/x-www-form-urlencoded; charset=utf-8",
        forHTTPHeaderField: "Content-Type"
      )
      autoMgmtRequest.httpBody = formEncoded([
        "hashes": hash,
        "enable": "true",
      ])
      let (autoData, autoResponse) = try await send(
        autoMgmtRequest,
        action: "Could not enable automatic torrent management in qBittorrent"
      )
      try validate(
        autoResponse, data: autoData, action: "Could not enable automatic torrent management")
    }
  }

  public func addTorrentFile(
    at fileURL: URL,
    url: String,
    credentials: Credentials?,
    settings: AppSettings,
    kind: ContentKind
  ) async throws -> TorrentSubmissionResult {
    let base = try baseURL(url)
    guard let credentials else { throw QBittorrentError.missingCredentials }
    guard fileURL.pathExtension.lowercased() == "torrent" else {
      throw QBittorrentError.requestFailed("Choose a .torrent file.")
    }
    try await login(baseURL: base, credentials: credentials)

    let fileData = try Data(contentsOf: fileURL)
    if let hash = TorrentInfoHash.fromTorrentFile(fileData),
      let existingName = try await existingTorrentName(hash: hash, baseURL: base)
    {
      return .alreadyExists(name: existingName)
    }

    let boundary = "MagnetLinker-\(UUID().uuidString)"
    var body = Data()
    let path = savePath(settings: settings, kind: kind)
    if let category = category(settings: settings, kind: kind) {
      body.append("--\(boundary)\r\n".data(using: .utf8)!)
      body.append("Content-Disposition: form-data; name=\"category\"\r\n\r\n".data(using: .utf8)!)
      body.append("\(category)\r\n".data(using: .utf8)!)
    }
    if let path {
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
    try validateAddResponse(response, data: data, savePath: path)
    return .added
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

  private func validateAddResponse(
    _ response: URLResponse,
    data: Data,
    savePath: String?
  ) throws {
    guard let http = response as? HTTPURLResponse else {
      throw QBittorrentError.invalidResponse
    }
    guard (200..<300).contains(http.statusCode) else {
      try validate(response, data: data, action: "Could not add the torrent")
      return
    }
    let body = String(decoding: data, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if body.caseInsensitiveCompare("Fails.") == .orderedSame {
      throw QBittorrentError.torrentRejected(savePath: savePath)
    }
  }

  private func existingTorrentName(hash: String, baseURL: URL) async throws -> String? {
    var components = URLComponents(
      url: endpoint("torrents/info", baseURL: baseURL), resolvingAgainstBaseURL: false)
    components?.queryItems = [URLQueryItem(name: "hashes", value: hash)]
    guard let url = components?.url else { throw QBittorrentError.invalidURL }
    var request = URLRequest(url: url)
    request.timeoutInterval = 10
    let (data, response) = try await send(request, action: "Could not check for duplicate torrents")
    try validate(response, data: data, action: "Could not check for duplicate torrents")
    guard
      let torrents = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else {
      throw QBittorrentError.invalidResponse
    }
    guard let torrent = torrents.first else { return nil }
    return torrent["name"] as? String
  }

  enum TorrentInfoHash {
    static func fromMagnet(_ magnet: String) -> String? {
      guard let components = URLComponents(string: magnet) else { return nil }
      for item in components.queryItems ?? [] where item.name.lowercased() == "xt" {
        guard let topic = item.value?.lowercased() else { continue }
        if topic.hasPrefix("urn:btih:") {
          let value = String(topic.dropFirst("urn:btih:".count))
          if value.count == 40, value.allSatisfy(\.isHexDigit) {
            return value
          }
          if value.count == 32, let bytes = decodeBase32(value), bytes.count == 20 {
            return bytes.map { String(format: "%02x", $0) }.joined()
          }
        }
        if topic.hasPrefix("urn:btmh:") {
          let value = String(topic.dropFirst("urn:btmh:".count))
          if value.hasPrefix("1220") {
            let hash = String(value.dropFirst(4))
            if hash.count == 64, hash.allSatisfy(\.isHexDigit) {
              return hash
            }
          }
        }
      }
      return nil
    }

    static func fromTorrentFile(_ data: Data) -> String? {
      var reader = BencodeReader(bytes: Array(data))
      guard let (infoRange, isV2) = reader.infoDictionaryRange() else { return nil }
      let infoData = Data(reader.bytes[infoRange])
      if isV2 {
        return SHA256.hash(data: infoData).map { String(format: "%02x", $0) }.joined()
      }
      return Insecure.SHA1.hash(data: infoData).map { String(format: "%02x", $0) }.joined()
    }

    private static func decodeBase32(_ value: String) -> [UInt8]? {
      var result: [UInt8] = []
      var accumulator: UInt32 = 0
      var bitCount = 0
      for scalar in value.unicodeScalars {
        let digit: UInt32
        switch scalar.value {
        case 97...122: digit = UInt32(scalar.value - 97)
        case 50...55: digit = UInt32(scalar.value - 50 + 26)
        default: return nil
        }
        accumulator = (accumulator << 5) | digit
        bitCount += 5
        if bitCount >= 8 {
          bitCount -= 8
          result.append(UInt8((accumulator >> bitCount) & 0xff))
          accumulator &= (1 << bitCount) - 1
        }
      }
      guard bitCount == 0 || accumulator == 0 else { return nil }
      return result
    }

    private struct BencodeReader {
      let bytes: [UInt8]
      private(set) var offset = 0

      mutating func infoDictionaryRange() -> (Range<Int>, Bool)? {
        guard consume(100) else { return nil }
        var infoRange: Range<Int>?
        var isV2 = false
        while offset < bytes.count, bytes[offset] != 101 {
          guard let key = readByteString() else { return nil }
          let valueStart = offset
          guard scanValue(depth: 0) else { return nil }
          if key == "info", valueStart < offset, bytes[valueStart] == 100 {
            infoRange = valueStart..<offset
            isV2 = containsMetaVersion2(in: valueStart..<offset)
          }
        }
        guard consume(101), offset == bytes.count, let infoRange else { return nil }
        return (infoRange, isV2)
      }

      private mutating func containsMetaVersion2(in range: Range<Int>) -> Bool {
        let savedOffset = offset
        defer { offset = savedOffset }
        offset = range.lowerBound + 1
        while offset < range.upperBound - 1, bytes[offset] != 101 {
          guard let key = readByteString() else { return false }
          let valueStart = offset
          guard scanValue(depth: 0) else { return false }
          if key == "meta version", valueStart < offset, bytes[valueStart] == 105 {
            let valueEnd = bytes[valueStart..<offset].lastIndex(of: 101) ?? valueStart
            return String(decoding: bytes[(valueStart + 1)..<valueEnd], as: UTF8.self) == "2"
          }
        }
        return false
      }

      private mutating func scanValue(depth: Int) -> Bool {
        guard depth < 128, offset < bytes.count else { return false }
        switch bytes[offset] {
        case 48...57:
          return readByteString() != nil
        case 105:
          offset += 1
          while offset < bytes.count, bytes[offset] != 101 { offset += 1 }
          return consume(101)
        case 108:
          offset += 1
          while offset < bytes.count, bytes[offset] != 101 {
            guard scanValue(depth: depth + 1) else { return false }
          }
          return consume(101)
        case 100:
          offset += 1
          while offset < bytes.count, bytes[offset] != 101 {
            guard readByteString() != nil, scanValue(depth: depth + 1) else { return false }
          }
          return consume(101)
        default:
          return false
        }
      }

      private mutating func readByteString() -> String? {
        let lengthStart = offset
        while offset < bytes.count, bytes[offset] != 58 {
          guard (48...57).contains(bytes[offset]) else { return nil }
          offset += 1
        }
        guard offset >= lengthStart, consume(58) else { return nil }
        guard let length = Int(String(decoding: bytes[lengthStart..<(offset - 1)], as: UTF8.self)),
          length >= 0, length <= bytes.count - offset
        else { return nil }
        let value = String(decoding: bytes[offset..<(offset + length)], as: UTF8.self)
        offset += length
        return value
      }

      private mutating func consume(_ byte: UInt8) -> Bool {
        guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1
        return true
      }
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
      if settings.useMoviesCategorySavePath { return nil }
      path = settings.moviesDirectory
    case .series:
      if settings.useSeriesCategorySavePath { return nil }
      path = settings.seriesDirectory
    }
    return path.isEmpty ? nil : path
  }

  private func category(settings: AppSettings, kind: ContentKind) -> String? {
    let category: String
    switch kind {
    case .movie:
      category = settings.moviesCategory
    case .series:
      category = settings.seriesCategory
    }
    let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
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
