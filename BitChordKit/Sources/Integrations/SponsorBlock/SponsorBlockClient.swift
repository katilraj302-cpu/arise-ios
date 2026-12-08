import BitChordCore
import Foundation

// Ports data/sponsorblock/SponsorBlock.kt and SponsorBlockStore.kt: the SponsorBlock community
// database, asked for one video at a time and kept for a few hours.

/// One skipped stretch of a video, as the database describes it.
public struct SponsorBlockSegment: Hashable, Sendable {
    /// The database's own category key (`sponsor`, `selfpromo`, `music_offtopic`, …).
    public let category: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(category: String, start: TimeInterval, end: TimeInterval) {
        self.category = category
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { max(0, end - start) }
}

/// The categories the app asks for. Android's defaults are marked `onByDefault`; the rest exist
/// so a future settings screen can offer them without a new build of this file.
public enum SponsorBlockCategory: String, CaseIterable, Sendable {
    case musicOfftopic = "music_offtopic"
    case sponsor
    case selfpromo
    case interaction
    case intro
    case outro
    case preview
    case filler

    /// Android's `Category.defaultKeys`, in the same order.
    public static let defaultSelection: [SponsorBlockCategory] = [.musicOfftopic, .sponsor, .selfpromo, .interaction]

    /// What the API's `categories` parameter takes.
    public var key: String { rawValue }
}

/// Fetches and remembers the segments for a video.
///
/// One request per video per six hours, cached in memory and on disk (``storeURL``): a queue
/// replays the same tracks often, and the API is a volunteer service. A miss is cached too, so a
/// song nobody has submitted for is not re-asked on every replay.
public final class SponsorBlockClient: @unchecked Sendable {
    public static let endpoint = "https://sponsor.ajay.app/api/skipSegments/"

    private struct Entry: Codable {
        var segments: [StoredSegment]
        var fetchedAt: Date
    }

    private struct StoredSegment: Codable {
        var category: String
        var start: Double
        var end: Double
    }

    private let session: URLSession
    private let storeURL: URL?
    private let ttl: TimeInterval
    private let lock = NSLock()
    private var memory: [String: Entry] = [:]
    private var loaded = false

    /// - Parameters:
    ///   - storeURL: where the cache lives. Nil keeps it in memory (tests, previews).
    ///   - ttl: how long an answer is trusted. Six hours matches the store Android keeps.
    public init(session: URLSession = .shared, storeURL: URL? = nil, ttl: TimeInterval = 6 * 60 * 60) {
        self.session = session
        self.storeURL = storeURL
        self.ttl = ttl
    }

    /// The cache Android writes beside its other data files.
    public static func standardStoreURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("sponsorblock.json")
    }

    /// Segments overlapping the video, earliest first. Empty when there are none, when the
    /// database does not know the video, or when the request failed — never throws: a skipped
    /// fetch is not worth interrupting playback for.
    public func segments(for videoID: String, categories: [SponsorBlockCategory] = SponsorBlockCategory.defaultSelection) async -> [SponsorBlockSegment] {
        guard !videoID.isEmpty else { return [] }
        if let cached = cachedSegments(for: videoID) { return cached }
        guard let url = Self.url(videoID: videoID, categories: categories) else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue("Dial/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return [] }
            // 404 is the ordinary "nobody submitted anything for this video".
            guard http.statusCode == 200 else {
                if http.statusCode == 404 { store([], for: videoID) }
                return []
            }
            let segments = Self.parse(data)
            store(segments, for: videoID)
            if !segments.isEmpty {
                TrackLog.d("SponsorBlock", "\(segments.count) segment(s) for \(videoID)")
            }
            return segments
        } catch {
            TrackLog.w("SponsorBlock", "lookup failed for \(videoID)", error: error)
            return []
        }
    }

    /// What is already known, without a request.
    public func cachedSegments(for videoID: String) -> [SponsorBlockSegment]? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
        guard let entry = memory[videoID], Date().timeIntervalSince(entry.fetchedAt) < ttl else { return nil }
        return entry.segments.map { SponsorBlockSegment(category: $0.category, start: $0.start, end: $0.end) }
    }

    /// Forgets one video, or everything when `videoID` is nil.
    public func forget(_ videoID: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
        if let videoID {
            memory[videoID] = nil
        } else {
            memory.removeAll()
        }
        persistLocked()
    }

    // MARK: Internals

    private func store(_ segments: [SponsorBlockSegment], for videoID: String) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
        memory[videoID] = Entry(
            segments: segments.map { StoredSegment(category: $0.category, start: $0.start, end: $0.end) },
            fetchedAt: Date()
        )
        persistLocked()
    }

    private func loadIfNeededLocked() {
        guard !loaded else { return }
        loaded = true
        guard let storeURL, let data = try? Data(contentsOf: storeURL) else { return }
        guard let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        memory = decoded
    }

    private func persistLocked() {
        guard let storeURL else { return }
        guard let data = try? JSONEncoder().encode(memory) else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: .atomic)
    }

    static func url(videoID: String, categories: [SponsorBlockCategory]) -> URL? {
        let list = categories.map { "\"\($0.key)\"" }.joined(separator: ",")
        var components = URLComponents(string: endpoint + videoID)
        components?.queryItems = [
            URLQueryItem(name: "categories", value: "[\(list)]"),
            URLQueryItem(name: "actionTypes", value: "[\"skip\",\"mute\"]"),
        ]
        return components?.url
    }

    /// The API answers with a flat array of segments: `segment` is `[start, end]` in seconds.
    /// Unknown fields are ignored, and a malformed row is dropped rather than failing the rest.
    static func parse(_ data: Data) -> [SponsorBlockSegment] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var segments: [SponsorBlockSegment] = []
        for row in rows {
            guard let category = row["category"] as? String,
                  let range = row["segment"] as? [Double], range.count >= 2 else { continue }
            let start = min(range[0], range[1])
            let end = max(range[0], range[1])
            guard end > start else { continue }
            segments.append(SponsorBlockSegment(category: category, start: start, end: end))
        }
        return segments.sorted { $0.start < $1.start }
    }
}
