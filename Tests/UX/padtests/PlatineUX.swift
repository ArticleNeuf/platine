import XCTest

@MainActor
final class PlatineUX: XCTestCase {
    private func rotate(_ app: XCUIApplication, landscape: Bool) {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        // Attendre la fenêtre de l’app, pas seulement la rotation de l’appareil.
        let deadline = Date(timeIntervalSinceNow: 8)
        repeat {
            let frame = app.frame
            if !frame.isEmpty && (landscape ? frame.width > frame.height : frame.width < frame.height) {
                return
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        } while Date() < deadline
        XCTFail("La fenêtre de Platine n’a pas tourné. \(app.frame)")
    }

    func testCompteEnPortrait() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "fr.cbrunie.platter")
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
                               "-server", "https://demo.platine.invalid", "-platineDemo", "YES"]
        app.launch()
        rotate(app, landscape: false)
        let avatar = app.buttons["accountMenu"]
        XCTAssertTrue(avatar.wait(for: \.isHittable, toEqual: true, timeout: 10), app.debugDescription)
        avatar.tap()
        let account = app.buttons["Compte"]
        XCTAssertTrue(account.waitForExistence(timeout: 5), app.debugDescription)
        account.tap()
        XCTAssertTrue(app.buttons["Ajouter un compte"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testRechercheConservee() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "fr.cbrunie.platter")
        app.launchArguments = [
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
            "-server", "https://demo.platine.invalid", "-platineDemo", "YES",
            "-platineTab", "search"
        ]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        rotate(app, landscape: false)

        // Le champ de Coulisse est un TextField. La requête est saisie à la main
        // pour ne pas masquer une réinitialisation de la vue avec -platineQuery.
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 18), app.debugDescription)
        field.tap()
        field.typeText("elephants")
        let album = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Elephants Dream'")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10), app.debugDescription)

        rotate(app, landscape: true)
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(field.value as? String, "elephants")
        XCTAssertTrue(album.waitForExistence(timeout: 10), app.debugDescription)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "Recherche en paysage"
        image.lifetime = .keepAlways
        add(image)
        album.tap()

        // La fiche d’album doit à son tour survivre au retour en portrait.
        let enqueue = app.buttons["Lire ensuite"].firstMatch
        XCTAssertTrue(enqueue.waitForExistence(timeout: 10), app.debugDescription)
        rotate(app, landscape: false)
        XCTAssertTrue(enqueue.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(enqueue.isHittable, app.debugDescription)
        XCTAssertFalse(field.exists, app.debugDescription)
    }
}
