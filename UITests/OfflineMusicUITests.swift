import XCTest

/// Runs against the demo library from `scripts/seed-simulator.sh`.
final class OfflineMusicUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-OfflineMusicCloudSyncDisabled", "YES"]
        app.launch()
        XCTAssertTrue(app.textFields["Search tracks in playlist"].waitForExistence(timeout: 10))
    }

    func testTappingASearchResultQueuesTheResultsThenTheRestOfTheAlbum() {
        turnShuffleOff()
        search("night")

        // Results in playlist order: Night Bus to Nowhere, Night Swim,
        // Midnight Arcade, Night Shift Lullaby. Tap the second one.
        row("Night Swim").tap()
        XCTAssertTrue(app.buttons["Now playing: Night Swim, Mira Vale"].waitForExistence(timeout: 5))

        XCTAssertEqual(queueTitles(), ["Midnight Arcade", "Night Shift Lullaby", "Sugar Cloud"])
    }

    func testOpeningAPlayedTrackShowsItsListeningDatesAfterRelaunch() {
        turnShuffleOff()
        search("Glass Garden")
        app.swipeDown()
        app.buttons["Play playlist"].tap()
        XCTAssertTrue(app.buttons["Now playing: Glass Garden, Lumen Drift"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["Settings"].tap()
        app.buttons["Listening history"].tap()
        let labeledTrack = app.buttons["Listening history: Glass Garden"]
        XCTAssertTrue(labeledTrack.waitForExistence(timeout: 5))
        labeledTrack.tap()
        XCTAssertTrue(app.staticTexts["Glass Garden"].exists)
        XCTAssertTrue(app.staticTexts["Listening date"].firstMatch.exists)
    }

    func testWithoutSearchTheQueueIsTheAlbumOrder() {
        turnShuffleOff()
        app.swipeUp()
        row("Night Swim").tap()
        XCTAssertEqual(queueTitles(), [
            "Concrete Bloom", "Afterglow Drive", "Midnight Arcade",
            "Northern Kite", "Night Shift Lullaby", "Sugar Cloud",
        ])
    }

    func testSelectedTagsLimitTheListAndTheQueue() {
        turnShuffleOff()
        // "drive": Night Bus to Nowhere, Slow Motion Summer, Afterglow Drive.
        let drive = app.buttons["Tag drive"]
        XCTAssertTrue(drive.waitForExistence(timeout: 5))
        drive.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Glass Garden,'")).firstMatch
            .waitForNonExistence(timeout: 3))

        app.swipeUp()
        row("Night Bus to Nowhere").tap()
        XCTAssertEqual(queueTitles(), ["Slow Motion Summer", "Afterglow Drive"])

        // With both tags selected, only tracks carrying both stay in the queue.
        app.swipeDown()
        app.buttons["Tag drive"].swipeLeft()
        app.buttons["Tag gym"].tap()
        app.swipeUp()
        row("Slow Motion Summer").tap()
        XCTAssertEqual(queueTitles(), ["Afterglow Drive"])
    }

    func testShuffleSurvivesRelaunchAndQueuesEveryOtherTrack() {
        let shuffle = app.buttons["Shuffle"].firstMatch
        if shuffle.value as? String != "On" { shuffle.tap() }
        row("Glass Garden").tap()
        // Only the rows on screen are listed; none may repeat or be the current track.
        let queued = queueTitles()
        XCTAssertGreaterThanOrEqual(queued.count, 6)
        XCTAssertEqual(Set(queued).count, queued.count)
        XCTAssertFalse(queued.contains("Glass Garden"))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Now playing: Glass Garden, Lumen Drift"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["Shuffle"].firstMatch.value as? String, "On")
    }

    func testScreenshots() {
        turnShuffleOff()
        app.swipeUp()
        row("Neon Harbor").tap()
        sleep(4)
        app.swipeDown()
        attach("1-library")

        app.buttons["Now playing: Neon Harbor, Lumen Drift"].tap()
        sleep(2)
        attach("2-now-playing")
        app.buttons["Back"].tap()

        app.buttons["Tag night"].tap()
        row("Night Swim").tap()
        // Scroll so the search field sits at the top with its results below.
        let field = app.textFields["Search tracks in playlist"]
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
        sleep(2)
        attach("3-search")

        app.buttons["Up next"].tap()
        sleep(1)
        attach("4-queue")
    }

    func testLibraryAndActionPagesReturnToPlaylist() {
        app.buttons["Switch playlist"].tap()
        app.buttons["New Playlist"].tap()
        XCTAssertTrue(app.textFields["Playlist name"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        app.buttons["Switch playlist"].tap()
        app.buttons["Track actions"].firstMatch.tap()
        app.buttons["Add to Playlist"].tap()
        XCTAssertTrue(app.buttons["Demo"].exists)
        app.buttons["Back"].tap()
        app.buttons["Settings"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Play playlist"].isHittable)
    }

    func testSeekOnThePlaybackBar() {
        row("Glass Garden").tap()
        app.buttons["Now playing: Glass Garden, Lumen Drift"].tap()
        let bar = app.descendants(matching: .any)["Playback position"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let halfway = NSPredicate { _, _ in
            guard let value = bar.value as? String else { return false }
            return ["0:59", "1:00", "1:01"].contains { value.hasPrefix($0 + " of ") }
        }
        expectation(for: halfway, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
    }

    // MARK: Helpers

    private func turnShuffleOff() {
        let shuffle = app.buttons["Shuffle"].firstMatch
        if shuffle.value as? String == "On" { shuffle.tap() }
    }

    private func search(_ text: String) {
        let field = app.textFields["Search tracks in playlist"]
        field.tap()
        field.typeText(text + "\n")
    }

    private func row(_ title: String) -> XCUIElement {
        let element = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), "row \(title)")
        return element
    }

    private func queueTitles() -> [String] {
        app.buttons["Up next"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play '"))
        _ = rows.firstMatch.waitForExistence(timeout: 5)
        let titles = rows.allElementsBoundByIndex.map { String($0.label.dropFirst(5)) }
        app.buttons["Done"].tap()
        return titles
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

