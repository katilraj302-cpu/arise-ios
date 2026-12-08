import BitChordCore
import Foundation
import Integrations

// Ports playback/SponsorBlockSkipper.kt: watches the position of the track that is playing and
// jumps over the stretches the SponsorBlock database has marked.

/// Skips sponsor reads, self-promotion, interaction asks and off-topic music on catalogue tracks.
///
/// Segment lookups are one per track and cached by ``SponsorBlockClient``; the check itself runs on
/// the player's existing progress tick, so nothing here polls. A seek it performs itself is ignored
/// for a moment afterwards, the way Android's `ownSeekUntil` does, so the jump it just made does not
/// look like a listener seeking back into the segment.
@MainActor
final class SponsorBlockObserver: PlaybackEventObserver {
    private let settings: AppSettings
    private let client: SponsorBlockClient
    private let seek: (TimeInterval) -> Void

    private var videoID: String?
    private var segments: [SponsorBlockSegment] = []
    private var skipped: Set<Double> = []
    private var load: Task<Void, Never>?
    /// Wall clock until which progress callbacks are the app's own seek landing, not a listener.
    private var ignoreUntil: Date = .distantPast

    init(settings: AppSettings, client: SponsorBlockClient, seek: @escaping (TimeInterval) -> Void) {
        self.settings = settings
        self.client = client
        self.seek = seek
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        reset()
        guard settings.sponsorBlockEnabled, song.localUri == nil, YouTubeVideoIdShape.isValid(song.videoId) else { return }
        videoID = song.videoId
        // A cached answer is used at once, so a replay of a known track skips from the first tick.
        segments = client.cachedSegments(for: song.videoId) ?? []
        load = Task { [weak self] in
            guard let self else { return }
            let fetched = await self.client.segments(for: song.videoId)
            guard !Task.isCancelled, self.videoID == song.videoId else { return }
            self.segments = fetched
        }
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard isPlaying, settings.sponsorBlockEnabled, videoID == song.videoId, !segments.isEmpty else { return }
        guard Date() >= ignoreUntil else { return }
        let position = Double(positionMs) / 1000
        // A segment already jumped is not jumped again when the player reports the old position
        // for a tick; once past its end the guard no longer matters.
        for segment in segments where !skipped.contains(segment.start) {
            guard position >= segment.start, position < segment.end else { continue }
            // Within a second and a half of the end, jumping is longer than the stretch left.
            guard segment.end - position > 1.5 else { continue }
            skipped.insert(segment.start)
            ignoreUntil = Date().addingTimeInterval(1.5)
            TrackLog.d("SponsorBlock", "skipping \(segment.category) \(Int(segment.end - position))s at \(Int(position))s of \(song.videoId)")
            seek(segment.end)
            return
        }
    }

    func playbackDidStop() {
        reset()
    }

    private func reset() {
        load?.cancel()
        load = nil
        videoID = nil
        segments = []
        skipped = []
        ignoreUntil = .distantPast
    }
}
