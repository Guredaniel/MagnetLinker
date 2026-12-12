import MagnetLinkerCore
import XCTest

final class ContentKindClassifierTests: XCTestCase {
  func testDecodesMagnetDisplayName() {
    let magnet =
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Severance.S02E01.1080p.WEB-DL&tr=udp%3A%2F%2Ftracker.example.com"
    XCTAssertEqual(
      ContentKindClassifier.magnetDisplayName(from: magnet),
      "Severance.S02E01.1080p.WEB-DL"
    )

    let plusEncoded = "magnet:?xt=urn:btih:abc&dn=Dune+Part+Two+2024+1080p"
    XCTAssertEqual(
      ContentKindClassifier.magnetDisplayName(from: plusEncoded),
      "Dune Part Two 2024 1080p"
    )

    let noName = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"
    XCTAssertNil(ContentKindClassifier.magnetDisplayName(from: noName))
  }

  func testClassifiesSeriesPatterns() {
    XCTAssertEqual(ContentKindClassifier.classify(name: "Severance.S02E01.1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "The.Last.of.Us.2023.S01E05.2160p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Fallout.2024.S01.COMPLETE.1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Andor Season 2 1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Show.Name.1x04.HDTV"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Mini.Show.Ep03.720p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Breaking.Bad.Complete.Series.1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Chernobyl.Mini-Series.2019"), .series)
  }

  func testClassifiesMovieYearPatterns() {
    XCTAssertEqual(ContentKindClassifier.classify(name: "Dune.Part.Two.2024.1080p.BluRay"), .movie)
    XCTAssertEqual(ContentKindClassifier.classify(name: "The Matrix (1999) 2160p"), .movie)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Oppenheimer [2023] REMUX"), .movie)
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "Lord.of.the.Rings.2001.Complete.Edition.1080p"),
      .movie
    )
  }

  func testClassifiesTorrentFileNameAndAmbiguousNames() {
    XCTAssertEqual(
      ContentKindClassifier.classify(torrentFileName: "Blade.Runner.2049.2017.1080p.torrent"),
      .movie
    )
    XCTAssertEqual(
      ContentKindClassifier.classify(torrentFileName: "Shogun.S01E01.1080p.torrent"),
      .series
    )
    XCTAssertNil(ContentKindClassifier.classify(name: "ubuntu-24.04-desktop-amd64"))
    XCTAssertNil(ContentKindClassifier.classify(name: ""))
  }
}
