import XCTest

final class FRBNavigationTests:XCTestCase {
    // Solo simulatori di prova, con profilo sintetico e archivio in memoria.
    private func capture(_ name: String, area: String = "App") {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "FRB-" + area + "-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    private func captureAccess(_ name: String) { capture(name, area: "Accesso") }

    private func checkAction(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 8), file: file, line: line)
        let frame = button.frame
        XCTAssertGreaterThanOrEqual(frame.height, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.width, 44, file: file, line: line)
    }

    func testCloudFormsWithoutNetwork() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBAuthFormTest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        // Durante l'avvio il simulatore può perdere il primo tocco. Ripetere solo
        // la navigazione locale se la schermata di partenza è ancora attiva.
        func navigate(_ title:String, to destination:XCUIElement) -> Bool {
            let button = app.buttons[title]
            if button.waitForExistence(timeout: 8), button.frame.maxY > app.frame.maxY - 20, !button.isHittable {
                app.swipeUp()
            }
            guard button.wait(for:\.isHittable, toEqual:true, timeout:15) else {
                XCTFail("Pulsante non raggiungibile: \(title)")
                return false
            }
            button.tap()
            if destination.waitForExistence(timeout:8) { return true }
            if button.isHittable && !destination.exists { button.tap() }
            guard destination.waitForExistence(timeout:8) else {
                XCTFail("Pagina non aperta dopo \(title)")
                return false
            }
            return true
        }
        let email = app.textFields["frb.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Accedi"].isEnabled)
        let forgot = app.buttons["Password dimenticata?"]
        XCTAssertLessThanOrEqual(app.staticTexts["Accedi a FRB"].frame.maxY, email.frame.minY)
        XCTAssertLessThanOrEqual(email.frame.maxY, forgot.frame.minY)
        XCTAssertLessThanOrEqual(forgot.frame.maxY, app.buttons["Accedi"].frame.minY)
        XCTAssertLessThanOrEqual(app.buttons["Accedi"].frame.maxY, app.buttons["frb.create"].frame.minY)
        XCTAssertLessThanOrEqual(email.frame.width, 461)
        checkAction(app.buttons["Accedi"])
        checkAction(app.buttons["frb.create"])
        captureAccess("Login")
        guard navigate("Password dimenticata?", to:app.buttons["Ho già il link"]) else { return }
        XCTAssertFalse(app.buttons["Invia link"].isEnabled)
        captureAccess("Recupero")
        guard navigate("Ho già il link", to:app.buttons["Salva la nuova password"]) else { return }
        XCTAssertFalse(app.buttons["Salva la nuova password"].isEnabled)
        XCTAssertTrue(app.buttons["Richiedi un altro link"].waitForExistence(timeout: 8))
        captureAccess("Password")
        guard navigate("Torna ad Accedi", to:app.buttons["frb.create"]),
              navigate("frb.create", to:app.textFields["Nome"]) else { return }
        XCTAssertTrue(app.buttons["Continua"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Continua"].isEnabled)
        XCTAssertLessThanOrEqual(app.textFields["Nome"].frame.maxY, app.textFields["Cognome"].frame.minY)
        captureAccess("Registrazione")
    }

    func testCloudAccessExamples() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBAuthFormTest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        func launchExample(_ screen: String, title: String, capture name: String) {
            app.launchEnvironment["FRB_ACCESS_EXAMPLE"] = screen
            app.launch()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 15))
            captureAccess(name)
        }
        launchExample("dark", title: "Accedi a FRB", capture: "Scuro")
        launchExample("school", title: "La tua scuola", capture: "Scuola")
        let teacher = app.buttons["Docente"]
        XCTAssertTrue(teacher.wait(for: \.isHittable, toEqual: true, timeout: 8))
        teacher.tap()
        XCTAssertTrue(teacher.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertFalse(app.textFields["Classe"].exists)
        app.buttons["Indietro"].tap()
        XCTAssertTrue(app.textFields["Nome"].waitForExistence(timeout: 8))
        launchExample("suspended", title: "Account sospeso", capture: "Sospensione")
        let reason = app.staticTexts["frb.suspension"]
        XCTAssertTrue(reason.exists)
        XCTAssertLessThanOrEqual(reason.frame.maxY, app.buttons["Aggiorna stato"].frame.minY)
        XCTAssertTrue(app.buttons["Disconnetti"].exists)
        XCTAssertFalse(app.buttons["Gestisci account"].exists)
    }

    func testWidgetLinksOpenSchoolSections() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:15))
        for (host, title) in [("widget","Widget e Siri"),("raccolte","Raccolte"),("circolari","Circolari"),
                              ("attivita","Attività"),("orario","Orario"),("promemoria","Agenda")] {
            app.open(URL(string:"stefy://" + host)!)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:10),host)
        }
        XCTAssertTrue(app.segmentedControls.buttons["Promemoria"].isSelected)
        app.open(URL(string:"stefy://agenda")!)
        XCTAssertTrue(app.segmentedControls.buttons["Evento"].waitForExistence(timeout:10))
        XCTAssertTrue(app.segmentedControls.buttons["Evento"].isSelected)
        app.open(URL(string:"stefy://gmail")!)
        XCTAssertTrue(app.navigationBars["Gmail"].waitForExistence(timeout:10))
        app.open(URL(string:"stefy://oggi")!)
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:10))
    }

    func testWelcomeReturnsToTheOpenProfile() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-FRBWelcomeTest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        let profile = app.buttons["openProfile"]
        guard profile.waitForExistence(timeout:15), profile.wait(for:\.isHittable, toEqual:true, timeout:8) else {
            return XCTFail("Profilo non raggiungibile dopo il benvenuto")
        }
        profile.tap()
        let field = app.buttons["profile.Classe"]
        XCTAssertTrue(field.waitForExistence(timeout:8))
        XCUIDevice.shared.press(.home)
        let enteredBackground = app.wait(for: .runningBackground, timeout: 12)
        XCTAssertTrue(enteredBackground || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(field.waitForExistence(timeout:12))
        XCTAssertEqual(field.value as? String,"3A")
        // Il foglio può essere già accessibile mentre la finestra del benvenuto copre ancora il pulsante.
        let save = app.buttons["saveAccount"]
        guard save.wait(for:\.isHittable, toEqual:true, timeout:12) else {
            return XCTFail("Fine non raggiungibile al rientro nel profilo")
        }
        save.tap()
        XCTAssertTrue(profile.waitForExistence(timeout:8))
    }

    func testProtectedProfileAndCorrection() {
        let app = launch()
        let profile = app.buttons["openProfile"]
        XCTAssertTrue(profile.waitForExistence(timeout:15))
        profile.tap()
        let name = app.buttons["profile.Nome"]
        XCTAssertTrue(name.waitForExistence(timeout:8))
        for key in ["Nome", "Cognome", "Email", "Classe", "Indirizzo di studi", "Sede"] {
            XCTAssertTrue(app.buttons["profile." + key].exists)
        }
        XCTAssertFalse(app.textFields["account.firstName"].exists)
        XCTAssertFalse(app.textFields["account.schoolClass"].exists)
        XCTAssertFalse(app.buttons["account.track"].exists)
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("Profilo")
        name.tap()
        let proceed = app.buttons["profile.continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 8))
        XCTAssertTrue(proceed.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("AvvisoProfilo")
        proceed.tap()
        let proposed = app.textFields["profile.value"]
        XCTAssertTrue(proposed.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["profile.send"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile.send"].isEnabled)
        proposed.tap()
        proposed.typeText("Anna")
        let reason = app.descendants(matching: .any)["profile.reason"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        if !reason.isHittable { app.swipeUp() }
        reason.tap()
        reason.typeText("Correzione")
        let send = app.buttons["profile.send"]
        if !send.isHittable { app.swipeUp() }
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5))
        send.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout:5))
        XCTAssertTrue(alert.buttons["Conferma e invia"].exists)
        capture("ConfermaProfilo")
        alert.buttons["Torna al modulo"].tap()
        let cancel = app.buttons["Annulla"].firstMatch
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        cancel.tap()
        XCTAssertTrue(name.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(name.value as? String, "Ada")
    }

    func testCropProfilePhoto() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest", "-FRBCropTest", "-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        app.launch()
        let profile = app.buttons["openProfile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        app.buttons["Ritaglia"].tap()
        let preview = app.descendants(matching: .any)["cropPreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.4)
        preview.swipeLeft()
        app.buttons["Ripristina"].tap()
        app.buttons["Annulla"].tap()
        app.buttons["Ritaglia"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.3)
        app.buttons["Usa foto"].tap()
        app.buttons["saveAccount"].tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()
        XCTAssertTrue(app.buttons["Ritaglia"].waitForExistence(timeout: 5))
    }

    func testRegistrationTutorialProfileAndSignOut() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launchEnvironment["FRB_ACCOUNT_TEST"] = UUID().uuidString
        app.launch()
        let email = app.textFields["account.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 8))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        func enter(_ id: String, _ text: String) {
            let field = app.textFields["account." + id]
            field.tap()
            field.typeText(text)
        }
        enter("email", "anna")
        enter("firstName", "Anna")
        XCTAssertTrue(app.staticTexts["Inserisci un indirizzo email valido."].exists)
        email.tap()
        email.typeText("@example.org")
        enter("lastName", "Rossi")
        app.buttons["account.next"].tap()
        XCTAssertTrue(app.textFields["account.schoolClass"].waitForExistence(timeout:5))
        enter("schoolClass", "3B\n")
        let site = app.buttons["account.site.paterno"]
        XCTAssertTrue(site.waitForExistence(timeout:5))
        if !site.isHittable { app.swipeUp() }
        site.tap()
        XCTAssertTrue(site.isSelected)
        app.buttons["Indietro"].tap()
        XCTAssertTrue(email.waitForExistence(timeout:5))
        XCTAssertEqual(email.value as? String,"anna@example.org")
        app.buttons["account.next"].tap()
        XCTAssertTrue(site.waitForExistence(timeout:5))
        XCTAssertTrue(site.isSelected)
        XCTAssertEqual(app.textFields["account.schoolClass"].value as? String,"3B")
        app.buttons["saveAccount"].tap()
        func checkStep(_ index: Int, _ title: String) {
            let heading = app.staticTexts["tourTitle"]
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            XCTAssertEqual(heading.label, title)
            let halo = app.descendants(matching: .any)["spotlight.\(index)"].firstMatch
            XCTAssertTrue(halo.waitForExistence(timeout: 5), title)
            XCTAssertTrue(app.frame.intersects(halo.frame), title)
        }
        checkStep(0, "La tua giornata")
        let practice = app.buttons["tourPractice"]
        XCTAssertTrue(practice.waitForExistence(timeout: 5))
        app.buttons["spotlight.0"].tap()
        XCTAssertTrue(practice.label.contains("Ripeti"))
        practice.tap()
        XCTAssertTrue(practice.label.contains("Apri l’orario"))
        app.buttons["Avanti"].tap()
        checkStep(1, "Circolari")
        app.terminate()
        app.launch()
        checkStep(1, "Circolari")
        app.buttons["Indietro"].tap()
        checkStep(0, "La tua giornata")
        let sections = ["Circolari", "Gmail", "Scuola", "Agenda", "Attività", "Orario",
                        "Raccolte di classe", "Documenti", "Impostazioni", "Assistente IA", "Il tuo profilo"]
        for (index, title) in sections.enumerated() {
            app.buttons["Avanti"].tap()
            checkStep(index + 1, title)
        }
        app.buttons["Inizia"].tap()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        let profile = app.buttons["openProfile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let address = app.buttons["profile.Email"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "anna@example.org")
        XCTAssertFalse(email.exists)
        XCTAssertEqual(app.buttons["profile.Sede"].value as? String, "Paternò")
        app.buttons["saveAccount"].tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()
        XCTAssertTrue(app.buttons["profile.Classe"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["profile.Classe"].value as? String, "3B")
        if !app.buttons["Elimina profilo e dati"].isHittable { app.swipeUp() }
        app.buttons["Elimina profilo e dati"].tap()
        app.buttons["Elimina tutto"].tap()
        XCTAssertTrue(email.waitForExistence(timeout: 6))
        enter("firstName", "Luca")
        app.buttons["account.next"].tap()
        XCTAssertTrue(site.waitForExistence(timeout:5))
        XCTAssertFalse(site.isSelected)
        app.buttons["saveAccount"].tap()
        checkStep(0, "La tua giornata")
    }

    func testReplayJumpAndSkipTutorial() {
        let app = launch()
        let profile = app.buttons["openProfile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let replay = app.buttons["Rivedi il tutorial"]
        if !replay.isHittable { app.swipeUp() }
        replay.tap()
        let index = app.buttons["Indice della guida"]
        XCTAssertTrue(index.waitForExistence(timeout: 5))
        index.tap()
        app.buttons["Attività"].firstMatch.tap()
        let spotlight = app.buttons["spotlight.5"]
        XCTAssertTrue(spotlight.waitForExistence(timeout: 5))
        spotlight.tap()
        XCTAssertTrue(app.buttons["tourPractice"].label.contains("Ripeti"))
        app.buttons["Salta"].tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["tourTitle"].exists)
        XCTAssertFalse(app.staticTexts["Portare il modulo"].exists)
    }

    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        return app
    }
    func testMainSectionsAndPreferences() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout:8))
        XCTAssertFalse(app.tabBars.buttons["Gmail"].exists)
        let mail = app.buttons["Gmail"].firstMatch
        XCTAssertTrue(mail.waitForExistence(timeout: 8))
        mail.tap()
        XCTAssertTrue(app.navigationBars["Gmail"].waitForExistence(timeout: 8))
        let signIn = app.buttons["Accedi con Google"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 8))
        XCTAssertTrue(signIn.wait(for: \.isHittable, toEqual: true, timeout: 8))
        checkAction(signIn)
        capture("Gmail")
        app.navigationBars["Gmail"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Oggi"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Impostazioni"].tap()
        XCTAssertTrue(app.navigationBars["Impostazioni"].exists)
        app.navigationBars.buttons.element(boundBy:0).tap()
        for (tab,title) in [("Scuola","Scuola"),("IA","Francesco Redi"),("Circolari","Circolari"),("Studio","Attività")] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:8))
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

    func testStudySections() {
        let app = launch()
        openTab("Studio",title:"Attività",in:app)
        checkAction(app.buttons["Nuova attività"])
        XCTAssertTrue(app.buttons["Attività"].isSelected)
        capture("Attivita")
        app.buttons["Orario"].tap()
        XCTAssertTrue(app.navigationBars["Orario"].waitForExistence(timeout: 10))
        checkAction(app.buttons["Aggiungi lezione"])
        XCTAssertTrue(app.buttons["Orario"].isSelected)
        capture("Orario")
        app.buttons["Agenda"].tap()
        XCTAssertTrue(app.navigationBars["Agenda"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["Evento"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Agenda"].isSelected)
        capture("Agenda")
        app.buttons["Attività"].tap()
        XCTAssertTrue(app.buttons["Nuova attività"].waitForExistence(timeout: 8))
    }

    func testQuickTaskFromToday() {
        let app = launch()
        let add = app.buttons["Nuova attività"]
        XCTAssertTrue(add.waitForExistence(timeout:8))
        if !add.isHittable { app.swipeUp() }
        add.tap()
        let title = app.textFields["Titolo"]
        XCTAssertTrue(title.waitForExistence(timeout:4))
        title.tap()
        title.typeText("Ripasso di storia")
        app.buttons["Crea attività"].tap()
        let complete = app.buttons["Completa Ripasso di storia"]
        XCTAssertTrue(complete.waitForExistence(timeout:5))
        if !complete.isHittable { app.swipeUp() }
        complete.tap()
        XCTAssertTrue(complete.waitForNonExistence(timeout:4))
        XCTAssertTrue(app.navigationBars["Oggi"].exists)
    }

    func testCreateAssignmentAndSeeItOnDashboard() {
        let app = launch()
        openTab("Studio",title:"Attività",in:app)
        let add = app.buttons["Nuova attività"]
        guard add.wait(for: \.isHittable, toEqual: true, timeout: 12) else {
            return XCTFail("Nuova attività non raggiungibile in Studio")
        }
        add.tap()
        let title = app.textFields["Titolo"]
        guard title.wait(for: \.isHittable, toEqual: true, timeout: 12) else {
            return XCTFail("Modulo attività non disponibile")
        }
        title.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3), title.isHittable { title.tap() }
        let task = "Ripasso di elettronica"
        title.typeText(task + "\n")
        let create = app.buttons["Crea attività"]
        guard create.wait(for: \.isEnabled, toEqual: true, timeout: 10),
              title.value as? String == task,
              create.wait(for: \.isHittable, toEqual: true, timeout: 10) else {
            return XCTFail("Titolo non acquisito o conferma non raggiungibile")
        }
        checkAction(create)
        capture("Conferma")
        create.tap()
        guard create.waitForNonExistence(timeout: 15) else {
            return XCTFail("Il modulo è rimasto aperto dopo Crea attività")
        }
        let today = app.buttons["Oggi"].firstMatch
        guard today.wait(for: \.isHittable, toEqual: true, timeout: 10) else {
            return XCTFail("Oggi non raggiungibile dopo la creazione")
        }
        today.tap()
        let home = app.navigationBars["Oggi"]
        if !home.waitForExistence(timeout: 12), app.navigationBars["Attività"].exists, today.isHittable {
            today.tap()
        }
        guard home.waitForExistence(timeout: 12),
              app.staticTexts[task].waitForExistence(timeout: 10),
              app.buttons["Completa \(task)"].waitForExistence(timeout: 10) else {
            return XCTFail("L’attività creata in Studio non è visibile e completabile in Oggi")
        }
        capture("Oggi")
    }
    func testCollectionWithoutParticipants() {
        let app = launch()
        app.tabBars.buttons["Scuola"].tap()
        app.buttons["Raccolte di classe"].tap()
        app.buttons["Nuova raccolta"].tap()
        let name = app.textFields["Nome raccolta"]
        guard name.waitForExistence(timeout:12), name.wait(for:\.isHittable,toEqual:true,timeout:10) else {
            return XCTFail("Il modulo della raccolta non è pronto")
        }
        name.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout:3) && name.isHittable { name.tap() }
        name.typeText("Gita")
        XCTAssertTrue(app.buttons["Crea raccolta"].wait(for:\.isEnabled,toEqual:true,timeout:8))
        app.buttons["Crea raccolta"].tap()
        app.buttons["Gita"].tap()
        XCTAssertTrue(app.staticTexts["Totale raccolto"].waitForExistence(timeout:3))
        XCTAssertFalse(app.staticTexts["Autorizzazioni ricevute"].exists)
        app.buttons["exportCollection"].tap()
        XCTAssertTrue(app.navigationBars["Esporta resoconto"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["Copia messaggio"].exists)
        XCTAssertFalse(app.switches["reportPeople"].exists)
        app.buttons["PDF"].tap()
        XCTAssertTrue(app.buttons["Salva PDF in File"].waitForExistence(timeout:5))
        app.buttons["Apri anteprima PDF"].tap()
        XCTAssertTrue(app.navigationBars["Anteprima PDF"].waitForExistence(timeout:5))
    }

    // Su iPad le schede flottanti espongono i pulsanti senza un contenitore TabBar.
    private func openTab(_ label: String, title: String, in app: XCUIApplication) {
        let home = app.navigationBars["Oggi"]
        XCTAssertTrue(home.waitForExistence(timeout:20))
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:15))
        button.tap()
        let destination = app.navigationBars[title]
        if !destination.waitForExistence(timeout:12), home.exists, button.isHittable {
            button.tap()
        }
        XCTAssertTrue(destination.waitForExistence(timeout:15))
    }

    func testDocumentPreviewAndImportMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-FRBDocumentTest","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        openTab("Scuola",title:"Scuola",in:app)
        let documents = app.buttons["Documenti"].firstMatch
        XCTAssertTrue(documents.waitForExistence(timeout: 8))
        capture("Servizi")
        if !documents.isHittable { app.swipeUp() }
        documents.tap()
        let row = app.buttons["documents.row"].firstMatch
        guard row.waitForExistence(timeout:10) else { return XCTFail("La foto non appare tra i documenti") }
        row.tap()
        XCTAssertTrue(app.buttons["documents.preview"].waitForExistence(timeout:8))
        XCTAssertEqual(app.textFields["documents.name"].value as? String,"Appunti.png")
        XCTAssertTrue(app.buttons["documents.export"].exists)
        app.navigationBars["Documento"].buttons.firstMatch.tap()
        let menu = app.buttons["documents.import"]
        XCTAssertTrue(menu.waitForExistence(timeout:8))
        menu.tap()
        XCTAssertTrue(app.buttons["Da File"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["Dalla galleria"].exists)
    }

    func testPersonalArchiveWithoutChat() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-FRBCircularTest","-aiEnabled","NO","-stefyLocalContext","NO",
                               "-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        openTab("Circolari",title:"Circolari",in:app)
        let filter = app.segmentedControls.buttons["La mia classe"]
        XCTAssertTrue(filter.waitForExistence(timeout:15))
        XCTAssertTrue(filter.isSelected)
        XCTAssertTrue(app.staticTexts["3C · Informatica"].waitForExistence(timeout:5))
        let count = app.staticTexts["1 risultato"]
        XCTAssertTrue(count.waitForExistence(timeout:12))
        capture("Classe")
        app.segmentedControls.buttons["Tutte"].tap()
        XCTAssertTrue(app.staticTexts["4 circolari in archivio"].waitForExistence(timeout:12))
        capture("Circolari")
        filter.tap()
        XCTAssertTrue(count.waitForExistence(timeout:12))
        let row = app.descendants(matching: .any)["circular.entry"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertLessThan(row.frame.minY - count.frame.maxY, 100, "Spazio eccessivo dopo il conteggio delle circolari")
        row.tap()
        XCTAssertTrue(app.navigationBars["Circolare"].waitForExistence(timeout: 10))
        let message = app.buttons["Messaggio"]
        let summary = app.buttons["Sintesi"]
        checkAction(message)
        checkAction(summary)
        XCTAssertFalse(message.frame.intersects(summary.frame))
        capture("Lettura")
    }

    func testCircularAnswerOffline() {
        let app = XCUIApplication()
        app.launchArguments = ["-FRBUITest","-FRBCircularTest","-aiEnabled","YES","-stefyLocalContext","YES",
                               "-retain","0","-AppleLanguages","(it)","-AppleLocale","it_IT"]
        app.launch()
        openTab("IA",title:"Francesco Redi",in:app)
        let input = app.descendants(matching:.any)["chatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:15))
        input.tap()
        input.typeText("Domani a che ora usciamo?")
        app.buttons["Invia"].tap()
        let source = app.descendants(matching:.any)["chatCircularSource"].firstMatch
        guard source.waitForExistence(timeout:15) else { return XCTFail("Manca la fonte della circolare") }
        let expected = NSPredicate(format:"label CONTAINS '12 marzo 2027' AND label CONTAINS '11:15 per la 3C'")
        XCTAssertTrue(app.staticTexts.containing(expected).firstMatch.exists)
        source.tap()
        XCTAssertTrue(app.navigationBars["Circolare salvata"].waitForExistence(timeout:5))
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
        openTab("IA",title:"Francesco Redi",in:app)
        for label in ["Crea una raccolta di classe","Crea raccolta","Apri raccolta"] {
            let action = app.buttons[label].firstMatch
            guard action.waitForExistence(timeout:15),
                  action.wait(for:\.isHittable,toEqual:true,timeout:10) else {
                return XCTFail("Pulsante non disponibile: \(label)")
            }
            action.tap()
        }
        XCTAssertTrue(app.staticTexts["Totale raccolto"].firstMatch.waitForExistence(timeout:15))
    }

    func testLaunchTime() {
        measure(metrics:[XCTApplicationLaunchMetric()]) { _ = launch() }
    }
}

