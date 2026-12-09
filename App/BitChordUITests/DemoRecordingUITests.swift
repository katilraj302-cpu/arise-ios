import XCTest

/// A scripted walkthrough used to record the public demo: it plays a track and turns AI Mix on
/// so the sample bar and the mix badge can be seen on video. Part of the BitChordE2E plan.
///
/// It is deliberately forgiving: every step that can fail is checked, but a miss still leaves the
/// recording running rather than ending it, because the video is the artefact this test exists for.
final class DemoRecordingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uitesting"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    func testAiMixDemo() throws {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        // The home shelf needs a moment to paint its cards.
        Thread.sleep(forTimeInterval: 4)

        // Search for a track that is always on YouTube Music.
        let searchTab = app.tabBars.buttons.element(boundBy: 3)
        if searchTab.waitForExistence(timeout: 20) {
            searchTab.tap()
        } else {
            XCTFail("no search tab")
        }
        Thread.sleep(forTimeInterval: 1.5)

        let field = app.textFields["search.field"]
        if field.waitForExistence(timeout: 15) {
            field.tap()
            field.typeText("Daft Punk\n")
        } else {
            XCTFail("no search field")
        }
        Thread.sleep(forTimeInterval: 3)

        let firstSong = app.descendants(matching: .any)
            .matching(identifier: "songRow")
            .firstMatch
        if firstSong.waitForExistence(timeout: 40) {
            firstSong.tap()
        } else {
            XCTFail("no song rows in the results")
        }

        // Let the audio start and the mini player settle.
        let mini = app.descendants(matching: .any).matching(identifier: "miniPlayer").firstMatch
        _ = mini.waitForExistence(timeout: 20)
        Thread.sleep(forTimeInterval: 6)

        // Open Now Playing.
        if mini.exists {
            mini.tap()
        }
        Thread.sleep(forTimeInterval: 3)

        // The player's overflow menu → the AI Mix row.
        let more = app.buttons["nowPlaying.more"]
        if more.waitForExistence(timeout: 10) {
            more.tap()
        } else {
            XCTFail("no nowPlaying.more button")
        }
        Thread.sleep(forTimeInterval: 2)

        let aiMix = app.descendants(matching: .any)
            .matching(identifier: "songActions.aiMix")
            .firstMatch
        if aiMix.waitForExistence(timeout: 10) {
            aiMix.tap()
            Thread.sleep(forTimeInterval: 2)
        } else {
            XCTFail("no AI Mix row in the song menu")
        }

        // Put the menu away with a drag from its grabber, leaving the player and its sample bar.
        let sheet = app.descendants(matching: .any).matching(identifier: "sheet.songActions").firstMatch
        if sheet.exists {
            let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03))
            let end = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        Thread.sleep(forTimeInterval: 3)

        // AI Mix opens each track on its ~50-second hook sample. Hold the shot through the whole
        // sample so the bar runs its 0:00 → −0:49 course and the Mixing badge has a chance to
        // appear where the outgoing sample ends.
        Thread.sleep(forTimeInterval: 58)

        // A last beat on the player with the sample bar and the AI Mix badge in frame.
        Thread.sleep(forTimeInterval: 6)
    }
}
