import BitChordCore
import Foundation

// Ports data/sources/MonochromeSource.kt and MonochromeParsing.kt.

/// One row of Monochrome's public catalogue.
public struct MonochromeTrack: Hashable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    /// Seconds, when the API states it.
    public var durationSeconds: Int?
    public var artwork: String?
    public var isExplicit: Bool
}

/// Monochrome's two endpoints, and the back-off that keeps a volunteer server from being hammered.
///
/// Search is a plain JSON GET. A stream is the track's own endpoint, which answers with the whole
/// FLAC file: there is no manifest and no range negotiation, so the URL goes straight to the player.
/// When the server asks for a rest (429 or 403), `restUntil` keeps every call off it for a minute.
public final class MonochromeService: @unchecked Sendable {
    public static let searchEndpoint = "https://tracks.monochrome.st/search/tracks"
    public static let trackEndpoint = "https://tracks.monochrome.st/track/"

    private let session: URLSession
    private let lock = NSLock()
    private var restUntil: Date = .distantPast

    public init(session: URLSession) {
        self.session = session
    }

    /// True while the server has asked to be left alone.
    public var isResting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return Date() < restUntil
    }

    /// Up to `limit` tracks (the API tops out at 25). A failed or empty search is an empty list.
    public func search(_ query: String, limit: Int = 25) async -> [MonochromeTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isResting else { return [] }
        var components = URLComponents(string: Self.searchEndpoint)
        components?.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 25))),
        ]
        guard let url = components?.url else { return [] }
        do {
            let (data, response) = try await session.data(for: request(url))
            try note(response)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return Self.parseSearch(data)
        } catch {
            SourcesLog.w("Monochrome search failed", error: error)
            return []
        }
    }

    /// The URL the player opens: the track endpoint itself, which serves the FLAC bytes.
    public func streamURL(for trackID: String) -> URL? {
        guard !trackID.isEmpty, !isResting else { return nil }
        return URL(string: Self.trackEndpoint + trackID)
    }

    /// The headers the server expects. Android sends a browser's, and the endpoint has been known to
    /// answer 403 to a bare URLSession one.
    public static let streamHeaders = ["User-Agent": BitChordHTTP.UserAgent.chromeDesktop]

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.streamHeaders["User-Agent"], forHTTPHeaderField: "User-Agent")
        return request
    }

    /// A rate-limit answer parks the source for a minute rather than retrying into it.
    private func note(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard http.statusCode == 429 || http.statusCode == 403 else { return }
        lock.lock()
        restUntil = Date().addingTimeInterval(60)
        lock.unlock()
        SourcesLog.w("Monochrome asked for a rest (\(http.statusCode)); backing off for a minute")
    }

    // MARK: Parsing

    /// `{"tracks":[{"trackId":"…","title":"…","artistNames":["…"],"duration":213,
    /// "artwork":"…","explicit":false,"playable":true}]}`. Unplayable rows and rows without an id or
    /// a title are dropped: a row that cannot be opened is not a search result.
    static func parseSearch(_ data: Data) -> [MonochromeTrack] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["tracks"] as? [[String: Any]] else { return [] }
        var tracks: [MonochromeTrack] = []
        for row in rows {
            if let playable = row["playable"] as? Bool, playable == false { continue }
            guard let id = (row["trackId"] as? String)?.nonBlank ?? (row["id"] as? String)?.nonBlank,
                  let title = (row["title"] as? String)?.nonBlank else { continue }
            let artists = (row["artistNames"] as? [String])?.compactMap(\.nonBlank) ?? []
            let duration = (row["duration"] as? NSNumber)?.intValue
            tracks.append(MonochromeTrack(
                id: id,
                title: title,
                artist: artists.isEmpty ? "Unknown Artist" : artists.joined(separator: ", "),
                durationSeconds: duration,
                artwork: (row["artwork"] as? String)?.nonBlank,
                isExplicit: (row["explicit"] as? Bool) ?? false
            ))
        }
        return tracks
    }
}
