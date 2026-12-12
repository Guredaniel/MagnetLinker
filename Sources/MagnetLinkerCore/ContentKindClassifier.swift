import Foundation

/// Infers whether a torrent name or magnet link represents a movie or a series.
public enum ContentKindClassifier {
  private static let seriesPatterns: [NSRegularExpression] = {
    let patterns = [
      // S01E02, S1E2, S01E01-E02, S01E01E02
      #"(?<![A-Za-z0-9])S\d{1,2}E\d{1,3}(?:[-E]?\d{1,3})*(?![A-Za-z0-9])"#,
      // Season pack or range: S01, S01-02, S01-S08
      #"(?<![A-Za-z0-9])S\d{1,2}(?:[-–]S?\d{1,2})?(?![A-Za-z0-9])"#,
      // "Season 1", "Season.02", "Сезон 1"
      #"(?<![A-Za-z0-9\p{Cyrillic}])(?:Season|Сезон)[\s._-]*\d{1,2}(?![A-Za-z0-9\p{Cyrillic}])"#,
      // 1x05, 02x01-06
      #"(?<![A-Za-z0-9])\d{1,2}x\d{1,3}(?:[-–]\d{1,3})?(?![A-Za-z0-9])"#,
      // Ep 05, Episode 12
      #"(?<![A-Za-z0-9])(?:Ep|Episode)[\s._-]*\d{1,3}(?![A-Za-z0-9])"#,
      // Mini-series, TV series, Complete Series, Complete Season
      #"(?<![A-Za-z0-9])(?:Complete[\s._-]+(?:Series|Season)|Mini[\s._-]*Series|TV[\s._-]*Series)(?![A-Za-z0-9])"#,
    ]
    return patterns.compactMap {
      try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }
  }()

  private static let completeWordRegex = try? NSRegularExpression(
    pattern: #"(?<![A-Za-z0-9])Complete(?![A-Za-z0-9])"#,
    options: [.caseInsensitive]
  )

  private static let movieEditionCompleteRegex = try? NSRegularExpression(
    pattern:
      #"(?<![A-Za-z0-9])Complete[\s._-]+(?:Edition|Cut|Collection|Trilogy|Saga)(?![A-Za-z0-9])"#,
    options: [.caseInsensitive]
  )

  private static let yearRegex = try? NSRegularExpression(
    pattern: #"(?<!\d)(?:19\d{2}|20\d{2})(?!\d)"#,
    options: []
  )

  private static let videoReleaseTagRegex = try? NSRegularExpression(
    pattern:
      #"(?<![A-Za-z0-9])(?:WEB-?DLRip|WEB-?DL|WEBRip|BDRip|HDRip|DVDRip|BluRay|REMUX|HDTVRip)(?![A-Za-z0-9])"#,
    options: [.caseInsensitive]
  )

  /// Extracts and decodes the `dn` (display name) parameter from a magnet URI, if present.
  public static func magnetDisplayName(from magnet: String) -> String? {
    guard let components = URLComponents(string: magnet),
      let queryItems = components.queryItems,
      let rawName = queryItems.first(where: { $0.name.lowercased() == "dn" })?.value
    else {
      return nil
    }
    var decoded = rawName.replacingOccurrences(of: "+", with: " ")
    if let unescaped = decoded.removingPercentEncoding {
      decoded = unescaped.replacingOccurrences(of: "+", with: " ")
    }
    decoded = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    return decoded.isEmpty ? nil : decoded
  }

  /// Classifies a magnet URI by inspecting its `dn` display name.
  public static func classify(magnet: String) -> ContentKind? {
    guard let displayName = magnetDisplayName(from: magnet) else { return nil }
    return classify(name: displayName)
  }

  /// Classifies a `.torrent` filename (stripping the `.torrent` extension if present).
  public static func classify(torrentFileName: String) -> ContentKind? {
    let trimmed = torrentFileName.trimmingCharacters(in: .whitespacesAndNewlines)
    let baseName: String
    if trimmed.lowercased().hasSuffix(".torrent") {
      baseName = String(trimmed.dropLast(".torrent".count))
    } else {
      baseName = trimmed
    }
    return classify(name: baseName)
  }

  /// Classifies a release/title string as `.series`, `.movie`, or `nil` when ambiguous.
  public static func classify(name: String) -> ContentKind? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if seriesPatterns.contains(where: { matches($0, in: trimmed) }) {
      return .series
    }

    if let completeWordRegex, matches(completeWordRegex, in: trimmed),
      !(movieEditionCompleteRegex.map { matches($0, in: trimmed) } ?? false)
    {
      return .series
    }

    if let yearRegex, matches(yearRegex, in: trimmed) {
      return .movie
    }

    if let videoReleaseTagRegex, matches(videoReleaseTagRegex, in: trimmed) {
      return .movie
    }

    return nil
  }

  private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.firstMatch(in: text, options: [], range: range) != nil
  }
}
