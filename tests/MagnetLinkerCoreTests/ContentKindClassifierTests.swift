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
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "The.Last.of.Us.2023.S01E05.2160p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Fallout.2024.S01.COMPLETE.1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Andor Season 2 1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Show.Name.1x04.HDTV"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Mini.Show.Ep03.720p"), .series)
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "Breaking.Bad.Complete.Series.1080p"), .series)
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

  func testClassifiesRutorSeriesAndMovieMagnets() {
    let seriesMagnet =
      "magnet:?xt=urn:btih:4e06fa747c585fba9fd923b7ae1e2a2e4f1f7165&dn=rutor.info_%D0%A2%D0%B5%D0%BB%D0%BE+%2F+The+Body+%5BS01%5D+%282026%29+WEB-DL+1080p+%7C+D&tr=udp://opentor.net:6969&tr=http://retracker.local/announce"
    XCTAssertEqual(ContentKindClassifier.classify(magnet: seriesMagnet), .series)

    let movieMagnet =
      "magnet:?xt=urn:btih:673f162ee50476fcb7eb9395779bab97f7872502&dn=rutor.info_%D0%94%D0%B5%D0%BD%D1%8C+%D0%BD%D0%B0%D0%BF%D0%B5%D1%80%D0%B5%D0%BA%D0%BE%D1%81%D1%8F%D0%BA+%2F+Bad+Day+%282026%29+WEB-DL+1080p+%D0%BE%D1%82+EniaHD+%7C+D+%7C+Movie+Dubbing&tr=udp://opentor.net:6969&tr=http://retracker.local/announce"
    XCTAssertEqual(ContentKindClassifier.classify(magnet: movieMagnet), .movie)

    XCTAssertEqual(
      ContentKindClassifier.classify(
        name: "Гангстерленд / MobLand [S01-02] (2025-2026) WEB-DLRip | LostFilm"),
      .series
    )
    XCTAssertEqual(
      ContentKindClassifier.classify(
        name: "Джентльмены / The Gentlemen [S02] (2026) WEB-DL 1080p от EniaHD | D | Movie Dubbing"),
      .series
    )
    XCTAssertEqual(
      ContentKindClassifier.classify(
        name:
          "Декстер: Воскрешение / Dexter: Resurrection [02x01-06 из 10] (2026) WEB-DL 1080p | HDrezka Studio"
      ),
      .series
    )
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "Битва моторов WEB-DLRip-AVC от ExKinoRay"),
      .movie
    )

    let doubleEncodedSeriesMagnet =
      "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=rutor.info_%D0%A1%D0%BA%D0%B0%D0%BC%D0%B5%D0%B9%D0%BA%D0%B0+%D0%B7%D0%B0%D0%BF%D0%B0%D1%81%D0%BD%D1%8B%D1%85+%255BS01-02%255D+%25282025%2529+WEB-DLRip-AVC+%D0%BE%D1%82+ExKinoRay"
    XCTAssertEqual(
      ContentKindClassifier.magnetDisplayName(from: doubleEncodedSeriesMagnet),
      "rutor.info_Скамейка запасных [S01-02] (2025) WEB-DLRip-AVC от ExKinoRay"
    )
    XCTAssertEqual(ContentKindClassifier.classify(magnet: doubleEncodedSeriesMagnet), .series)

    // Russian season keyword and series-over-year priority
    XCTAssertEqual(ContentKindClassifier.classify(name: "Игра престолов Сезон 2 1080p"), .series)
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "Blade Runner 2099 [S01] (2026) WEB-DL 1080p"),
      .series
    )

    // Complete edition/trilogy/saga stay movies while standalone Complete is series
    XCTAssertEqual(ContentKindClassifier.classify(name: "The.Show.Complete.1080p"), .series)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Dune.2021.Complete.Trilogy.2160p"), .movie)
    XCTAssertEqual(
      ContentKindClassifier.classify(name: "Star.Wars.2019.Complete.Saga.1080p"), .movie)

    // Video release tags without a year still classify as movies
    XCTAssertEqual(ContentKindClassifier.classify(name: "Some.Movie.BluRay.1080p"), .movie)
    XCTAssertEqual(ContentKindClassifier.classify(name: "Another.Film.BDRip"), .movie)

    // Empty or whitespace dn= returns nil
    XCTAssertNil(ContentKindClassifier.magnetDisplayName(from: "magnet:?xt=urn:btih:abc&dn="))
    XCTAssertNil(ContentKindClassifier.magnetDisplayName(from: "magnet:?xt=urn:btih:abc&dn=+++"))
  }
}
