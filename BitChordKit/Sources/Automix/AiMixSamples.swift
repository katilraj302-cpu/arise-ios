import Foundation

/// The stretch of one track AI Mix plays: it starts here and the mix-out happens at ``end``.
///
/// AI Mix is the sample-based flavour of Automix (Android Dial 2.0.1's "AI Mix: 50-second samples,
/// mixed like a DJ set"). Instead of playing a song from its first frame and mixing near its
/// natural end, each track opens at its hook — the drop/chorus the analysis points at — and the
/// transition lands roughly one sample later. Times are in the track's own timeline seconds, the
/// same clock the analysis and the planner already use.
public struct AiMixSampleWindow: Sendable, Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }
}

/// Picks each track's ~50-second sample window from its stored analysis.
///
/// The window opens on the best entry the analysis offers (a main or intro drop, snapped to the
/// phrase grid, falling back to the loudest sustained stretch) and runs for ``defaultLengthSeconds``.
/// Nothing here touches PCM; it reads the same stored fields ``TransitionPolicy`` does, so an
/// unanalysed track simply yields nil and the caller keeps its ordinary behaviour.
public enum AiMixSamples {
    /// How long a sample runs. Dial's AI Mix strings name fifty seconds.
    public static let defaultLengthSeconds: Double = 50

    /// Tracks shorter than this are not worth sampling: a 50-second cut plus a mix-out would eat
    /// most of the song.
    public static let minimumTrackSeconds: Double = 80

    /// Keep the sample's end clear of the track's own content end, so the mix has something to land
    /// on rather than starting on the final frame.
    public static let tailClearanceSeconds: Double = 2

    /// The sample window for a track, or nil when the analysis cannot place one (unanalysed, too
    /// short, or no room for a full sample).
    ///
    /// - Parameters:
    ///   - analysis: the track's stored analysis.
    ///   - length: the track's duration in seconds, when the caller knows it (the decoder's figure);
    ///     the analysis' own duration is used as a fallback.
    ///   - sampleLength: the window length, exposed for tests.
    public static func window(
        for analysis: TrackAnalysis,
        length: Double,
        sampleLength: Double = defaultLengthSeconds
    ) -> AiMixSampleWindow? {
        // Deliberately not ``isUsable``: that also demands a tempo, and a track the beat tracker
        // could not put on a grid still has a hook worth opening on. Only "ready" is required, so
        // an analysis that never landed keeps the caller on its ordinary behaviour.
        guard analysis.status == TrackAnalysis.statusReady else { return nil }
        let measured = length.isFinite && length > 0 ? length : nil
        let analysed = analysis.duration.isFinite && analysis.duration > 0 ? analysis.duration : nil
        // The shorter of the two: the decoder's figure is authoritative but may be missing, and the
        // analysis's own duration may predate a trim.
        let trackLength = [measured, analysed].compactMap { $0 }.min() ?? 0
        guard trackLength >= minimumTrackSeconds else { return nil }

        let contentEnd: Double = {
            if analysis.contentEndTime > 0, analysis.contentEndTime <= trackLength { return analysis.contentEndTime }
            return trackLength
        }()
        let latestStart = contentEnd - sampleLength - tailClearanceSeconds
        guard latestStart > 0 else { return nil }
        let earliestStart = max(0, TransitionPolicy.audibleStart(of: analysis))
        guard latestStart > earliestStart else { return nil }

        let hook = preferredHookStart(analysis, earliest: earliestStart, latest: latestStart, sampleLength: sampleLength)
        // A head-only pass has no energy curve: without a tagged drop the only place left is the
        // latest legal start, which for a full-length song is its closing stretch. Better to wait for
        // the whole-track pass than to open a listener there.
        if hook == nil, analysis.energyCurve.isEmpty { return nil }
        let snapped = snap(hook ?? latestStart, analysis: analysis, earliest: earliestStart, latest: latestStart)
        return AiMixSampleWindow(start: snapped, end: snapped + sampleLength)
    }

    /// How far into an unmeasured track the provisional sample opens: past the intro, where most
    /// songs have arrived at the body, without guessing at a hook the analysis does not have.
    static let provisionalStartFraction: Double = 0.15
    /// Floor for the same, so a short track does not open in its first bar.
    static let provisionalMinimumStartSeconds: Double = 8

    /// A sample window for a track the analysis cannot place yet.
    ///
    /// ``window(for:length:)`` needs a measured hook, and on a streamed track that measurement can
    /// lag the playback by minutes or never land at all — the whole-file pass waits for a complete
    /// cached copy. With nothing but that, switching AI Mix on did nothing a listener could hear,
    /// which is exactly the complaint it earned. This gives the feature a promise it can keep
    /// immediately: skip the opening and play one fifty-second sample, then mix out. The measured
    /// window replaces it the moment it exists, and a track that really cannot be measured still
    /// behaves like AI Mix rather than like a plain player.
    public static func provisionalWindow(
        length: Double,
        sampleLength: Double = defaultLengthSeconds
    ) -> AiMixSampleWindow? {
        guard length.isFinite, length >= minimumTrackSeconds else { return nil }
        let latestStart = length - sampleLength - tailClearanceSeconds
        guard latestStart > 0 else { return nil }
        let opening = max(provisionalMinimumStartSeconds, length * provisionalStartFraction)
        let start = min(opening, latestStart)
        guard start > 0 else { return nil }
        return AiMixSampleWindow(start: start, end: start + sampleLength)
    }

    // MARK: - Hook selection

    /// The earliest analyzed entry point that fits a full sample, else the loudest sustained window,
    /// else the latest possible start. Main drops (a chorus arriving) beat intro drops, which beat a
    /// bare phrase line: the listener wants the hook, not the first moment the file makes sound.
    private static func preferredHookStart(_ analysis: TrackAnalysis, earliest: Double, latest: Double, sampleLength: Double) -> Double? {
        let candidates = analysis.mixInCandidates
            .filter { $0.time.isFinite && $0.time >= earliest && $0.time <= latest }
        let mainDrops = candidates.filter { $0.type == "main_drop" }.map(\.time).sorted()
        if let first = mainDrops.first { return first }
        let introDrops = candidates.filter { $0.type == "intro_drop" }.map(\.time).sorted()
        if let first = introDrops.first { return first }
        return loudestWindowStart(analysis, window: sampleLength, earliest: earliest, latest: latest)
    }

    /// The start of the loudest ``window``-second stretch, the chorus when no drop was tagged.
    private static func loudestWindowStart(_ analysis: TrackAnalysis, window: Double, earliest: Double, latest: Double) -> Double? {
        let curve = analysis.energyCurve.filter { $0.time.isFinite && $0.energy.isFinite && $0.energy >= 0 }
        guard curve.count >= 2 else { return nil }
        var bestStart: Double?
        var bestMean = -Double.infinity
        for point in curve {
            let start = point.time
            if start < earliest || start > latest { continue }
            let end = start + window
            var sum = 0.0
            var count = 0
            for other in curve {
                if other.time < start { continue }
                if other.time > end { break }
                sum += other.energy
                count += 1
            }
            guard count > 0 else { continue }
            let mean = sum / Double(count)
            if mean > bestMean {
                bestMean = mean
                bestStart = start
            }
        }
        return bestStart
    }

    // MARK: - Grid snapping

    /// Nudges a time onto the phrase grid, the downbeat grid, then the beat grid, pinned inside the
    /// permitted start range.
    private static func snap(_ time: Double, analysis: TrackAnalysis, earliest: Double, latest: Double) -> Double {
        func pin(_ value: Double) -> Double { automixClamp(value, earliest, latest) }
        let beat = beatSeconds(analysis)
        let bar = beat * 4

        if let phrase = TransitionPolicy.nearestValue(analysis.phraseBoundaries, target: time, tolerance: bar / 2) {
            return pin(phrase)
        }
        if let downbeat = TransitionPolicy.nearestValue(analysis.downbeats, target: time, tolerance: beat / 2) {
            return pin(downbeat)
        }
        if beat > 0 {
            let firstBeat = analysis.firstBeat.isFinite && analysis.firstBeat >= 0 ? analysis.firstBeat : 0
            let steps = ((time - firstBeat) / beat).rounded()
            let snapped = firstBeat + steps * beat
            if snapped.isFinite { return pin(snapped) }
        }
        return pin(time)
    }

    private static func beatSeconds(_ analysis: TrackAnalysis) -> Double {
        let interval = analysis.beatInterval
        if interval.isFinite && interval > 0 { return interval }
        if analysis.bpm > 0 { return 60 / analysis.bpm }
        return 0.5
    }
}
