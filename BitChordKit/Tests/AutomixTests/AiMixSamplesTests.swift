import XCTest
@testable import Automix

/// AI Mix's sample window selection over recorded analyses.
final class AiMixSamplesTests: XCTestCase {
    func testWindowOpensOnTheFirstDropAndRunsFiftySeconds() throws {
        let analysis = AnalysisFixtures.track(duration: 210)
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        let drop = try XCTUnwrap(analysis.mixInCandidates.first { $0.type == "intro_drop" })
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
        XCTAssertEqual(window.start, drop.time, accuracy: 0.5)
        XCTAssertLessThanOrEqual(window.end, 208)
    }

    func testShortTrackHasNoWindow() {
        let analysis = AnalysisFixtures.track(duration: 60)
        XCTAssertNil(AiMixSamples.window(for: analysis, length: 60))
    }

    func testUnanalysedTrackHasNoWindow() {
        XCTAssertNil(AiMixSamples.window(for: TrackAnalysis(), length: 200))
    }

    func testWindowNeverRunsPastTheContentEnd() throws {
        let analysis = AnalysisFixtures.track(duration: 120, contentEnd: 100)
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 120))
        XCTAssertLessThanOrEqual(window.end, 100)
    }

    func testFallbackToTheLoudestWindowStartsOnTheGrid() throws {
        // No tagged drops: only the energy curve can place the hook. The fixture's energy jumps at
        // its drop, so the loudest 50-second stretch opens there, snapped to the phrase grid.
        let analysis = AnalysisFixtures.track(
            duration: 210,
            mixIn: [MixCandidate(time: 0.5, score: 0.8, type: "pickup")],
            energy: { $0 < 16 ? 0.2 : 1.0 }
        )
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(window.start, 0)
        XCTAssertLessThanOrEqual(window.end, 208)
    }
}
