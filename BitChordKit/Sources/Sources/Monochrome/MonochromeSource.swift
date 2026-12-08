import Foundation
import BitChordCore

// Ports data/sources/MonochromeSource.kt: a search, and a track URL that is itself a FLAC file.

/// Monochrome: a public FLAC catalogue with no account, ranked above JioSaavn and below the user's
/// own servers. Its rows are lossless by definition, so a lossless request can stop here.
public final class MonochromeSource: MusicSource, @unchecked Sendable {
    public let config: SourceConfig?
    private let sourceConfig: SourceConfig
    private let service: MonochromeService

    public var configId: String { sourceConfig.id }
    public var kind: SourceKind { .monochrome }
    public var displayName: String { sourceConfig.label.nonBlank ?? SourceKind.monochrome.label }

    public init(config: SourceConfig, service: MonochromeService) {
        self.config = config
        sourceConfig = config
        self.service = service
    }

    /// Nothing to authenticate: the catalogue answers anyone, which is what its row promises.
    public func health() async -> SourceHealth { .ok() }

    public func search(_ query: String, limit: Int, waitForAll: Bool, tier: StreamRequest.Tier?) async throws -> [Song] {
        SourcesLog.d("▶ Monochrome search query=\"\(query)\" limit=\(limit)")
        let results = await service.search(query, limit: limit)
        try Task.checkCancellation()
        if !results.isEmpty {
            let preview = results.prefix(5).map { "'\($0.title)' by '\($0.artist)' id=\($0.id)" }.joined(separator: "; ")
            SourcesLog.d("  ✓ Monochrome returned \(results.count) tracks: \(preview)")
        }
        return results.prefix(max(limit, 0)).map { track in
            Song(
                videoId: SourceRegistry.trackKey(configId: configId, trackId: track.id),
                title: track.title,
                artist: track.artist,
                thumbnailUrl: track.artwork,
                durationText: track.durationSeconds.map(TrackMatcher.durationText),
                sourceQuality: .lossless,
                isExplicit: track.isExplicit
            )
        }
    }

    public func stream(trackId: String, tier: StreamRequest.Tier) async throws -> ResolvedStream? {
        SourcesLog.d("▶ Monochrome stream trackId=\(trackId) request=\(tier)")
        guard let url = service.streamURL(for: trackId) else {
            SourcesLog.w("  ✗ Monochrome is resting or has no URL for \(trackId)")
            return nil
        }
        // The endpoint serves the whole file, so no manifest, no expiry and nothing to upgrade to:
        // this is the lossless copy.
        return ResolvedStream(
            url: url,
            origin: .monochrome,
            mimeType: "audio/flac",
            format: StreamFormat(codec: "flac"),
            headers: MonochromeService.streamHeaders,
            sourceConfigId: configId
        )
    }
}
