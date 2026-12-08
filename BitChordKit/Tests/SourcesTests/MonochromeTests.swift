import XCTest
@testable import Sources

/// Monochrome's search answer, and the row-to-``Song`` mapping the source makes of it.
final class MonochromeTests: XCTestCase {
    private let json = """
    {
      "tracks": [
        {"trackId": "7643221", "title": "Kesariya", "artistNames": ["Arijit Singh", "Amitabh Bhattacharya"],
         "duration": 268, "artwork": "https://img.example/kesariya.jpg", "explicit": false, "playable": true},
        {"id": "9910", "title": "No Track Id Key", "artistNames": [], "duration": 200, "playable": true},
        {"trackId": "555", "title": "Cannot Stream", "artistNames": ["X"], "playable": false},
        {"id": "777", "title": "  "},
        {"trackId": "888", "title": "No Artists", "duration": 100}
      ]
    }
    """

    func testRowsKeepTheirIdentityAndArtists() throws {
        let tracks = MonochromeService.parseSearch(Data(json.utf8))
        XCTAssertEqual(tracks.map(\.id), ["7643221", "9910", "888"])
        XCTAssertEqual(tracks[0].artist, "Arijit Singh, Amitabh Bhattacharya")
        XCTAssertEqual(tracks[0].durationSeconds, 268)
        XCTAssertEqual(tracks[0].artwork, "https://img.example/kesariya.jpg")
        XCTAssertFalse(tracks[0].isExplicit)
    }

    func testUnplayableAndUntitledRowsAreDropped() {
        let tracks = MonochromeService.parseSearch(Data(json.utf8))
        XCTAssertFalse(tracks.contains { $0.id == "555" }, "the API says this one cannot be streamed")
        XCTAssertFalse(tracks.contains { $0.id == "777" }, "a blank title is not a result")
    }

    func testAMissingArtistListFallsBackRatherThanLeavingItBlank() {
        let tracks = MonochromeService.parseSearch(Data(json.utf8))
        let last = try? XCTUnwrap(tracks.last)
        XCTAssertEqual(last?.artist, "Unknown Artist")
    }

    func testGarbageIsAnEmptySearchNotACrash() {
        XCTAssertTrue(MonochromeService.parseSearch(Data("<html>".utf8)).isEmpty)
        XCTAssertTrue(MonochromeService.parseSearch(Data("{}".utf8)).isEmpty)
        XCTAssertTrue(MonochromeService.parseSearch(Data("{\"tracks\":[]}".utf8)).isEmpty)
    }
}
