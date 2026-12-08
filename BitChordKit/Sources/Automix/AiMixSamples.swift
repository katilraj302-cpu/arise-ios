import Foundation

/// The stretch of one track AI Mix plays: it starts here and the mix-out happens at ``end``.
///
/// AI Mix is the sample-based flavour of Automix: instead of playing a song from its first frame
/// and mixing near its natural end, each track opens on its hook — the loudest fifty seconds the
/// analysis can find — and the transition lands when that sample runs out. Times are in the
/// track's own timeline seconds, the same clock the planner already uses.
public struct AiMixSampleWindow: Sendable, Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }
}

/// Picks each track's fifty-second sample window.
///
/// This is the Android app's own rule, ported rather than reinvented: the window opens on the
/// start of the **loudest fifty-second stretch** the energy curve offers — the chorus, in practice
/// — inside a band that begins at ``earliestShare`` of the track (and never before the intro ends)
/// and ends where a full sample plus a little tail still fits. The chosen start is then nudged back
/// onto a phrase boundary so the cut lands musically.
///
/// Nothing here needs a tagged drop: the curve is enough, which matters because it is the one field
/// the cheap pass already produces. A track with no usable curve still gets the promise — it opens
/// ``fallbackShare`` of the way in, the same third the Android app falls back to.
public enum AiMixSamples {
    /// How long a sample runs.
    public static let defaultLengthSeconds: Double = 50

    /// The sample never reaches the track's final frame: a short tail keeps the mix-out off the
    /// very end, where the decoder's last samples are unreliable anyway.
    public static let tailClearanceSeconds: Double = 1.5

    /// No sample may open before this share of the track, whatever the curve says: the opening is
    /// intro and pickup, not the part a listener wants.
    public static let earliestShare: Double = 0.15

    /// Where an unmeasured track opens: a third in, past the intro and into the body.
    public static let fallbackShare: Double = 0.33

    /// How far back from the loudest start a phrase boundary may pull it.
    public static let snapToleranceSeconds: Double = 8

    /// A curve thinner than this cannot say where the loud part is, and the search would just be
    /// reading noise.
    public static let minimumCurvePoints = 8

    /// The crossfade a sample mix runs: eight seconds, shortened for a sample too short to carry
    /// one. The fade is a slice of the outgoing sample, so a third of it is the ceiling.
    public static func fadeSeconds(for window: AiMixSampleWindow) -> Double {
        min(max(min(8, window.duration / 3), 1), 8)
    }

    /// The sample window for a track, or nil only when its length is unknown.
    ///
    /// - Parameters:
    ///   - analysis: the track's stored analysis; anything not ready reads as unmeasured.
    ///   - length: the track's duration in seconds, when the caller knows it (the decoder's
    ///     figure); the analysis' own duration is used as a fallback.
    ///   - sampleLength: the window length, exposed for tests.
    public static func window(
        for analysis: TrackAnalysis,
        length: Double,
        sampleLength: Double = defaultLengthSeconds
    ) -> AiMixSampleWindow? {
        let measured = length.isFinite && length > 0 ? length : nil
        let analysed = analysis.duration.isFinite && analysis.duration > 0 ? analysis.duration : nil
        // The shorter of the two: the decoder's figure is authoritative but may be missing, and the
        // analysis's own duration may predate a trim.
        let trackLength = [measured, analysed].compactMap { $0 }.min() ?? 0
        guard trackLength > 0 else { return nil }

        let latestStart = trackLength - sampleLength - tailClearanceSeconds
        // Too short to hold a sample and a tail: play the whole thing and mix at its end, exactly
        // what the Android app does with a duration it cannot fit a sample into.
        guard latestStart > 0 else {
            return AiMixSampleWindow(start: 0, end: min(sampleLength, trackLength))
        }

        let fallback = min(max(trackLength * fallbackShare, 0), latestStart)
        guard analysis.status == TrackAnalysis.statusReady,
              analysis.energyCurve.count >= minimumCurvePoints else {
            return window(start: fallback, sampleLength: sampleLength, trackLength: trackLength)
        }

        // The band a hook may live in. `introEndTime` is where the song stops being an intro;
        // the share is a floor for tracks that never declare one.
        var earliest = max(analysis.introEndTime, trackLength * earliestShare)
        if !earliest.isFinite || earliest < 0 { earliest = 0 }
        if earliest > latestStart { earliest = latestStart }

        let loudest = loudestStart(analysis, earliest: earliest, latest: latestStart, window: sampleLength)
        let chosen = loudest ?? fallback
        let snapped = snapBack(chosen, analysis: analysis, earliest: earliest, latest: latestStart)
        return window(start: snapped, sampleLength: sampleLength, trackLength: trackLength)
    }

    private static func window(start: Double, sampleLength: Double, trackLength: Double) -> AiMixSampleWindow {
        let clamped = min(max(start, 0), trackLength)
        let end = min(clamped + sampleLength, trackLength - tailClearanceSeconds)
        return AiMixSampleWindow(start: clamped, end: max(end, clamped))
    }

    // MARK: - Hook selection

    /// The start of the loudest ``window``-second stretch between ``earliest`` and ``latest``:
    /// the chorus, for any song that has one.
    private static func loudestStart(
        _ analysis: TrackAnalysis,
        earliest: Double,
        latest: Double,
        window: Double
    ) -> Double? {
        let curve = analysis.energyCurve.filter { $0.time.isFinite && $0.energy.isFinite && $0.energy >= 0 }
        guard curve.count >= minimumCurvePoints else { return nil }
        var bestStart: Double?
        var bestMean = -Double.infinity
        for point in curve {
            let start = point.time
            if start < earliest || start > latest { continue }
            let end = start + window
            var sum = 0.0
            var count = 0
            for other in curve where other.time >= start && other.time < end {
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

    /// Pulls a time back onto the phrase line, then the downbeat line, within
    /// ``snapToleranceSeconds``. Backwards only: snapping forward would leave part of the sample
    /// the curve never vouched for.
    private static func snapBack(_ time: Double, analysis: TrackAnalysis, earliest: Double, latest: Double) -> Double {
        func pin(_ value: Double) -> Double { automixClamp(value, earliest, latest) }
        if let phrase = lastBoundary(analysis.phraseBoundaries, atOrBefore: time) {
            return pin(phrase)
        }
        if let downbeat = lastBoundary(analysis.downbeats, atOrBefore: time) {
            return pin(downbeat)
        }
        return pin(time)
    }

    /// The last value at or before ``time`` that is close enough to matter, or nil.
    private static func lastBoundary(_ values: [Double], atOrBefore time: Double) -> Double? {
        var best: Double?
        for value in values {
            guard value.isFinite, value <= time, time - value <= snapToleranceSeconds else { continue }
            if value > (best ?? -Double.infinity) { best = value }
        }
        return best
    }
}
