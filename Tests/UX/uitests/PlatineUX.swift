import XCTest

@MainActor
final class PlatineUX: XCTestCase {
    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "fr.cbrunie.platter")
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-accounts", "none"] + arguments
        app.launch()
        return app
    }

    private func demo(_ arguments: [String]) -> XCUIApplication {
        launch(["-server", "https://demo.platine.invalid", "-platineDemo", "YES"] + arguments)
    }

    func test01ConnexionDemo() {
        let app = launch(["-server", "https://", "-platineTab", "home"])
        let start = app.buttons["Essayer la démo"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), app.debugDescription)
        let signIn = app.buttons["Se connecter"]
        XCTAssertTrue(signIn.exists)
        XCTAssertFalse(signIn.isEnabled)
        if !start.isHittable { app.swipeUp(velocity: .slow) }
        start.tap()
        let home = app.tabBars.buttons["Accueil"]
        XCTAssertTrue(home.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(home.isSelected)
        XCTAssertTrue(app.staticTexts["Dans le bac"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func test02RechercheSansAccents() {
        let app = demo(["-platineTab", "search"])
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        field.tap()
        field.typeText("comedies\n")
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Comédies (sélection)")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 8), app.debugDescription)
        album.tap()
        let shuffle = app.buttons.matching(NSPredicate(format: "label == %@", "Aléatoire")).firstMatch
        XCTAssertTrue(shuffle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(shuffle.wait(for: \.isEnabled, toEqual: true, timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Lire ensuite")).firstMatch.isEnabled)
    }

    func testAgrandirLesResultats() {
        let app = demo(["-platineTab", "search", "-platineQuery", "Kevin"])
        let albums = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Suspense (sélection)")).firstMatch
        XCTAssertTrue(albums.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(albums.isHittable, app.debugDescription)
        let expand = app.buttons["Voir les 12 morceaux"]
        for _ in 0..<4 {
            if expand.exists && expand.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(expand.isHittable, app.debugDescription)
        expand.tap()
        let last = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Lightless Dawn")).firstMatch
        for _ in 0..<5 {
            if last.exists && last.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(last.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(last.isHittable, app.debugDescription)
    }

    func test03FinDePileEtFermeture() {
        let app = demo(["-platineScreen", "player-seeded", "-repeat", "off"])
        let close = app.buttons["Fermer le lecteur"]
        XCTAssertTrue(close.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44)
        let next = app.buttons.matching(NSPredicate(format: "label == %@", "Suivant")).firstMatch
        XCTAssertTrue(next.isEnabled, app.debugDescription)
        app.buttons.matching(NSPredicate(format: "label == %@", "Plus")).firstMatch.tap()
        let clear = app.buttons.matching(NSPredicate(format: "label == %@", "Vider la pile")).firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5), app.debugDescription)
        clear.tap()
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: false, timeout: 5), app.debugDescription)
        let queue = app.buttons.matching(NSPredicate(format: "label == %@", "À suivre")).firstMatch
        if !queue.isHittable { app.swipeUp(velocity: .slow) }
        queue.tap()
        let end = app.staticTexts["La lecture s’arrête après ce morceau."]
        XCTAssertTrue(end.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(end.wait(for: \.isHittable, toEqual: true, timeout: 5), app.debugDescription)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
        let miniNext = app.buttons.matching(NSPredicate(format: "label == %@", "Suivant")).firstMatch
        XCTAssertTrue(miniNext.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(miniNext.isEnabled)
    }
}
