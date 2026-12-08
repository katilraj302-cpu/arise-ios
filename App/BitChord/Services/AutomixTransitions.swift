import Automix
import BitChordCore
import Foundation
import Observation
import Playback
import Sources

// Ports the Automix half of playback/CrossfadeController.kt (`considerSmartTransition`,
// `requestAnalysisAround`, `publishAnalysisState`) and PlaybackService.kt's analyzer wiring: the
// engine asks for a transition every idle tick, this answers with Automix's plan as the engine's
// plain-data TransitionSpec, and asks the analyzer for both sides of the pair as it goes.

/// What the planner reads from the analyzer. ``TrackAnalyzer`` in the app; recorded analyses in
/// tests.
@MainActor
protocol AutomixAnalysisProviding: AnyObject {
    func analysis(for trackId: String) -> TrackAnalysis
    func state(of trackId: String) -> AutomixAnalysisState
    func request(trackId: String, uri: URL, durationSeconds: Double)
}

extension TrackAnalyzer: AutomixAnalysisProviding {}

/// Where the current Automix pair stands, for stats for nerds and the scrubber.
struct AutomixPairStatus: Hashable {
    var currentId: String
    var nextId: String
    var current: AutomixAnalysisState
    var next: AutomixAnalysisState
    /// The planner's last verdict ("before-smart-duration", "smart-analysis-fallback", …).
    var reason: String
    var style: TransitionStyle
    var isRealMix: Bool
}

/// Automix's planner behind Playback's ``TransitionPlanning``.
///
/// Before analysis lands, or when the evidence supports nothing better, the planner answers with
/// the plain equal-power fade of the fallback length — the crossfade stays the floor. A pair
/// involving a video row never reaches here (the engine keeps those to the plain crossfade).
@MainActor
@Observable
final class AutomixTransitionPlanner: TransitionPlanning {
    /// The analyzer, created on first use: its model sessions are only worth loading once Automix
    /// is actually asked for a transition.
    @ObservationIgnored private let makeAnalyzer: @MainActor () -> AutomixAnalysisProviding
    @ObservationIgnored private var analyzerStorage: AutomixAnalysisProviding?
    /// True while nothing should be measured (a Listen Together party, Automix off).
    @ObservationIgnored private let isStopped: @MainActor () -> Bool
    /// Whether AI Mix's sample windows are in force (Automix on and the listener left AI Mix on).
    @ObservationIgnored private let aiMixSamplesEnabled: @MainActor () -> Bool

    /// The pair the engine last asked about, published only when it changes.
    private(set) var pairStatus: AutomixPairStatus?
    @ObservationIgnored private var lastVerdict = ""

    init(
        isStopped: @escaping @MainActor () -> Bool = { false },
        aiMixSamplesEnabled: @escaping @MainActor () -> Bool = { false },
        analyzer: @escaping @MainActor () -> AutomixAnalysisProviding
    ) {
        self.isStopped = isStopped
        self.aiMixSamplesEnabled = aiMixSamplesEnabled
        makeAnalyzer = analyzer
    }

    var analyzer: AutomixAnalysisProviding {
        if let analyzerStorage { return analyzerStorage }
        let made = makeAnalyzer()
        analyzerStorage = made
        return made
    }

    /// Whether the analyzer has been created (tests; the app releases nothing before that).
    var hasAnalyzer: Bool { analyzerStorage != nil }

    /// Where AI Mix should open a track: its hook sample's start, or nil when AI Mix is off, a party
    /// owns playback, or the analysis cannot place a window.
    ///
    /// Read by ``PlayerController`` when a fresh track is loaded so the song opens on its best part
    /// rather than its first frame. Cheap when AI Mix is off — it answers nil before the analyzer is
    /// ever created.
    func aiMixSampleStart(for videoId: String, length: Double) -> Double? {
        guard !isStopped(), aiMixSamplesEnabled() else { return nil }
        return AiMixSamples.window(for: analyzer.analysis(for: videoId), length: length)?.start
    }

    /// The whole sample the playing track is using, for the scrubber. Android clips the item to
    /// this window, so its bar runs 0 → 50 s; the iOS player keeps the full file open, so the view
    /// maps the bar onto this range instead.
    func aiMixSampleWindow(for videoId: String, length: Double) -> AiMixSampleWindow? {
        guard !isStopped(), aiMixSamplesEnabled() else { return nil }
        return AiMixSamples.window(for: analyzer.analysis(for: videoId), length: length)
    }

    /// Asks the analyzer for the track being played, so AI Mix can place its hook even when nothing
    /// follows it yet.
    ///
    /// Without this the analysis only ever started as part of planning a *pair*: a song played on
    /// its own (or the first song of a queue) was never measured, so AI Mix had no window to move
    /// to and the listener saw nothing happen. Cheap once analysed: ``TrackAnalyzer`` answers from
    /// its store before the network.
    func prepareAiMix(for song: Song, length: Double) {
        guard !isStopped(), aiMixSamplesEnabled(), length > 0 else { return }
        let analysis = analyzer.analysis(for: song.videoId)
        if analysis.status == TrackAnalysis.statusReady,
           AiMixSamples.window(for: analysis, length: length) != nil {
            return
        }
        analyzer.request(
            trackId: song.videoId,
            uri: Self.analysisURI(for: song),
            durationSeconds: length
        )
    }

    /// Where AI Mix should move the playhead to right now, or nil when it should stay put.
    ///
    /// This is the "AI Mix did something" moment the listener expects the instant they switch it on:
    /// a song already playing jumps to its hook once the analysis can place it, provided there is a
    /// real stretch of the sample left to hear. Independent of the queue — a single song gets it too.
    func aiMixJump(for song: Song, length: Double, position: Double) -> AiMixSampleWindow? {
        guard !isStopped(), aiMixSamplesEnabled() else { return nil }
        guard let window = AiMixSamples.window(for: analyzer.analysis(for: song.videoId), length: length) else { return nil }
        guard position.isFinite, position + 3 < window.start else { return nil }
        // Enough of the sample left to be worth the jump, so a track already past its hook is left
        // alone rather than yanked backwards near its mix-out.
        guard window.end - position >= 12 else { return nil }
        return window
    }

    /// Announced once per track, the first time AI Mix can place a window for the outgoing side.
    ///
    /// A track that started before its analysis landed opened on its first frame; the controller
    /// listens here so it can move the listener onto the hook instead.
    @ObservationIgnored var onSampleWindow: (@MainActor (String, AiMixSampleWindow) -> Void)?
    @ObservationIgnored private var announcedWindowKey: String?

    // MARK: TransitionPlanning

    func transitionSpec(for context: TransitionContext) -> TransitionSpec? {
        guard let outgoing = context.outgoing.song, let incoming = context.incoming.song else {
            return Self.fallbackSpec(context)
        }
        let analyzer = self.analyzer
        let incomingDuration = context.incomingDuration ?? Self.catalogueSeconds(incoming)
        if !isStopped() {
            // Every tick: a no-op once analysed or in flight, and how a track that finishes
            // caching mid-song gets picked up.
            analyzer.request(trackId: outgoing.videoId, uri: Self.analysisURI(for: outgoing), durationSeconds: context.duration)
            analyzer.request(trackId: incoming.videoId, uri: Self.analysisURI(for: incoming), durationSeconds: incomingDuration ?? 0)
        }
        let current = analyzer.analysis(for: outgoing.videoId)
        let next = analyzer.analysis(for: incoming.videoId)

        // AI Mix: open each track on its ~50-second hook sample and mix at the outgoing sample's
        // end, cueing the incoming track at its own sample start. Falls back to the ordinary plan
        // once the outgoing sample has run out, or when the outgoing side has no window.
        var sampleWindows: (outgoing: AiMixSampleWindow, incoming: AiMixSampleWindow?)?
        if aiMixSamplesEnabled(),
           let outWindow = AiMixSamples.window(for: current, length: context.duration),
           context.position < outWindow.end - Self.sampleFallbackLeadSeconds {
            // The outgoing window is what the promise rests on: it decides where the sample ends and
            // the mix-out lands. The incoming side only refines the entry cue, and waiting for its
            // analysis to land delayed — or with a single-row queue, cancelled — the whole feature.
            sampleWindows = (outWindow, AiMixSamples.window(for: next, length: incomingDuration ?? 0))
        }
        if let windows = sampleWindows {
            let key = "\(outgoing.videoId)#\(Int(windows.outgoing.start.rounded()))"
            if key != announcedWindowKey {
                announcedWindowKey = key
                onSampleWindow?(outgoing.videoId, windows.outgoing)
            }
        } else if announcedWindowKey?.hasPrefix("\(outgoing.videoId)#") == true {
            // Forgotten once the window is spent, so a replay announces it again.
            announcedWindowKey = nil
        }

        // With a sample window the outgoing track is treated as ending where the sample does, so the
        // planner places the mix-out there rather than near the song's real end.
        let planLength = sampleWindows?.outgoing.end ?? context.duration
        // Dial's fade for a sample: eight seconds, or a third of a sample too short to carry one.
        // Outside AI Mix the listener's own crossfade length still applies.
        let planFade = sampleWindows.map { AiMixSamples.fadeSeconds(for: $0.outgoing) } ?? context.fallbackOverlap
        let plan = TransitionPlanner.plan(
            analysis: current,
            nextAnalysis: next,
            currentTrack: Self.info(outgoing, durationSeconds: planLength),
            nextTrack: Self.info(incoming, durationSeconds: incomingDuration ?? 0),
            currentTime: context.position,
            duration: planLength,
            fadeSeconds: planFade,
            mode: .smart
        )
        let currentState = analyzer.state(of: outgoing.videoId)
        let nextState = analyzer.state(of: incoming.videoId)
        publish(AutomixPairStatus(
            currentId: outgoing.videoId, nextId: incoming.videoId, current: currentState, next: nextState,
            reason: plan.reason, style: plan.transitionStyle, isRealMix: plan.isRealMix
        ))
        log(plan, from: outgoing.videoId, to: incoming.videoId, current: current, next: next)
        guard var spec = Self.spec(for: plan, currentState: currentState, nextState: nextState) else { return nil }
        if let windows = sampleWindows {
            // The sample's end is the mix-out point, whatever interior anchor the planner found: a
            // 50-second sample is the promise. Keep the planner's overlap length and move the window
            // so it lands there, then enter on the incoming hook without a tempo stretch.
            let end = windows.outgoing.end
            let overlap = min(max(spec.overlap, 2), max(2, end - 1))
            spec.startTime = max(0, end - overlap)
            spec.overlap = overlap
            if let incoming = windows.incoming {
                spec.incomingCueTime = Self.incomingCue(incoming, analysis: next)
                spec.incomingRate = 1
            }
        }
        return spec
    }

    /// Where the incoming deck starts inside its own sample.
    ///
    /// Dial cues the next track a little way in — on the first downbeat the analysis knows — so the
    /// blend lands on a beat and the incoming bar opens at `0:03 / -0:46` rather than at `0:00`,
    /// exactly as the demo does. The window itself is untouched: it is still the sample that
    /// track's own clock counts against when it becomes the one playing.
    static func incomingCue(_ window: AiMixSampleWindow, analysis: TrackAnalysis) -> Double {
        let ceiling = min(window.start + 4, window.end - 2)
        var earliest: Double?
        for beat in analysis.downbeats where beat.isFinite && beat >= window.start + 0.2 && beat <= ceiling {
            if earliest == nil || beat < earliest! { earliest = beat }
        }
        return earliest ?? window.start
    }

    /// The engine's spec for an Automix plan, or nil for "no transition here" (blocked: a speech or
    /// live track, too short to mix).
    ///
    /// The scrubber marker waits for the outgoing track's whole-track pass (a head-only result has
    /// no mix-out anchors, so the window would slide once it lands) but only for the incoming
    /// track's head — its tempo and cue are exactly what a head pass measures.
    static func spec(for plan: TransitionPlan, currentState: AutomixAnalysisState, nextState: AutomixAnalysisState) -> TransitionSpec? {
        guard !plan.blocked, plan.fadeSeconds > 0 else { return nil }
        let markable = plan.markerVisible && currentState == .analysed && (nextState == .analysed || nextState == .refining)
        return TransitionSpec(
            startTime: plan.transitionStart,
            overlap: plan.fadeSeconds,
            incomingCueTime: plan.incomingCueTime,
            incomingRate: plan.incomingPlaybackRate,
            outgoingGain: .equalPowerFall,
            incomingGain: .equalPowerRise,
            filters: .ride(TransitionFilterRide(
                style: rideStyle(plan.transitionStyle),
                bassSwap: plan.bassSwap,
                bassSwapFraction: plan.bassSwapFraction,
                filterSweep: plan.filterSweep,
                vocalOverlap: plan.vocalOverlap
            )),
            markerVisible: markable
        )
    }

    static func rideStyle(_ style: TransitionStyle) -> TransitionFilterRide.Style {
        switch style {
        case .equalPower: return .equalPower
        case .gapless: return .gapless
        case .djBlend: return .djBlend
        case .djFilter: return .djFilter
        }
    }

    /// AI Mix's fallback lead: once the outgoing sample's end is this close, the window is spent and
    /// the ordinary Automix plan takes over.
    private static let sampleFallbackLeadSeconds: Double = 1.5

    /// A row without a song (never the case for queue items): the plain fade.
    private static func fallbackSpec(_ context: TransitionContext) -> TransitionSpec? {
        let fade = min(context.fallbackOverlap, context.duration / 3)
        return fade > 0 ? .crossfade(endingAt: context.duration, overlap: fade) : nil
    }

    // MARK: Identity

    /// The URI the analyzer reads a row by: a device file as itself; a source-backed row as a
    /// `bitchord://source?…` URI carrying what the catalogue match needs (the analyzer resolves it
    /// to YouTube's copy, since analysis always reads YouTube's own rendition); anything else as
    /// YouTube's watch URI.
    static func analysisURI(for song: Song) -> URL {
        if let local = PlaybackSourceFactory.localFileURL(of: song) { return local }
        if SourceRegistry.parseTrackKey(song.videoId) != nil {
            var components = URLComponents()
            components.scheme = "bitchord"
            components.host = "source"
            components.queryItems = [
                URLQueryItem(name: "id", value: song.videoId),
                URLQueryItem(name: "title", value: song.title),
                URLQueryItem(name: "artist", value: song.artist),
                URLQueryItem(name: "d", value: song.durationMillis > 0 ? String(song.durationMillis / 1_000) : nil),
            ]
            if let url = components.url { return url }
        }
        return URL(string: "bitchord://watch?v=\(song.videoId)")!
    }

    static func info(_ song: Song, durationSeconds: Double) -> TransitionTrackInfo {
        let ms = durationSeconds > 0 ? Int64(durationSeconds * 1_000) : Int64(song.durationMillis)
        return TransitionTrackInfo(id: song.videoId, durationMs: ms, title: song.title, artist: song.artist,
                                   album: song.albumName ?? "", albumId: song.albumId ?? "")
    }

    static func catalogueSeconds(_ song: Song) -> Double? {
        song.durationMillis > 0 ? Double(song.durationMillis) / 1_000 : nil
    }

    // MARK: Publishing

    private func publish(_ status: AutomixPairStatus) {
        if pairStatus != status { pairStatus = status }
    }

    /// One line per distinct verdict rather than one per tick (as Android logged it).
    private func log(_ plan: TransitionPlan, from: String, to: String, current: TrackAnalysis, next: TrackAnalysis) {
        let verdict = "\(plan.reason)|\(plan.transitionStyle.rawValue)|fade=\(plan.fadeMs)|cue=\(plan.incomingCueTime)"
            + "|rate=\(plan.incomingPlaybackRate)|blocked=\(plan.blocked)|policy=\(plan.policyReasons.joined(separator: ","))"
        guard verdict != lastVerdict else { return }
        lastVerdict = verdict
        DebugLog.d("Automix", "plan \(from)->\(to): \(verdict) bpm=\(current.bpm)/\(next.bpm) conf=\(current.beatConfidence)/\(next.beatConfidence)")
    }
}

/// A source-backed row's YouTube twin, so its analysis reads YouTube's copy (Android's
/// `TrackAnalyzer.youtubeVideoIdFor`, over the same search and matcher AutoPlay's seed uses).
struct AutomixYouTubeMatcher: AutomixCatalogMatcher {
    let search: @Sendable (String) async throws -> [Song]

    func youTubeVideoId(forSourceURI sourceURI: URL) async -> String? {
        let items = URLComponents(url: sourceURI, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let title = value("title"), !title.isEmpty else { return nil }
        let artist = value("artist") ?? ""
        let seconds = value("d").flatMap(Int.init)
        let song = Song(videoId: value("id") ?? "", title: title, artist: artist,
                        durationText: seconds.map { DurationText.format(seconds: $0) })
        let candidates = (try? await search("\(title) \(artist)")) ?? []
        return TrackMatcher.best(candidates, TrackMatcher.targetOf(song))?.videoId
    }
}

extension AutomixAnalysisBudget {
    /// The listener's Automix performance setting as the analyzer's CPU budget.
    init(_ mode: AutomixPerformanceMode) {
        switch mode {
        case .efficient: self = .efficient
        case .balanced: self = .balanced
        case .performance: self = .performance
        }
    }
}
