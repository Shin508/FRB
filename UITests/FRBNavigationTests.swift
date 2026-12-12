import XCTest

final class FRBNavigationTests:XCTestCase {
    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        return app
    }
    func testMainSectionsAndPreferences() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:8))
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Impostazioni"].tap()
        XCTAssertTrue(app.navigationBars["Impostazioni"].exists)
        app.navigationBars.buttons.element(boundBy:0).tap()
        for (tab,title) in [("Scuola","Scuola"),("IA","Francesco Redi"),("Circolari","Circolari"),("Gmail","Gmail")] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:3))
        }
    }
    func testAssistantHistoryAndNewChat() {
        let app = launch()
        app.tabBars.buttons["IA"].tap()
        XCTAssertTrue(app.staticTexts["Come posso aiutarti?"].waitForExistence(timeout: 4))
        app.buttons["Cronologia"].tap()
        XCTAssertTrue(app.navigationBars["Cronologia"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Nessuna chat"].exists)
        app.buttons["Fine"].tap()
        app.buttons["Nuova chat"].tap()
        XCTAssertTrue(app.navigationBars["Francesco Redi"].exists)
    }

    func testAgendaInSchool() {
        let app = launch()
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Agenda"].tap()
        XCTAssertTrue(app.navigationBars["Agenda"].waitForExistence(timeout:3))
    }
    func testCreateAssignmentAndSeeItOnDashboard() {
        let app = launch()
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Attività"].tap()
        app.buttons["Nuova attività"].tap()
        app.textFields["Titolo"].tap()
        app.textFields["Titolo"].typeText("Ripasso di elettronica")
        app.buttons["Crea attività"].tap()
        app.tabBars.buttons["Oggi"].tap()
        XCTAssertTrue(app.staticTexts["Ripasso di elettronica"].waitForExistence(timeout:5))
    }
    func testCollectionWithoutParticipants() {
        let app = launch()
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Raccolte di classe"].tap()
        app.buttons["Nuova raccolta"].tap()
        app.textFields["Nome raccolta"].tap()
        app.textFields["Nome raccolta"].typeText("Gita")
        app.buttons["Crea raccolta"].tap()
        app.buttons["Gita"].tap()
        XCTAssertTrue(app.staticTexts["Totale raccolto"].waitForExistence(timeout:3))
        XCTAssertFalse(app.staticTexts["Autorizzazioni ricevute"].exists)
    }

    func testChatReminderOffline() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:8))
        app.buttons["IA"].firstMatch.tap()
        let input = app.descendants(matching:.any)["chatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:5))
        input.tap()
        input.typeText("Ricordami domani alle 8 di portare il modulo")
        app.buttons["Invia"].tap()
        XCTAssertTrue(app.navigationBars["Promemoria"].waitForExistence(timeout:5))
        XCTAssertEqual(app.textFields["Titolo"].value as? String,"portare il modulo")
    }

    func testCreateCollectionFromChatOffline() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:8))
        let assistant = app.buttons["IA"].firstMatch
        XCTAssertTrue(assistant.waitForExistence(timeout:4))
        assistant.tap()
        let create = app.buttons["Crea una raccolta di classe"]
        XCTAssertTrue(create.waitForExistence(timeout:4))
        create.tap()
        let confirm = app.buttons["Crea raccolta"]
        XCTAssertTrue(confirm.waitForExistence(timeout:4))
        confirm.tap()
        let open = app.buttons["Apri raccolta"]
        XCTAssertTrue(open.waitForExistence(timeout:5))
        open.tap()
        XCTAssertTrue(app.staticTexts["Totale raccolto"].waitForExistence(timeout:4))
    }

    func testLaunchTime() {
        measure(metrics:[XCTApplicationLaunchMetric()]) { _ = launch() }
    }
}

