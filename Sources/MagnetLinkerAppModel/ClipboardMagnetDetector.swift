struct ClipboardMagnetDetector {
  private var lastChangeCount: Int?
  private var lastMagnet = ""

  mutating func detect(changeCount: Int, contents: () -> String?) -> String? {
    guard changeCount != lastChangeCount else { return nil }
    lastChangeCount = changeCount
    guard let contents = contents(),
      contents.lowercased().hasPrefix("magnet:"),
      contents != lastMagnet
    else {
      return nil
    }
    lastMagnet = contents
    return contents
  }
}
