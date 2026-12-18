import XCTest

@MainActor
final class PlatineUX: XCTestCase {
    private let remote = XCUIRemote.shared
    private let album = "Comédies (sélection)"

    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "fr.cbrunie.platter")
        app.launchArguments = [
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
            "-platineScreen", "album-local",
            "-platineLocal", "a0000000-0000-4000-8000-000000000002|\(album)|Kevin MacLeod",
            "-platineAwake", "YES", "-turntable", "NO", "-tvQueue", "YES"
        ] + arguments
        app.launch()
        return app
    }

    private func button(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    func testConnexionDemoTelecommande() {
        // Ne pas forcer platineLogin, qui maintient le formulaire après connexion.
        let app = launch(["-server", "https://", "-accounts", "none"])
        let demo = button("Essayer la démo", in: app)
        XCTAssertTrue(demo.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["Se connecter"].isEnabled)
        for _ in 0..<5 {
            if demo.hasFocus { break }
            remote.press(.down)
        }
        XCTAssertTrue(demo.hasFocus, app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts[album].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(button("Sneaky Snitch", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(demo.exists)
    }

    func testLectureAlbumEtPause() {
        let app = launch(["-server", "https://demo.platine.invalid", "-platineDemo", "YES"])
        XCTAssertTrue(app.staticTexts[album].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(button("Sneaky Snitch", in: app).waitForExistence(timeout: 10), app.debugDescription)
        let play = app.buttons["Lecture"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(play.isEnabled, app.debugDescription)

        // La barre latérale peut encore détenir le focus au premier lancement.
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == YES")).firstMatch
        for _ in 0..<6 {
            if play.hasFocus { break }
            if !focused.exists || focused.frame.maxX < play.frame.minX {
                remote.press(.right)
            } else if focused.frame.midY < play.frame.minY {
                remote.press(.down)
            } else if focused.frame.midY > play.frame.maxY {
                remote.press(.up)
            } else {
                remote.press(.left)
            }
        }
        XCTAssertTrue(play.hasFocus, app.debugDescription)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Infos"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(button("Sneaky Snitch", in: app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Réessayer"].exists, app.debugDescription)
        let position = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Position de lecture' AND value CONTAINS ' sur ' AND NOT (value BEGINSWITH '0:00 ')")).firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 7), app.debugDescription)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Lecture"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Réessayer"].exists, app.debugDescription)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), app.debugDescription)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Lecture"].waitForExistence(timeout: 5), app.debugDescription)
    }
}
