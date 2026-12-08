import Foundation

/// A newer build published in `docs/arise-update.json` on the project repository.
///
/// Arise is sideloaded, so there is no App Store to install an update: the sheet's button hands the
/// job to SideStore, which replaces the app in place — the library and settings stay.
struct AppUpdate: Identifiable, Equatable {
    let version: String
    let build: Int
    let notes: String
    let pageURL: URL

    var id: Int { build }
}

/// Asks the repository whether a newer build exists, at most once every six hours.
///
/// The check is deliberately silent on failure: nobody needs a popup about being offline. A build
/// the listener said "later" to is remembered by build number, so it isn't offered again.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    /// Kept up to date by hand with each published build (see docs/arise-update.json).
    private static let endpoint = URL(
        string: "https://raw.githubusercontent.com/katilraj302-cpu/arise-ios/main/docs/arise-update.json"
    )!

    @Published var available: AppUpdate?
    @Published private(set) var checking = false
    @Published private(set) var failed = false

    private let defaults = UserDefaults.standard

    private enum Key {
        static let checkedAt = "arise.update.checkedAt"
        static let skippedBuild = "arise.update.skippedBuild"
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    /// Runs on the app coming to the front, but only when the last check is old enough to be worth
    /// repeating — a listener who never closes the app still learns about a release.
    @MainActor
    func checkIfDue() async {
        let last = defaults.double(forKey: Key.checkedAt)
        guard Date().timeIntervalSince1970 - last > 6 * 60 * 60 else { return }
        await check()
    }

    @MainActor
    func check() async {
        guard !checking else { return }
        checking = true
        failed = false
        defer { checking = false }
        defaults.set(Date().timeIntervalSince1970, forKey: Key.checkedAt)

        struct Payload: Decodable {
            let version: String
            let build: Int
            let notes: String
            let url: URL
        }

        do {
            var request = URLRequest(url: Self.endpoint)
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                failed = true
                return
            }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            guard payload.build > currentBuild else {
                available = nil
                return
            }
            guard payload.build > defaults.integer(forKey: Key.skippedBuild) else { return }
            available = AppUpdate(
                version: payload.version,
                build: payload.build,
                notes: payload.notes,
                pageURL: payload.url
            )
        } catch {
            failed = true
        }
    }

    /// "Later": this build is not offered again, but a still newer one will be.
    @MainActor
    func skip(_ update: AppUpdate) {
        defaults.set(update.build, forKey: Key.skippedBuild)
        available = nil
    }
}
