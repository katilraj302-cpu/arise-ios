import XCTest
@testable import Integrations

/// The SponsorBlock lookup: the URL the API expects, and the shapes it answers with.
final class SponsorBlockTests: XCTestCase {
    func testTheURLNamesTheCategoriesAndOnlyTheSkipActions() throws {
        let url = try XCTUnwrap(SponsorBlockClient.url(videoID: "dQw4w9WgXcQ", categories: [.sponsor, .musicOfftopic]))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "sponsor.ajay.app")
        XCTAssertEqual(components.path, "/api/skipSegments/dQw4w9WgXcQ")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["categories"], "[\"sponsor\",\"music_offtopic\"]")
        XCTAssertEqual(items["actionTypes"], "[\"skip\",\"mute\"]")
    }

    func testAFlatSegmentArrayIsParsedEarliestFirst() {
        let json = """
        [
          {"category":"sponsor","segment":[45.5,72.0],"UUID":"a","actionType":"skip","votes":3,"locked":0},
          {"category":"music_offtopic","segment":[12,20.25],"UUID":"b","actionType":"mute"}
        ]
        """
        let segments = SponsorBlockClient.parse(Data(json.utf8))
        XCTAssertEqual(segments.map(\.category), ["music_offtopic", "sponsor"])
        XCTAssertEqual(segments.first?.start, 12)
        XCTAssertEqual(segments.first?.end, 20.25)
        XCTAssertEqual(segments.last?.duration, 26.5)
    }

    func testMalformedRowsAreDroppedAndBackwardsRangesAreFixed() {
        let json = """
        [
          {"category":"sponsor","segment":[30,10]},
          {"category":"intro"},
          {"segment":[1,2]},
          {"category":"outro","segment":[5,5]}
        ]
        """
        let segments = SponsorBlockClient.parse(Data(json.utf8))
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments.first?.start, 10)
        XCTAssertEqual(segments.first?.end, 30)
    }

    func testAnEmptyAnswerIsAnEmptyList() {
        XCTAssertTrue(SponsorBlockClient.parse(Data("[]".utf8)).isEmpty)
        XCTAssertTrue(SponsorBlockClient.parse(Data("<html>".utf8)).isEmpty)
    }
}
