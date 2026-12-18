import XCTest

/// Un seul parcours sur un iPhone de test vierge. Les relances conservent les comptes et le trousseau.
@MainActor
final class ProfileUX: XCTestCase {
    private lazy var app = XCUIApplication(bundleIdentifier: "fr.cbrunie.platter")
    private var avatar: XCUIElement { app.navigationBars.buttons["accountMenu"] }
    private var field: XCUIElement { app.secureTextFields["profile.pin"] }
    private let personal = "0726"
    private let parental = "3841"

    func testProfilsDeDemonstration() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
                               "-server", "https://demo.platine.invalid", "-platineTab", "home"]
        app.launch()
        try XCTSkipUnless(app.buttons["Essayer la démo"].waitForExistence(timeout: 6),
                          "Le test de persistance utilise une installation vierge sur un simulateur dédié.")
        tap("Essayer la démo")
        home("Démo")
        restart()
        home("Démo")
        personalLock()
        childMode()
        preferredAccount()
    }

    private func personalLock() {
        settings()
        XCTAssertFalse(app.switches["profile.default"].exists)
        tap("Créer un code PIN")
        create(personal)
        tap("Verrouiller maintenant")
        unlockPrompt()
        rejectWrongCode()
        enter(personal)
        home("Démo")

        restart()
        unlockPrompt()
        enter(personal)
        home("Démo")
        settings()
        tap("Retirer le code PIN")
        enter(personal)
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        reveal(app.buttons["Créer un code PIN"])
    }

    private func childMode() {
        tap("Activer le mode enfant")
        confirm()
        create(parental)
        childLibrary()
        restart()
        childLibrary()

        tap("Espace parents")
        rejectWrongCode()
        XCTAssertFalse(app.buttons["Désactiver le mode enfant"].exists)
        enter(parental)
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        reveal(app.buttons["Modifier le code parental"])
        tap("Désactiver le mode enfant")
        confirm()
        home("Démo")
        restart()
        home("Démo")
    }

    private func preferredAccount() {
        settings()
        tap("Ajouter un compte")
        let user = app.textFields["Identifiant"]
        XCTAssertTrue(user.waitForExistence(timeout: 8))
        let server = app.textFields["Adresse du serveur"]
        if server.exists {
            XCTAssertTrue(["demo", "https://demo.platine.invalid"].contains(server.value as? String ?? ""))
        }
        user.tap()
        user.typeText("demo2\n")
        let password = app.secureTextFields.firstMatch
        password.tap()
        password.typeText("demo2\n")
        // La proposition système d’enregistrer le mot de passe peut bloquer les gestes.
        // Vérifier la connexion, puis relancer directement pour tester le sélecteur.
        XCTAssertTrue(app.staticTexts["Dans le bac"].waitForExistence(timeout: 12))
        restart()
        XCTAssertTrue(app.staticTexts["Qui écoute ?"].waitForExistence(timeout: 10))
        tap("Démo 2")
        home("Démo 2")
        settings()
        let preferred = app.switches.matching(identifier: "profile.default").firstMatch
        reveal(preferred)
        XCTAssertEqual(preferred.value as? String, "0")
        preferred.tap()
        XCTAssertEqual(preferred.value as? String, "1")
        tap("OK")
        restart()
        home("Démo 2")
    }

    private func restart() {
        app.terminate()
        app.launch()
    }

    private func home(_ name: String) {
        XCTAssertTrue(app.staticTexts["Dans le bac"].waitForExistence(timeout: 12))
        XCTAssertTrue(avatar.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(avatar.value as? String, name)
        XCTAssertFalse(field.exists)
    }

    private func settings() {
        avatar.tap()
        tap("Compte")
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 8))
    }

    private func childLibrary() {
        XCTAssertTrue(app.staticTexts["Ma musique"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Espace parents"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(avatar.exists)
        XCTAssertFalse(app.tabBars.buttons["Découvrir"].exists)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Elephants Dream")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 8))
    }

    private func unlockPrompt() {
        if !field.waitForExistence(timeout: 4) {
            if app.buttons["Déverrouiller"].exists { tap("Déverrouiller") }
            else { tap("Démo") }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertFalse(avatar.exists)
    }

    private func rejectWrongCode() {
        enter("9999")
        let error = app.descendants(matching: .any).matching(identifier: "profile.pin.error").firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        XCTAssertTrue(field.isHittable)
        XCTAssertFalse(avatar.exists)
    }

    private func create(_ code: String) {
        enter(code)
        XCTAssertTrue(app.staticTexts["Confirmer le code"].waitForExistence(timeout: 5))
        enter(code)
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
    }

    private func enter(_ code: String) {
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        field.tap()
        field.typeText(code)
        let submit = app.buttons["profile.pin.confirm"]
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        reveal(submit)
        submit.tap()
    }

    private func confirm() {
        let button = app.alerts.buttons["Continuer"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func tap(_ name: String) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", name, name)).firstMatch
        reveal(button)
        button.tap()
    }

    private func reveal(_ element: XCUIElement) {
        if element.exists && element.isHittable { return }
        if element.wait(for: \.isHittable, toEqual: true, timeout: 3) { return }
        for _ in 0..<4 {
            app.swipeUp(velocity: .slow)
            if element.isHittable { return }
        }
        XCTFail("Commande inaccessible. \(element)\n\(app.debugDescription)")
    }
}
