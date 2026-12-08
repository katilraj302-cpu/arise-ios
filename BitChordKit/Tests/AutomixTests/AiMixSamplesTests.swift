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

    func testAHeadPassWithoutADropWaitsForTheWholeTrack() {
        // Ready, but only the opening window was decoded: no curve, no tagged hook. Falling back to
        // "the latest legal start" here would open the listener on the song's closing stretch.
        let head = TrackAnalysis(status: TrackAnalysis.statusReady, trackId: "head0001", duration: 200, bpm: 120, beatInterval: 0.5)
        XCTAssertNil(AiMixSamples.window(for: head, length: 200))
    }

    func testATrackWithoutATempoStillGetsItsHook() {
        // A spoken-word or free-tempo track has no beat grid, but its drop is still the best part.
        let analysis = TrackAnalysis(
            status: TrackAnalysis.statusReady,
            trackId: "noTempo001",
            duration: 200,
            mixInCandidates: [MixCandidate(time: 20, score: 0.8, type: "main_drop")]
        )
        XCTAssertEqual(AiMixSamples.window(for: analysis, length: 200)?.start ?? -1, 20, accuracy: 1.0)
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

    // MARK: - The provisional window

    func testAnUnmeasuredTrackStillGetsAFiftySecondSample() throws {
        // The measured window is not there yet (or never will be: the whole-file pass waits for a
        // complete cached copy). AI Mix must still keep its promise, so it skips the opening and
        // runs one sample rather than playing the song from its first frame.
        let window = try XCTUnwrap(AiMixSamples.provisionalWindow(length: 210))
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
        XCTAssertGreaterThan(window.start, 8, "past the intro")
        XCTAssertLessThan(window.start, 60, "not somewhere near the end")
        XCTAssertLessThanOrEqual(window.end, 208)
    }

    func testTheProvisionalSampleNeverRunsPastTheTrack() throws {
        // A track only just long enough: the start is pulled back so the sample still fits.
        let window = try XCTUnwrap(AiMixSamples.provisionalWindow(length: 80))
        XCTAssertGreaterThanOrEqual(window.start, 0)
        XCTAssertLessThanOrEqual(window.end, 78)
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
    }

    func testAShortTrackHasNoProvisionalWindow() {
        XCTAssertNil(AiMixSamples.provisionalWindow(length: 60))
    }
}
