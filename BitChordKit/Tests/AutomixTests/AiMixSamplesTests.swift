import XCTest
@testable import Automix

/// AI Mix's sample window: the loudest fifty seconds, chosen the way the Android app chooses it.
final class AiMixSamplesTests: XCTestCase {
    func testTheWindowOpensOnTheLoudestStretch() throws {
        // Quiet until the chorus lands at 1:30, loud after it: the sample must open there, not on
        // the track's first frame and not on a tagged drop.
        let analysis = AnalysisFixtures.track(
            duration: 210,
            energy: { $0 < 90 ? 0.2 : 1.0 }
        )
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
        XCTAssertEqual(window.start, 90, accuracy: 1.5)
        XCTAssertLessThanOrEqual(window.end, 210)
    }

    func testTheSampleRunsFiftySeconds() throws {
        let analysis = AnalysisFixtures.track(duration: 210)
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
    }

    func testAnUnmeasuredTrackOpensAThirdOfTheWayIn() throws {
        // No analysis at all: the same third the Android app falls back to. This is what makes AI
        // Mix audible immediately instead of waiting for a whole-file measurement.
        let window = try XCTUnwrap(AiMixSamples.window(for: TrackAnalysis(), length: 210))
        XCTAssertEqual(window.start, 69.3, accuracy: 1.5)
        XCTAssertEqual(window.duration, 50, accuracy: 0.001)
    }

    func testAHeadPassStillGetsItsSample() throws {
        // Ready, but only the opening window was decoded: no curve to read, so the fallback third
        // stands. Waiting for the whole-track pass is what made the feature look switched off.
        let head = TrackAnalysis(
            status: TrackAnalysis.statusReady, trackId: "head0001", duration: 210,
            bpm: 120, beatInterval: 0.5
        )
        let window = try XCTUnwrap(AiMixSamples.window(for: head, length: 210))
        XCTAssertEqual(window.start, 69.3, accuracy: 1.5)
    }

    func testAThinCurveIsNotTrusted() throws {
        let thin = TrackAnalysis(
            status: TrackAnalysis.statusReady, trackId: "thin0001", duration: 210, bpm: 120,
            beatInterval: 0.5,
            energyCurve: [EnergySample(time: 0, energy: 1), EnergySample(time: 1, energy: 1),
                          EnergySample(time: 2, energy: 1)]
        )
        let window = try XCTUnwrap(AiMixSamples.window(for: thin, length: 210))
        XCTAssertEqual(window.start, 69.3, accuracy: 1.5)
    }

    func testTheHookNeverOpensBeforeTheIntroEnds() throws {
        // A forty-second intro has to be skipped even though the share floor would allow an
        // earlier cut.
        let analysis = TrackAnalysis(
            status: TrackAnalysis.statusReady, trackId: "intro0001", duration: 210, bpm: 120,
            beatInterval: 0.5, introEndTime: 80,
            energyCurve: stride(from: 0.0, through: 210, by: 1).map { EnergySample(time: $0, energy: 1) }
        )
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        XCTAssertGreaterThanOrEqual(window.start, 80)
    }

    func testTheSampleNeverRunsPastTheFinalFrame() throws {
        let analysis = AnalysisFixtures.track(duration: 120, contentEnd: 100)
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 120))
        XCTAssertLessThanOrEqual(window.end, 118.5)
        XCTAssertGreaterThan(window.start, 0)
    }

    func testATrackTooShortForASampleIsPlayedWholeAndMixedAtItsEnd() throws {
        // Under a sample and its tail there is nothing to cut: the window is the track.
        let window = try XCTUnwrap(AiMixSamples.window(for: TrackAnalysis(), length: 40))
        XCTAssertEqual(window.start, 0)
        XCTAssertEqual(window.end, 40, accuracy: 0.001)
    }

    func testAnUnknownLengthHasNoWindow() {
        XCTAssertNil(AiMixSamples.window(for: TrackAnalysis(), length: 0))
        XCTAssertNil(AiMixSamples.window(for: TrackAnalysis(), length: .nan))
    }

    func testTheSampleIsSnappedBackOntoAPhrase() throws {
        // The loudest stretch starts between lines; the cut is pulled back onto the grid before it,
        // never forward past the point the curve vouched for.
        let analysis = AnalysisFixtures.track(duration: 210, energy: { $0 < 90.3 ? 0.2 : 1.0 })
        let window = try XCTUnwrap(AiMixSamples.window(for: analysis, length: 210))
        XCTAssertLessThanOrEqual(window.start, 91.001)
        XCTAssertLessThanOrEqual(91 - window.start, AiMixSamples.snapToleranceSeconds + 0.001)
    }

    func testTheSampleFadeIsEightSeconds() {
        let full = AiMixSampleWindow(start: 30, end: 80)
        XCTAssertEqual(AiMixSamples.fadeSeconds(for: full), 8, accuracy: 0.001)
        // A sample shorter than twenty-four seconds cannot carry eight without eating itself.
        let short = AiMixSampleWindow(start: 0, end: 18)
        XCTAssertEqual(AiMixSamples.fadeSeconds(for: short), 6, accuracy: 0.001)
    }
}
