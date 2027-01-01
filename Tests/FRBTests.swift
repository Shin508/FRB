import XCTest
import SwiftData
import PDFKit
import UIKit
@testable import FRB

final class FRBTests: XCTestCase {
    func testAccountConfigurationAfterSigning() throws {
        let client = CloudSettings.Client(appID: "1:123:ios:abcd", sender: "123", key: "A" + String(repeating: "0", count: 38))
        let backup = try PropertyListEncoder().encode(client)
        let missing = CloudSettings.Client(appID: "", sender: "", key: "")
        let partial = CloudSettings.Client(appID: client.appID, sender: "456", key: client.key)
        XCTAssertEqual(try client.resolved(backup: nil), client)
        XCTAssertEqual(try client.resolved(backup: Data()), client)
        XCTAssertEqual(try missing.resolved(backup: backup), client)
        XCTAssertEqual(try partial.resolved(backup: backup), client)
        XCTAssertThrowsError(try partial.resolved(backup: Data()))
        XCTAssertThrowsError(try missing.resolved(backup: PropertyListEncoder().encode(partial)))
    }

    @MainActor func testMissingConfigurationIsNotANetworkFailure() {
        let account = CloudAccount()
        do {
            _ = try CloudSettings.Client(appID: "", sender: "", key: "").resolved(backup: nil)
            XCTFail("Configurazione mancante accettata")
        } catch { account.failure(error) }
        XCTAssertFalse(account.offline)
        XCTAssertFalse(account.ready)
        XCTAssertNil(account.school)
        XCTAssertEqual(account.error, CloudSettings.configurationMessage)
        XCTAssertTrue(account.error.contains("Aggiorna FRB"))
    }

    #if DEBUG && FRB_INTEGRATION && targetEnvironment(simulator)
    @MainActor func testFirebaseWithoutWorker() async throws {
        // Only the two local emulators exist in this isolated CI test.
        NSLog("FRB demo · configure")
        try CloudSettings.configure(testing:true)
        let account = CloudAccount()
        account.ready = true
        account.setBackground(true)
        addTeardownBlock { await account.signOut() }
        let address = UUID().uuidString.lowercased()+"@example.org"
        let password = UUID().uuidString+"Aa1"
        account.draft = RegistrationData(first:"Ada",last:"Prova",role:.teacher,accepted:true)
        NSLog("FRB demo · signup")
        try await account.login(address,password,create:true)
        XCTAssertFalse(account.verified)
        let base = "http://127.0.0.1:9099"
        let url = try XCTUnwrap(URL(string:base+"/emulator/v1/projects/demo-frb/oobCodes"))
        let (data,_) = try await URLSession.shared.data(from:url)
        let result = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        let messages = try XCTUnwrap(result?["oobCodes"] as? [[String:Any]])
        let code = try XCTUnwrap(messages.first { $0["email"] as? String == address }?["oobCode"] as? String)
        var confirm = URLRequest(url:try XCTUnwrap(URL(string:base+"/identitytoolkit.googleapis.com/v1/accounts:update?key=demo-frb")))
        confirm.httpMethod = "POST"
        confirm.setValue("application/json",forHTTPHeaderField:"Content-Type")
        confirm.httpBody = try JSONSerialization.data(withJSONObject:["oobCode":code])
        let (_,reply) = try await URLSession.shared.data(for:confirm)
        XCTAssertEqual((reply as? HTTPURLResponse)?.statusCode,200)
        NSLog("FRB demo · verify and submit")
        try await account.verify()
        let uid = try XCTUnwrap(account.user?.id)
        XCTAssertEqual(account.user?.state,"pending")
        XCTAssertFalse(account.admin)
        XCTAssertNil(account.school)
        account.signOut()
        try await Task.sleep(for:.seconds(1.1))
        NSLog("FRB demo · sign back in")
        try await account.login(address,password,create:false)
        XCTAssertEqual(account.user?.id,uid)
        try await account.inbox()
        XCTAssertEqual(account.unread,0)
        // Simulate an approved teacher and an admin post only on the local demo project.
        // Reads go through the iOS SDK with the user's own credentials and actual rules.
        func fixture(_ path: String, _ fields: [String: Any]) async throws {
            let origin = "http://127.0.0.1:8080/v1/projects/demo-frb/databases/(default)/documents/"
            let target = try XCTUnwrap(URL(string: origin + path))
            var request = URLRequest(url: target)
            request.httpMethod = "PATCH"
            request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        try await fixture("users/" + uid + "?updateMask.fieldPaths=state&updateMask.fieldPaths=role", [
            "state": ["stringValue": "active"], "role": ["stringValue": "teacher"]
        ])
        let approved: SchoolStatus = try await account.fetch("state")
        let receiver = try XCTUnwrap(approved.user)
        XCTAssertEqual(receiver.role, .teacher)
        let changeID = UUID().uuidString
        let requestText = try XCTUnwrap(ProfileField.first.message(value: "Anna", reason: "Correzione", current: receiver.first))
        try await SchoolStore.submitCorrection(uid: uid, version: receiver.version, message: requestText, id: changeID)
        do {
            try await SchoolStore.submitCorrection(uid: uid, version: receiver.version - 1, message: requestText, id: UUID().uuidString)
            XCTFail("Richiesta accettata su una versione obsoleta")
        } catch is FRBError {}
        // A second device has no local profile photo. Recover only by UID and server version.
        let crop = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).pngData { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        let jpeg = try ProfilePhoto.forAccount(crop)
        let version = try await SchoolStore.savePhoto(uid: uid, jpeg: jpeg, expected: nil)
        let fromServer: SchoolStatus = try await account.fetch("state")
        XCTAssertEqual(fromServer.user?.photoVersion, version)
        let fetched = try await SchoolStore.photo(uid: uid, version: version)
        XCTAssertEqual(fetched, jpeg)
        let exported = try await account.request("export")
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let tickets = try XCTUnwrap(archive["tickets"] as? [[String:Any]])
        XCTAssertEqual(tickets.count, 1)
        XCTAssertEqual(tickets.first?["id"] as? String, changeID)
        XCTAssertEqual(tickets.first?["body"] as? String, requestText)
        XCTAssertEqual(tickets.first?["topic"] as? String, "Dati personali")
        XCTAssertEqual(fromServer.user?.first, receiver.first)
        XCTAssertEqual(archive["profilePhotoJPEG"] as? String, jpeg.base64EncodedString())
        do {
            _ = try await SchoolStore.savePhoto(uid: uid, jpeg: jpeg, expected: nil)
            XCTFail("Modifica concorrente accettata")
        } catch is FRBError {}
        let removed = try await SchoolStore.savePhoto(uid: uid, jpeg: nil, expected: version)
        XCTAssertEqual(removed, "")
        let withoutPhoto: SchoolStatus = try await account.fetch("state")
        XCTAssertEqual(withoutPhoto.user?.photoVersion, "")
        _ = try await SchoolStore.savePhoto(uid: uid, jpeg: jpeg, expected: removed)
        let messageID = UUID().uuidString
        let routing: [String: Any] = [
            "status": ["stringValue": "published"], "priority": ["stringValue": "Urgente"],
            "audience": ["stringValue": "uid:" + uid], "start": ["integerValue": "1"], "end": ["integerValue": "0"]
        ]
        try await fixture("dispatch/" + messageID, routing)
        var bulletin = routing
        bulletin["title"] = ["stringValue": "Prova di consegna"]
        bulletin["body"] = ["stringValue": "Solo emulatore"]
        try await fixture("bulletins/" + messageID, bulletin)
        let delivered = try await SchoolStore.portalMail(for: receiver, urgentOnly: true)
        XCTAssertEqual(delivered.first?.id, messageID)
        XCTAssertEqual(delivered.first?.body, "Solo emulatore")
        // Il profilo viene bloccato durante la sessione. La lettura separata
        // dell'avviso deve funzionare senza una seconda autenticazione.
        let blocked = ISO8601DateFormatter().string(from: Date.now)
        try await fixture("suspensionNotices/" + uid, [
            "reason": ["stringValue": "Prova di sospensione"], "created": ["timestampValue": blocked],
            "validAfter": ["nullValue": NSNull()]
        ])
        try await fixture("users/" + uid + "?updateMask.fieldPaths=state&updateMask.fieldPaths=reason&updateMask.fieldPaths=blockedAt", [
            "state": ["stringValue": "suspended"], "reason": ["stringValue": "Prova di sospensione"],
            "blockedAt": ["timestampValue": blocked]
        ])
        try await account.refresh()
        XCTAssertTrue(account.signedIn)
        XCTAssertNil(account.user)
        XCTAssertNil(account.school)
        XCTAssertEqual(account.suspensionReason, "Prova di sospensione")
        // Simula anche la sessione successiva al blocco, poi verifica la pulizia.
        try await fixture("users/" + uid + "?updateMask.fieldPaths=blockedAt", [
            "blockedAt": ["timestampValue": "2020-01-01T00:00:00Z"]
        ])
        try await account.refresh()
        XCTAssertNil(account.suspensionReason)
        XCTAssertEqual(account.user?.reason, "Prova di sospensione")
        XCTAssertEqual(AccessStage.resolve(verified: account.verified, migration: account.migration,
                                           status: account.status, editing: false), .suspended)
        XCTAssertNil(account.school)
        NSLog("FRB demo · remove")
        try await SchoolStore.remove(uid:uid)
        try await account.refresh()
        XCTAssertEqual(account.user?.state,"deleted")
    }
    #endif

    func testDirectorySkipsDeletedProfilesWithoutLosingCursor() throws {
        let deleted: SchoolStore.Fields = ["id":"removed","state":"deleted","updated":1]
        let active: SchoolStore.Fields = ["id":"active","state":"active"]
        let page = SchoolStore.pageResult([deleted,active],size:1,directory:true)
        XCTAssertEqual(page["cursor"] as? String,"removed")
        let data = try JSONSerialization.data(withJSONObject:try XCTUnwrap(page["items"]))
        XCTAssertTrue(try JSONDecoder().decode([SchoolUser].self,from:data).isEmpty)
        let last = SchoolStore.pageResult([active,deleted],size:2,directory:true)
        XCTAssertEqual(last["cursor"] as? String,"")
        XCTAssertEqual((last["items"] as? [SchoolStore.Fields])?.count,1)
    }

    func testPortalWindowAndLinks() {
        XCTAssertFalse(PortalOptions.inWindow(99, start: 100, end: 200))
        XCTAssertTrue(PortalOptions.inWindow(100, start: 100, end: 200))
        XCTAssertFalse(PortalOptions.inWindow(200, start: 100, end: 200))
        XCTAssertTrue(PortalOptions.inWindow(201, start: 100, end: 0))
        XCTAssertNil(PortalOptions.safeLink("javascript:alert(1)"))
        XCTAssertNil(PortalOptions.safeLink("https://a:b@example.org"))
        XCTAssertNotNil(PortalOptions.safeLink("https://example.org"))
    }

    func testDirectRegistrationAndDecision() throws {
        let data = SchoolStore.registration(["first":" A ", "last":"B","requested":"student","site":"Belpasso",
            "section":"2A","track":"ITIS","privacy":6,"password":"excluded","role":"admin"],
            email:"test@example.invalid",previous:nil,operation:"example")
        XCTAssertNil(data["password"])
        XCTAssertEqual(data["first"] as? String,"A")
        XCTAssertEqual(data["role"] as? String,"student")
        XCTAssertEqual(data["classes"] as? [String],[])
        XCTAssertEqual(data["authorized"] as? Bool,false)
        let groups = ["Belpasso|2A|ITIS","Paternò|2A|ITIS"]
        let decision: [String:Any] = ["version":1,"operation":"example","action":"assign","role":"teacher","classes":groups]
        let changes = try SchoolStore.decision(decision,previous:data)
        XCTAssertEqual(changes["classes"] as? [String],groups)
        XCTAssertEqual(changes["version"] as? Int,2)
        XCTAssertThrowsError(try SchoolStore.decision(decision,previous:changes))
    }

    @MainActor func testCloudRegistrationValidation() {
        XCTAssertFalse(SchoolRole.publicChoices.contains(.admin))
        XCTAssertFalse(CloudAccount.strong("Troppo1"))
        XCTAssertFalse(CloudAccount.strong("solominuscole123"))
        XCTAssertTrue(CloudAccount.strong("UnaFraseDiProva123"))
        var draft = RegistrationData(first:"Ada", last:"Prova", accepted:true)
        XCTAssertFalse(draft.valid)
        draft.role = .teacher
        draft.section = "3C"
        XCTAssertTrue(draft.valid)
        XCTAssertEqual(draft.payload["section"] as? String,"")
        XCTAssertNil(draft.payload["password"])
        draft.role = .representative
        draft.site = "Paternò"
        draft.track = "Informatica"
        XCTAssertTrue(draft.valid)
        draft.section = " 3c "
        XCTAssertTrue(draft.valid)
        XCTAssertEqual(draft.payload["section"] as? String, "3C")
        draft.first = "   "
        XCTAssertFalse(draft.validNames)
        draft.first = String(repeating: "A", count: 81)
        XCTAssertFalse(draft.valid)
        draft.first = "Ada"
        draft.section = "6A"
        XCTAssertFalse(draft.validSection)
        draft.section = "3C"
        draft.accepted = false
        XCTAssertFalse(draft.valid)
    }

    func testRecoveryRequiresPasswordResetLink() {
        let link = "https://example.invalid/action?mode=resetPassword&oobCode="
        XCTAssertNil(RecoveryLink.code(in: link))
        XCTAssertNil(RecoveryLink.code(in: link + "%20"))
        XCTAssertNil(RecoveryLink.code(in: "https://example.invalid/?mode=verifyEmail&oobCode=sample"))
        XCTAssertEqual(RecoveryLink.code(in: " \n" + link + "sample&lang=it\n"), "sample")
    }

    func testSuspensionTakesPriorityOverMaintenanceAndEdits() {
        func stage(_ state: String, paused: Bool = false) -> AccessStage {
            let user = SchoolUser(id: "fixture", first: "", last: "", email: "", state: state, reason: "",
                                  site: "", section: "", track: "", requested: .student, role: .student,
                                  classes: [], material: false, authorized: nil, version: 1, created: 0)
            let status = SchoolStatus(user: user, admin: false, boards: false, paused: paused,
                                      maintenance: paused, portal: nil, readOnly: false, notices: [], revision: "")
            return AccessStage.resolve(verified: true, migration: false, status: status, editing: true)
        }
        XCTAssertEqual(stage("suspended"), .suspended)
        XCTAssertEqual(stage("suspended", paused: true), .suspended)
        XCTAssertEqual(stage("active", paused: true), .maintenance)
        XCTAssertEqual(stage("pending"), .profile)
        XCTAssertEqual(stage("deleted"), .profile)
        XCTAssertEqual(stage("correction"), .complete)
        XCTAssertEqual(AccessStage.resolve(verified: true, migration: false, status: nil, editing: false), .retry)
    }

    @MainActor func testPrivateArchiveMigrationAndIsolation() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let marker = root.appendingPathComponent("owner")
        let one = FRBSpace.key("one"), two = FRBSpace.key("two")
        XCTAssertNil(try FRBSpace.owner(at:marker))
        try FRBSpace.bind(one,at:marker)
        XCTAssertThrowsError(try FRBSpace.bind(two,at:marker))
        XCTAssertEqual(try FRBSpace.owner(at:marker),one)
        let a = FRBSpace.storageDomain(bundle:"test",scope:one)
        let b = FRBSpace.storageDomain(bundle:"test",scope:two)
        XCTAssertEqual(FRBSpace.storageDomain(bundle:"test",scope:"legacy"),"test")
        XCTAssertNotEqual(a,b)
        let prefs = try XCTUnwrap(UserDefaults(suiteName:a))
        let other = try XCTUnwrap(UserDefaults(suiteName:b))
        defer { prefs.removePersistentDomain(forName:a); other.removePersistentDomain(forName:b) }
        prefs.set("mail@example.org",forKey:"gmail.address")
        XCTAssertTrue(MailAccount.stored(in:other).isEmpty)
        let first = try FRBSpace.container(legacy:false,directory:root.appendingPathComponent(a))
        let second = try FRBSpace.container(legacy:false,directory:root.appendingPathComponent(b))
        first.mainContext.insert(Lesson("Test",day:2,start:480,end:540))
        try first.mainContext.save()
        XCTAssertEqual(try first.mainContext.fetchCount(FetchDescriptor<Lesson>()),1)
        XCTAssertEqual(try second.mainContext.fetchCount(FetchDescriptor<Lesson>()),0)
    }

    func testAccountStorageKeysAreStableAndIsolated() {
        XCTAssertEqual(FRBSpace.key("one"),FRBSpace.key("one"))
        XCTAssertNotEqual(FRBSpace.key("one"),FRBSpace.key("two"))
        XCTAssertFalse(FRBSpace.key("../../").contains("/"))
    }

    @MainActor func testWidgetsOnlyShareOpenItemsAndAggregateProgress() throws {
        let open = CollectionBook("Teatro",source:"privato")
        open.notes = "privato"
        open.due = Date(timeIntervalSince1970:5000)
        open.kind = .form
        let first = Participant("privato")
        first.form = DeliveryStatus.received.rawValue
        let second = Participant("privato")
        open.people = [first,second]
        let undated = CollectionBook("Museo",source:"")
        let closed = CollectionBook("Chiusa",source:"")
        closed.closed = true
        let rows = WidgetSharing.books([undated,closed,open])
        XCTAssertEqual(rows.map(\.title),["Teatro","Museo"])
        XCTAssertEqual(rows.first?.completed,1)
        XCTAssertEqual(rows.first?.total,2)
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(rows),as:UTF8.self).contains("privato"))
        second.form = DeliveryStatus.exempt.rawValue
        XCTAssertTrue(WidgetSharing.books([open]).isEmpty)

        let tasks = (1...8).map { Assignment("Compito \($0)",due:Date(timeIntervalSince1970:Double($0))) }
        tasks[0].done = true
        tasks[1].notes = "privato"
        tasks[1].subject = "Storia"
        let pending = WidgetSharing.tasks(Array(tasks.reversed()))
        XCTAssertEqual(pending.count,5)
        XCTAssertEqual(pending.first?.title,"Compito 2")
        XCTAssertEqual(pending.first?.detail,"Storia")
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(pending),as:UTF8.self).contains("privato"))
    }

    func testWidgetReplacesLegacyWeekAndRemovesDisabledSections() throws {
        let name = "test.widget." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { store.removePersistentDomain(forName:name) }
        store.set(Data([0]),forKey:"week")
        store.set(Data([0]),forKey:"FRB.widget.v1")
        XCTAssertTrue(WidgetData.removeLegacyCopies(from:store))
        XCTAssertNil(store.object(forKey:"week"))
        XCTAssertNil(store.object(forKey:"FRB.widget.v1"))
        let folder = URL.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        var state = WidgetSnapshot(theme:"Scuro")
        state.week = [WeekLesson(day:2,minutes:480,subject:"Italiano")]
        XCTAssertTrue(try WidgetData.replace(state,in:folder))
        XCTAssertEqual(WidgetData.read(from:folder),state)
        XCTAssertNil(WidgetData.lastRead(in:folder))
        XCTAssertEqual(WidgetData.read(from:folder,confirm:true),state)
        XCTAssertNotNil(WidgetData.lastRead(in:folder))
        XCTAssertFalse(try WidgetData.replace(state,in:folder))
        XCTAssertNil(state.items(for:.agenda,at:.now))
        state.agenda = []
        state.week = nil
        XCTAssertTrue(try WidgetData.replace(state,in:folder))
        XCTAssertNil(WidgetData.lastRead(in:folder))
        XCTAssertNil(WidgetData.read(from:folder)?.week)
        XCTAssertEqual(WidgetData.read(from:folder)?.agenda,[])
        XCTAssertTrue(try WidgetData.replace(nil,in:folder))
        XCTAssertNil(WidgetData.read(from:folder))
        XCTAssertFalse(try WidgetData.replace(nil,in:folder))
        XCTAssertFalse(try WidgetData.replace(state,in:nil))
    }

    func testWidgetGroupAfterResigning() {
        let base = "group.it.example.school"
        let signed = base + ".TEAM"
        XCTAssertEqual(WidgetData.groupCandidates(original:base,remapped:["group.other",signed,signed],
                                                   appID:"it.example.school.TEAM"),[base,signed])
        XCTAssertEqual(WidgetData.groupCandidates(original:base,remapped:[],appID:"it.new.school"),
                       [base,"group.it.new.school"])
        XCTAssertTrue(WidgetData.groupCandidates(original:"",remapped:[signed],appID:nil).isEmpty)
    }

    func testIndependentWidgetOnlyOpensPublicSchoolArticles() {
        let link = "https://www.isfrancescoredi.edu.it/circolare/42-museo/"
        let item = WidgetItem(title:"Museo",source:link,publicFeed:true)
        let empty = WidgetSnapshot()
        XCTAssertEqual(empty.circularSource(for:item.destination(in:.circulars)),link)
        for invalid in ["https://example.org/circolare/42/",link+"allegato/",link+"?a=1",
                        "http://www.isfrancescoredi.edu.it/circolare/42/","https://www.isfrancescoredi.edu.it/"] {
            let other = WidgetItem(title:"Test",source:invalid,publicFeed:true)
            XCTAssertNil(empty.circularSource(for:other.destination(in:.circulars)))
        }
    }

    func testWidgetTimelineDropsPastEventsAndKeepsReminders() throws {
        let start = WidgetData.calendar.startOfDay(for:.now)
        let event = WidgetItem(title:"Evento",date:start.addingTimeInterval(600),end:start.addingTimeInterval(1200))
        let reminder = WidgetItem(title:"Promemoria",date:start.addingTimeInterval(600),reminder:true)
        var state = WidgetSnapshot()
        state.agenda = [event,reminder]
        let dates = state.timelineDates(from:start,for:.agenda)
        XCTAssertEqual(dates.count,4)
        XCTAssertEqual(dates[1],event.date)
        XCTAssertEqual(dates[2],event.end)
        XCTAssertEqual(dates.last,WidgetData.calendar.date(byAdding:.day,value:1,to:start))
        XCTAssertEqual(state.items(for:.agenda,at:try XCTUnwrap(event.end)),[reminder])
        XCTAssertEqual(event.destination(in:.agenda).host,"agenda")
        XCTAssertEqual(reminder.destination(in:.agenda).host,"promemoria")
    }

    func testWidgetTimetableAcrossWeekendAndDaylightSaving() throws {
        let c = WidgetData.calendar
        let friday = try XCTUnwrap(c.date(from:DateComponents(year:2026,month:3,day:27,hour:15)))
        let week = [WeekLesson(day:2,minutes:540,subject:"Storia"),WeekLesson(day:2,minutes:480,subject:"Fisica")]
        let (date, rows) = try XCTUnwrap(WidgetData.next(friday,week:week))
        XCTAssertEqual(c.component(.day,from:date),30)
        XCTAssertEqual(c.component(.hour,from:date),0)
        XCTAssertEqual(rows.map(\.subject),["Fisica","Storia"])
        XCTAssertNil(WidgetData.next(friday,week:[]))
    }

    @MainActor func testWidgetCircularLinksOnlyResolveSharedSources() throws {
        let source = try XCTUnwrap(URL(string:"https://scuola.example/avviso?a=1&b=2"))
        let item = Bulletin(url:source,title:"42 – Museo",published:"2026-03-28",description:"privato",
                            body:"privato",revision:"",attachments:[])
        var state = WidgetSnapshot()
        state.circulars = WidgetSharing.circulars([try SavedBulletin(item)])
        let row = try XCTUnwrap(state.circulars?.first)
        XCTAssertEqual(row.detail,"28 marzo 2026")
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(state),as:UTF8.self).contains("privato"))
        let url = row.destination(in:.circulars)
        XCTAssertEqual(state.circularSource(for:url),source.absoluteString)
        XCTAssertNil(state.circularSource(for:WidgetSection.books.url))
        XCTAssertNil(WidgetSnapshot().circularSource(for:url))
    }

    @MainActor func testWelcomeUsesLongVersionOnlyOnFirstOpening() throws {
        let account = try LocalAccount(email:"",details:ProfileDetails(firstName:"Test"))
        XCTAssertEqual(WelcomeStyle.opening(shown:false,notice:0,state:.registration),.first)
        XCTAssertEqual(WelcomeStyle.opening(shown:true,notice:0,state:.registration),.returning)
        XCTAssertEqual(WelcomeStyle.opening(shown:false,notice:1,state:.registration),.returning)
        XCTAssertEqual(WelcomeStyle.opening(shown:false,notice:0,state:.active(account)),.returning)
        XCTAssertEqual(WelcomeStyle.opening(shown:true,notice:3,state:.active(account)),.returning)
        XCTAssertEqual(WelcomeStyle.opening(shown:false,notice:0,state:.unavailable),.returning)
        for still in [true,false] {
            let first = WelcomeStyle.first.timing(still:still)
            let next = WelcomeStyle.returning.timing(still:still)
            XCTAssertEqual(first.start + first.reveal + first.hold + first.fade,4000)
            XCTAssertEqual(next.start + next.reveal + next.hold + next.fade,2800)
            XCTAssertGreaterThan(first.hold,next.hold)
            XCTAssertGreaterThan(next.hold,0)
        }
    }

    func testAccountValidation() throws {
        let details = ProfileDetails(firstName: "  Anna ", lastName: "D’Angelo", schoolClass: " 4 B ")
        let account = try LocalAccount(email: " anna.rossi+classe@liceo.scuola.it ", details: details)
        XCTAssertEqual(account.email, "anna.rossi+classe@liceo.scuola.it")
        XCTAssertEqual(account.details.firstName, "Anna")
        XCTAssertEqual(account.details.schoolClass, "4 B")
        XCTAssertEqual(account.details.initials, "AD")
        for invalid in ["a", "@scuola.it", "a@scuola", ".a@scuola.it", "a..b@scuola.it", "a@scuola..it",
                        "a b@scuola.it", "a@@scuola.it", "a@-scuola.it", "a@scuola-.it", "a@scuola.1"] {
            XCTAssertThrowsError(try LocalAccount(email: invalid, details: details), invalid)
        }
        let minimal = try LocalAccount(email: "", details: ProfileDetails(firstName: "A"))
        XCTAssertEqual(minimal.details.initials, "A")
        XCTAssertThrowsError(try LocalAccount(email: "", details: ProfileDetails(firstName: "  ")))
        XCTAssertThrowsError(try ProfileDetails(firstName: "A\nB").validated())
        XCTAssertNoThrow(try ProfileDetails(firstName:"A",schoolClass:"Terza C Informatica e Telecomunicazioni").validated())
        XCTAssertThrowsError(try ProfileDetails(firstName: "A", schoolClass: String(repeating: "a", count: 65)).validated())
    }

    @MainActor func testSiteMigrationAndEditing() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let legacy: [String:Any] = ["email":"", "tutorialStep":4,
            "details":["firstName":"Ada","lastName":"","schoolClass":"3C"]]
        try PropertyListSerialization.data(fromPropertyList:legacy,format:.binary,options:0).write(to:file)
        let session = AccountSession(file:file)
        guard case .active(let account) = session.state else { return XCTFail("Profilo precedente non letto") }
        XCTAssertNil(account.details.site)
        var details = account.details
        for site in SchoolSite.allCases {
            details.site = site
            try session.update(details)
            let reopened = AccountSession(file:file)
            XCTAssertEqual(reopened.student?.site,site)
            XCTAssertEqual(reopened.schoolClass,"3C")
            guard case .active(let stored) = reopened.state else { return XCTFail() }
            XCTAssertEqual(stored.tutorialStep,4)
        }
        details.schoolClass = "III C RAM Elettronica"
        try session.update(details)
        XCTAssertEqual(AccountSession(file:file).student?.label,"3C · Elettronica · Paternò")
        details.schoolClass = "3C"
        details.site = nil
        try session.update(details)
        XCTAssertEqual(AccountSession(file:file).state,.active(account))
    }

    @MainActor func testLeastPrivilegeForGmail() throws {
        XCTAssertEqual(GmailSession.scopes(allowSending: false), ["https://www.googleapis.com/auth/gmail.readonly"])
        XCTAssertTrue(GmailSession.scopes(allowSending: true).contains("https://www.googleapis.com/auth/gmail.send"))
        let old = Data(#"{"id":"legacy","address":"a@example.org"}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(MailAccount.self, from: old).canSend)
        let account = MailAccount(id: "one", address: "a@example.org", sendGranted: false)
        XCTAssertFalse(try JSONDecoder().decode(MailAccount.self, from: JSONEncoder().encode(account)).canSend)
    }

    @MainActor func testExpiryAndSessionOnly() throws {
        let container = try ModelContainer(for: ChatLine.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let db = container.mainContext
        let now = Date.now
        for age in [0, 6, 8, 31] {
            let line = ChatLine("user", String(age))
            line.date = now.addingTimeInterval(-Double(age) * 86400)
            db.insert(line)
        }
        try db.save()
        for (days, count) in [(30, 3), (7, 2), (0, 0)] {
            try LocalData.pruneChats(db, days: days, now: now)
            XCTAssertEqual(try db.fetchCount(FetchDescriptor<ChatLine>()), count)
        }
    }

    @MainActor func testReportDefaultsToTotals() throws {
        let book = CollectionBook("Viaggio", source: "")
        book.people = [Participant("PrivateAlias")]
        book.people.first?.notes = "PrivateNotes"
        let report = CollectionReport(book:book)
        XCTAssertTrue(report.entries.isEmpty)
        XCTAssertFalse(report.message.contains("PrivateAlias"))
        let pdf = try XCTUnwrap(PDFDocument(data:report.pdf()))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Viaggio"))
        XCTAssertFalse(text.contains("PrivateAlias"))
        XCTAssertFalse(text.contains("PrivateNotes"))
    }

    @MainActor func testOutstandingByRequirementAndExport() {
        let book = CollectionBook("Uscita",source:"")
        let a = Participant("Anna")
        book.people = [a]
        book.cents = 1200
        book.unassignedCents = 300
        book.unassignedForms = 1
        a.notes = "MaiCondividere"
        for kind in CollectionKind.allCases {
            book.kind = kind
            for payment in DeliveryStatus.allCases {
                for form in DeliveryStatus.allCases {
                    a.payment = payment.rawValue
                    a.form = form.rawValue
                    let needsPayment = kind != .form && payment != .received && payment != .exempt
                    let needsForm = kind != .payment && form != .received && form != .exempt
                    XCTAssertEqual(book.complete(a),!(needsPayment || needsForm))
                    let report = CollectionReport(book:book,includePeople:true)
                    XCTAssertEqual(report.entries.first?.outstanding,needsPayment || needsForm)
                    XCTAssertEqual(report.columns,kind.requirements)
                    XCTAssertTrue(report.message.contains("Anna"))
                    XCTAssertFalse(report.message.contains("MaiCondividere"))
                    if kind == .payment { XCTAssertFalse(report.message.contains("Autorizzazione")) }
                    if kind == .form { XCTAssertFalse(report.message.contains("Quota")) }
                }
            }
        }
        book.kind = .both
        a.payment = "Completato"
        a.form = "Mancante"
        XCTAssertEqual(book.collected,1500)
        XCTAssertEqual(book.receivedForms,1)
        let report = CollectionReport(book:book,includePeople:true)
        XCTAssertTrue(report.message.contains("Quota versata"))
        XCTAssertTrue(report.message.contains("Autorizzazione non consegnata"))
        XCTAssertTrue(report.message.contains("Autorizzazioni in sospeso · 1"))
    }

    @MainActor func testLongReportHasRepeatedHeadersAndAllParticipants() throws {
        let book = CollectionBook("Visita didattica",source:"")
        book.people = (1...72).map { Participant(String(format:"Socio%03d",$0)) }
        book.people.append(Participant(String(repeating:"Nome molto lungo ",count:160) + "FineNome"))
        book.people.first?.notes = "PrivateNotes"
        let report = CollectionReport(book:book,includePeople:true)
        let pdf = try XCTUnwrap(PDFDocument(data:report.pdf()))
        XCTAssertGreaterThan(pdf.pageCount,2)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertFalse(text.contains("PrivateNotes"))
        XCTAssertTrue(text.contains("FineNome"))
        for i in 1...72 { XCTAssertTrue(text.contains(String(format:"Socio%03d",i))) }
        for i in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at:i)?.string)
            XCTAssertTrue(page.contains("Partecipante"))
            XCTAssertTrue(page.contains("Autorizzazione"))
        }
    }

    func testRemoveModelKeepsOtherFiles() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:folder) }
        let files = ["model.gguf", "model.part", "model.resume", "previous.gguf"].map {
            folder.appendingPathComponent($0)
        }
        let archive = folder.appendingPathComponent("archive.json")
        for url in files + [archive] { try Data([1,2,3]).write(to:url) }
        try LegacyDownloads.removeFiles(in:folder)
        try LegacyDownloads.removeFiles(in:folder)
        for url in files { XCTAssertFalse(fm.fileExists(atPath:url.path)) }
        XCTAssertEqual(try Data(contentsOf:archive),Data([1,2,3]))
    }

    @MainActor func testAccountLifecycle() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = AccountSession(file: file)
        XCTAssertEqual(session.state, .registration)
        let email = "anna@example.org"
        let details = ProfileDetails(firstName: "Anna", lastName: "Verdi", schoolClass: "3C", photo: Data([1, 2]))
        var expected = try LocalAccount(email: email, details: details)
        try session.register(email: email, details: details)
        XCTAssertEqual(session.state, .active(expected))
        XCTAssertThrowsError(try session.register(email: "other@example.org", details: details))
        try session.setTutorialStep(3)
        expected.tutorialStep = 3
        let reopened = AccountSession(file: file)
        XCTAssertEqual(reopened.state, .active(expected))
        try reopened.setTutorialStep(nil)
        expected.tutorialStep = nil
        expected.details = ProfileDetails(firstName: "Anita", lastName: "Rossi", schoolClass: "4B")
        try reopened.update(expected.details)
        XCTAssertEqual(AccountSession(file: file).state, .active(expected))
        try reopened.update(expected.details, email: "")
        guard case .active(let edited) = reopened.state else { return XCTFail() }
        XCTAssertEqual(edited.email, "")
        XCTAssertNil(edited.tutorialStep)
        try reopened.signOut()
        XCTAssertEqual(reopened.state, .signingOut)
        XCTAssertEqual(AccountSession(file: file).state, .registration)
        reopened.finishSignOut()
        try reopened.register(email: "nuovo@example.org", details: expected.details)
        guard case .active(let new) = reopened.state else { return XCTFail("Profilo assente") }
        XCTAssertEqual(new.tutorialStep, 0)
        XCTAssertEqual(new.email, "nuovo@example.org")
        XCTAssertNil(new.details.photo)
    }

    @MainActor func testUnreadableProfileIsNotOverwritten() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let invalid = Data([0, 1, 2])
        try invalid.write(to: file)
        let session = AccountSession(file: file)
        XCTAssertEqual(session.state, .unavailable)
        let details = ProfileDetails(firstName: "Ada", lastName: "Rossi", schoolClass: "2A")
        XCTAssertThrowsError(try session.register(email: "ada@example.org", details: details))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testProtectedProfileRequests() {
        let cases: [(ProfileField, String, String)] = [
            (.first,"Anna"," "), (.last,"Rossi","A\nB"), (.email,"anna@example.org","anna@"),
            (.section,"3c","6F"), (.site,"Paternò","Roma"), (.track,"Liceo","Altro")
        ]
        XCTAssertEqual(cases.count, ProfileField.allCases.count)
        for (field, valid, invalid) in cases {
            XCTAssertNotNil(field.message(value: valid, reason: "Correzione", current: ""))
            XCTAssertNil(field.message(value: invalid, reason: "Correzione", current: ""))
            XCTAssertNil(field.message(value: valid, reason: "Correzione", current: valid))
            XCTAssertNil(field.message(value: valid, reason: " \n ", current: ""))
            XCTAssertNil(field.message(value: valid, reason: String(repeating: "à", count: 801), current: ""))
        }
        XCTAssertEqual(ProfileField.section.normalized(" 3c "), "3C")
    }

    @MainActor func testVerifiedIdentityReplacesLocalOverridesWithoutLosingPhoto() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = AccountSession(file: url)
        try session.register(email: "", details: ProfileDetails(firstName: "Alias", schoolClass: "1A"))
        try session.setTutorialStep(nil)
        try session.applyPhoto(Data([1, 2]), version: "foto")
        let user = SchoolUser(id:"u", first:"Ada", last:"Rossi", email:"ada@example.org", state:"active",
            reason:"", site:"Belpasso", section:"4B", track:"Liceo", requested:.student, role:.student,
            classes:[], material:false, authorized:false, version:2, created:0)
        try session.syncIdentity(user)
        let saved = try XCTUnwrap(AccountSession(file: url).profile)
        XCTAssertEqual(saved.details.firstName, "Ada")
        XCTAssertEqual(saved.email, user.email)
        XCTAssertEqual(saved.details.schoolClass, "4B Liceo")
        XCTAssertEqual(saved.details.site, .belpasso)
        XCTAssertEqual(saved.photoVersion, "foto")
        XCTAssertEqual(saved.details.photo, Data([1, 2]))
        XCTAssertNil(saved.tutorialStep)
    }

    @MainActor func testAccountPhotoCacheAcrossDevices() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let local = AccountSession(file: url)
        try local.register(email: "", details: ProfileDetails(firstName: "Ada", photo: Data([1])))
        try local.setTutorialStep(4)
        XCTAssertNil(AccountSession(file: url).profile?.photoVersion)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 620, height: 620)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 620, height: 620))
        }
        let data = try ProfilePhoto.forAccount(image)
        XCTAssertTrue(ProfilePhoto.validAccountJPEG(data))
        XCTAssertLessThanOrEqual(data.count, 65536)
        XCTAssertFalse(ProfilePhoto.validAccountJPEG(image))
        XCTAssertFalse(ProfilePhoto.validAccountJPEG(Data(repeating: 0, count: 65537)))
        XCTAssertThrowsError(try ProfilePhoto.forAccount(Data()))
        try local.applyPhoto(data, version: "v1")
        let reopened = AccountSession(file: url)
        var details = try XCTUnwrap(reopened.profile?.details)
        XCTAssertEqual(details.photo, data)
        details.firstName = "Alias"
        try reopened.update(details)
        XCTAssertEqual(reopened.profile?.photoVersion, "v1")
        try reopened.applyPhoto(nil, version: "")
        let result = try XCTUnwrap(AccountSession(file: url).profile)
        XCTAssertNil(result.details.photo)
        XCTAssertEqual(result.photoVersion, "")
        XCTAssertEqual(result.tutorialStep, 4)
        XCTAssertEqual(result.details.firstName, "Alias")
    }

    func testProfileCrop() throws {
        XCTAssertThrowsError(try ProfilePhoto(data: Data()))
        let source = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 360)).pngData { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 720, height: 360))
        }
        let photo = try ProfilePhoto(data: source)
        let crop = PhotoCrop()
        let image = try XCTUnwrap(UIImage(data: photo.jpeg(crop: crop)))
        XCTAssertEqual(image.size, CGSize(width: 512, height: 512))
        let size = CGSize(width: 720, height: 360)
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 180, y: 0, width: 360, height: 360))
        let shifted = crop.adjusted(in: size, zoom: 2, drag: CGSize(width: 50, height: -30), diameter: 300)
        XCTAssertEqual(shifted.rect(in: size), CGRect(x: 240, y: 108, width: 180, height: 180))
        for sample in [size, CGSize(width: 251, height: 767), CGSize(width: 1024, height: 1024)] {
            for zoom: CGFloat in [0.2, 1, 2.5, 5, 20] {
                for distance: CGFloat in [-2000, 0, 2000] {
                    let drag = CGSize(width: distance, height: -distance)
                    let result = crop.adjusted(in: sample, zoom: zoom, drag: drag, diameter: 200)
                    let rect = result.rect(in: sample)
                    XCTAssertTrue(CGRect(origin: .zero, size: sample).contains(rect))
                    XCTAssertEqual(rect.width, rect.height)
                    XCTAssertTrue((1...5).contains(result.zoom))
                }
            }
        }
    }

    func testTourCoversAllSections() {
        XCTAssertEqual(Set(TourStep.allCases.map(\.tab)), Set(MainTab.allCases))
        XCTAssertEqual(TourStep.mail.tab, .today)
        for step in [TourStep.tasks, .agenda, .timetable] { XCTAssertEqual(step.tab, .study) }
        XCTAssertEqual(TourStep.allCases.map(\.rawValue), Array(0..<TourStep.allCases.count))
        XCTAssertEqual(TourStep.allCases.last, .profile)
        XCTAssertEqual(Set(TourStep.allCases.map { $0.example.action }).count, 12)
        let draft = AgendaDraft.parse(TourStep.assistant.example.prompt, now: .now)
        XCTAssertEqual(draft?.title, "portare il modulo")
    }

    func testTourLayoutWithSplitViewAndClippedTargets() {
        let bounds = CGRect(x: 360, y: 40, width: 340, height: 680)
        let top = TourLayout(bounds: bounds, target: CGRect(x: 370, y: 60, width: 300, height: 160))
        XCTAssertFalse(top.above)
        XCTAssertEqual(top.hole, CGRect(x: 6, y: 16, width: 308, height: 168))
        XCTAssertLessThan(top.height, bounds.height - top.hole.maxY)
        let bottom = TourLayout(bounds: bounds, target: CGRect(x: 410, y: 670, width: 70, height: 64))
        XCTAssertTrue(bottom.above)
        XCTAssertEqual(bottom.hole.maxY, 684)
        XCTAssertLessThan(bottom.height, bottom.hole.minY)
        XCTAssertTrue(TourLayout(bounds: bounds, target: nil).hole.isEmpty)
        XCTAssertTrue(TourLayout(bounds: bounds, target: CGRect(x: 20, y: 60, width: 70, height: 64)).hole.isEmpty)
    }

    func testLocalAgendaRequests() throws {
        let calendar = SchoolTime.calendar
        let now = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:12,day:12,hour:15)))
        let expected = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:12,day:13,hour:8,minute:15)))
        let reminder = AgendaDraft(kind:.reminder,title:"portare il modulo",date:expected)
        XCTAssertEqual(LocalRequest.parse("Ricordami domani alle 8:15 di portare il modulo",now:now),.agenda(reminder))
        XCTAssertEqual(LocalRequest.parse("Puoi crearmi un promemoria per portare il modulo alle 8.15?",now:now),.agenda(reminder))
        XCTAssertEqual(AgendaDraft.parse("Crea un promemoria",now:now)?.kind,.reminder)
        XCTAssertEqual(AgendaDraft.parse("Aggiungi un evento domani alle 18",now:now)?.kind,.event)
        XCTAssertNil(AgendaDraft.parse("Quali promemoria ho oggi?",now:now))
        XCTAssertNil(AgendaDraft.parse("Come creo un promemoria?",now:now))
    }

    func testLocalCommandsNeedNoLanguageModel() {
        XCTAssertEqual(LocalRequest.parse("Mi crei una raccolta di classe?"),.collection("Raccolta di classe",.payment,0))
        XCTAssertEqual(LocalRequest.parse("Puoi crearmi tu stesso una raccolta per la gita da 12,50 € a testa?"),
                       .collection("gita",.payment,1250))
        XCTAssertEqual(LocalRequest.parse("Crea una raccolta di autorizzazioni per il teatro"),.collection("teatro",.form,0))
        XCTAssertEqual(LocalRequest.parse("Crea raccolta quote e autorizzazioni per Roma da 10 euro"),.collection("Roma",.both,1000))
        XCTAssertEqual(LocalRequest.parse("Aggiungi un compito: Ripasso"),.assignment("Ripasso"))
        XCTAssertNotNil(LocalRequest.parse("Ciao!"))
        XCTAssertNil(LocalRequest.parse("Come posso creare una raccolta?"))
        XCTAssertNil(LocalRequest.parse("Non creare una raccolta di classe"))
    }

    func testSchoolScopeDoesNotSearchUnrelatedSources() {
        let collection = SchoolScope("Quali raccolte di classe ho aperte?")
        XCTAssertTrue(collection.books)
        XCTAssertFalse(collection.circulars || collection.files || collection.calendar)
        XCTAssertFalse(SchoolScope("Spiegami la fotosintesi").relevant)
        XCTAssertTrue(SchoolScope("Cosa dice l’ultima circolare?").circulars)
        XCTAssertTrue(SchoolScope("Leggi il PDF").files)
        XCTAssertTrue(SchoolScope("Quali sono le prossime scadenze?").tasks)
    }

    func testBriefForEveryToneUsesOnlyPracticalDetails() throws {
        let item = Bulletin(url:URL(string:"https://scuola.example/1")!,
            title:"155 – Proiezione del film “Il viaggio” con il prof. Esempio",
            published:"2027-03-01",description:"",
            body:"""
            Il 12 marzo 2027, alle ore 09:15, la prof.ssa Verdi accompagnerà gli alunni al cinema.
            Quota di 6,50 euro. Consegnare il modulo firmato al docente Rossi entro il 9 marzo.
            Fonte: https://scuola.example/
            La Dirigente Scolastica
            Nome Cognome
            """, revision:"",attachments:[])
        for tone in ["Informale","Neutro","Formale"] {
            let brief = CircularBrief.render(item,tone:tone)
            XCTAssertTrue(brief.contains("«Il viaggio»"),brief)
            XCTAssertTrue(brief.contains("Venerdì 12 marzo · 09:15"),brief)
            XCTAssertTrue(brief.contains("6,50 €"),brief)
            XCTAssertTrue(brief.contains("modulo firmato entro martedì 9 marzo"),brief)
            XCTAssertEqual(brief.hasPrefix("Raga, "),tone == "Informale")
            XCTAssertEqual(brief.hasPrefix("Buongiorno a tutti,"),tone == "Formale")
            XCTAssertLessThan(brief.count,155)
            for word in ["Esempio","Verdi","Rossi","docente","prof","Dirigente","Cognome","Fonte","https"] {
                XCTAssertFalse(brief.contains(word),brief)
            }
        }
        let row = try SavedBulletin(item)
        row.summary = "Vecchia sintesi con nomi"
        XCTAssertTrue(row.brief.isEmpty)
        row.brief = CircularBrief.render(item)
        XCTAssertTrue(row.brief.contains("Il viaggio"))
    }

    func testBriefReadsTheDeadlineInSavedAttachmentAndSkipsTheSignature() {
        let item = Bulletin(url:URL(string:"https://scuola.example/2")!,title:"2 – Teatro",
            published:"2026-12-10",description:"",body:"Il 14 gennaio andremo a teatro.\nIl preside\nFirma",revision:"",attachments:[])
        let brief = CircularBrief.render(item,extra:"Compilare il modulo online entro il 10/01/2027 alle ore 18.00.")
        XCTAssertEqual(brief,"Teatro\nGiovedì 14 gennaio\nCompila il modulo online entro domenica 10 gennaio alle 18:00.")
        let changed = CircularBrief.render(item,extra:"Visita annullata. Non versare la quota di 9 euro.")
        XCTAssertFalse(changed.contains("9 €"))
        XCTAssertTrue(changed.contains("modifica"))
    }

    func testMailAccountsKeepLegacyLoginAndIsolateKeys() throws {
        let name = "test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { prefs.removePersistentDomain(forName:name) }
        prefs.set("first@example.org",forKey:"gmail.address")
        let first = try XCTUnwrap(MailAccount.stored(in:prefs).first)
        XCTAssertEqual(first.refreshKey,"gmail.refresh")
        XCTAssertEqual(first.historyKey,"gmail.history")
        let second = MailAccount(id:UUID().uuidString,address:"second@example.org")
        XCTAssertNotEqual(first.refreshKey,second.refreshKey)
        XCTAssertNotEqual(first.historyKey,second.historyKey)
        XCTAssertNotEqual(first.notificationID,second.notificationID)
        prefs.set(try JSONEncoder().encode([first,second]),forKey:"gmail.accounts")
        XCTAssertEqual(MailAccount.stored(in:prefs),[first,second])
        prefs.set(try JSONEncoder().encode([second]),forKey:"gmail.accounts")
        XCTAssertEqual(MailAccount.stored(in:prefs),[second])
    }

    func testInboxMetadata() throws {
        let json = #"{"id":"a","labelIds":["INBOX","UNREAD"],"internalDate":"1000","payload":{"headers":[{"name":"From","value":"Classe <a@example.org>"}]}}"#
        let message = try JSONDecoder().decode(GmailMessage.self,from:Data(json.utf8))
        XCTAssertTrue(message.unread)
        XCTAssertEqual(message.sender,"Classe")
        XCTAssertEqual(message.received,Date(timeIntervalSince1970:1))
    }

    @MainActor func testRecentChatsGroupFollowUpsAndSearchReplies() {
        func line(_ chat: String?, _ role: String, _ text: String, _ time: TimeInterval) -> ChatLine {
            let item = ChatLine(role, text)
            item.conversationID = chat
            item.date = Date(timeIntervalSince1970: time)
            return item
        }
        let messages = [
            line(nil, "user", "Archivio", 1),
            line("a", "user", "Ripasso", 2),
            line("b", "user", "Verifica", 3),
            line("a", "user", "Fammi un esempio", 4),
            line("a", "model", "La fotosintesi", 5)
        ]
        XCTAssertEqual(ChatSummary.recent(messages).map(\.id), ["a", "b", "precedente"])
        XCTAssertEqual(ChatSummary.recent(messages, matching: " FOTOSINTESI ").map(\.title), ["Ripasso"])
        XCTAssertTrue(ChatSummary.recent(messages, matching: "inesistente").isEmpty)
    }

    func testLocalRetrievalPrefersMatchingPassageAndKeepsSource() {
        let url = URL(string: "https://scuola.example/18")!
        let unrelated = SchoolPassage(title: "Circolare 17", body: "Laboratorio di chimica")
        let goal = SchoolPassage(title: "Circolare 18 · pag. 2", body: "La 3B consegna l’autorizzazione il 15 marzo.", link: url)
        let result = SchoolRetrieval.select([unrelated, goal], query: "Autorizzazione 3B")
        XCTAssertEqual(result, [goal])
        XCTAssertTrue(result[0].citation.contains("pag. 2"))
        XCTAssertEqual(result[0].link, url)
        XCTAssertTrue(SchoolRetrieval.select([unrelated], query: "Scadenze").isEmpty)
    }

    @MainActor func testPDFRetrievalLocatesPage() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300)).pdfData { context in
            for line in ["Calendario scolastico", "Consegna autorizzazione entro marzo"] {
                context.beginPage()
                (line as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
        let passages = try SchoolRetrieval.document(name: "Modulo", ext: "pdf", data: data)
        XCTAssertEqual(SchoolRetrieval.select(passages, query: "autorizzazione").first?.title, "Modulo · pag. 2")
    }

    func testIndentedRSSPublicationDate() throws {
        let xml = """
        <rss><channel><item>
          <title>Assemblea</title>
          <link>https://www.isfrancescoredi.edu.it/circolare/assemblea/</link>
          <pubDate>Fri, 04 Dec 2026 08:55:12 +0000</pubDate>
          <description>Avviso.</description>
        </item></channel></rss>
        """
        let parser = XMLParser(data:Data(xml.utf8))
        let reader = SchoolRSS()
        parser.delegate = reader
        XCTAssertTrue(parser.parse())
        XCTAssertEqual(reader.items.first?.published,"2026-12-04")
        XCTAssertEqual(reader.items.first?.title,"Assemblea")
    }
    func testWeekendAndRomeTime() throws {
        let c = SchoolTime.calendar
        let date = try XCTUnwrap(c.date(from:DateComponents(year:2026,month:12,day:4,hour:18)))
        let next = try XCTUnwrap(SchoolTime.nextDay([2,3,4,5,6],from:date))
        XCTAssertEqual(c.component(.day,from:next),7)
        XCTAssertEqual(SchoolTime.clock(485),"08:05")
        XCTAssertNil(SchoolTime.nextDay([],from:date))
    }
    @MainActor func testScheduleChangesAtLessonBoundariesAndAfterWeekend() throws {
        let calendar = SchoolTime.calendar
        let friday = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:12,day:4,hour:8)))
        let lessons = [
            Lesson("Italiano",day:6,start:480,end:540),
            Lesson("Storia",day:2,start:480,end:540),
            Lesson("Matematica",day:6,start:540,end:600)
        ]
        let start = LessonSchedule(lessons,at:friday)
        XCTAssertEqual(start.minute,480)
        XCTAssertEqual(start.remaining.map(\.subject),["Italiano","Matematica"])
        XCTAssertNil(start.nextDayLesson)
        let change = LessonSchedule(lessons,at:friday.addingTimeInterval(3600))
        XCTAssertEqual(change.remaining.map(\.subject),["Matematica"])
        let after = LessonSchedule(lessons,at:friday.addingTimeInterval(7200))
        XCTAssertTrue(after.remaining.isEmpty)
        XCTAssertEqual(after.nextDayLesson?.subject,"Storia")
        XCTAssertNil(LessonSchedule([],at:friday).nextDayLesson)
    }

    func testFloatingReminderUsesRomeAndPreservesExplicitZone() throws {
        var due = DateComponents(year:2026,month:12,day:4,hour:8)
        let floating = try XCTUnwrap(SchoolTime.reminderDate(due))
        XCTAssertEqual(SchoolTime.calendar.component(.hour,from:floating),8)
        due.timeZone = TimeZone(secondsFromGMT:0)
        let zoned = try XCTUnwrap(SchoolTime.reminderDate(due))
        XCTAssertEqual(zoned.timeIntervalSince(floating),3600)
        XCTAssertNil(SchoolTime.reminderDate(nil))
        XCTAssertNil(SchoolTime.reminderDate(DateComponents(hour:8)))
    }

    @MainActor func testLimitedArchiveAndDirectLookup() throws {
        let container = try ModelContainer(for:SavedBulletin.self, configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        let db = container.mainContext
        for day in [1,3,2,4] {
            let url = try XCTUnwrap(URL(string:"https://www.isfrancescoredi.edu.it/circolare/\(day)/"))
            let item = Bulletin(url:url,title:"N. \(day)",published:"2026-12-0\(day)",description:"",body:"",revision:"",attachments:[])
            db.insert(try SavedBulletin(item))
        }
        try db.save()
        XCTAssertEqual(try db.fetch(SavedBulletin.archive(limit:2)).map(\.indexedTitle),["N. 4","N. 3"])
        XCTAssertEqual(try db.fetch(SavedBulletin.archive()).count,4)
        let oldest = try SavedBulletin.lookup("https://www.isfrancescoredi.edu.it/circolare/1/",in:db)
        XCTAssertEqual(oldest?.indexedTitle,"N. 1")
        XCTAssertNil(try SavedBulletin.lookup("missing",in:db))
    }

    func testCircularHeadingKeepsUnnumberedAndAmbiguousTitles() {
        let example = CircularHeading("042 – Orario – Rettifica")
        XCTAssertEqual(example.number, "042")
        XCTAssertEqual(example.title, "Orario – Rettifica")
        for raw in ["Avviso", "3 giorni di studio", "N. 21 Assemblea", "2026/27 – Orario", "12 – ", ""] {
            XCTAssertNil(CircularHeading(raw).number)
            XCTAssertEqual(CircularHeading(raw).title, raw)
        }
    }

    @MainActor func testArchiveSearchIncludesOlderPagesAndExactNumbers() throws {
        let rows = try (1...45).map { number in
            let title = number == 41 ? "N. 41 Assemblea d’istituto" : "Circolare " + String(number)
            let item = Bulletin(url:URL(string:"https://www.isfrancescoredi.edu.it/circolare/\(number)/")!,
                                title:title,published:"2026-12-01",description:"",body:"",revision:"",attachments:[])
            return try SavedBulletin(item)
        }
        XCTAssertEqual(matchingBulletins(rows,search:" 41 ").map(\.source),[rows[40].source])
        XCTAssertEqual(matchingBulletins(rows,search:"ASSEMBLEA").map(\.source),[rows[40].source])
        XCTAssertEqual(matchingBulletins(rows,search:"4").count,1)
        XCTAssertEqual(matchingBulletins(rows,search:"").count,45)
    }

    @MainActor func testCollectionCountsOnlyActiveRequirements() {
        let book = CollectionBook("Gita", source:"")
        let person = Participant("Anna")
        book.people = [person]
        book.cents = 500
        book.unassignedCents = 250
        person.payment = "Completato"
        let anonymous = CollectionBook("Fondo",source:"")
        XCTAssertFalse(anonymous.isFinished)
        anonymous.closed = true
        XCTAssertTrue(anonymous.isFinished)
        XCTAssertEqual(book.kind, .both)
        XCTAssertFalse(book.isFinished)
        book.kind = .payment
        XCTAssertTrue(book.isFinished)
        XCTAssertEqual(book.collected, 750)
        book.kind = .form
        XCTAssertFalse(book.isFinished)
        book.unassignedForms = 2
        XCTAssertEqual(book.receivedForms, 2)
        person.form = "Completato"
        XCTAssertEqual(book.receivedForms, 3)
        XCTAssertTrue(book.isFinished)
    }

    func testDashboardOrder() {
        XCTAssertEqual(HomeCards.decode("Attività aperte|ignora|Appuntamenti"),["Attività aperte","Appuntamenti"])
        XCTAssertEqual(HomeCards.decode("Appuntamenti|Attività aperte|Appuntamenti"),["Appuntamenti","Attività aperte"])
    }
    @MainActor func testFileDedupAndPDFText() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly:true)
        let container = try ModelContainer(for:SchoolFile.self,configurations:config)
        let db = container.mainContext
        let data = UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:400,height:300)).pdfData { context in
            context.beginPage()
            ("Modulo scolastico" as NSString).draw(at:CGPoint(x:20,y:20),withAttributes:[.font:UIFont.systemFont(ofSize:16)])
        }
        let first = try Documents.save(data,name:"modulo",ext:"pdf",source:"",in:db)
        let again = try Documents.save(data,name:"seconda copia",ext:"pdf",source:"https://scuola.example/1",in:db)
        XCTAssertEqual(first.digest,again.digest)
        XCTAssertEqual(try db.fetchCount(FetchDescriptor<SchoolFile>()),1)
        XCTAssertEqual(again.source,"https://scuola.example/1")
        let text = try await Documents.text(again.contents,ext:"PDF")
        XCTAssertTrue(text.contains("Modulo scolastico"))
        guard case .image(let preview) = await DocumentPreview.make(data:data,ext:"PDF",side:56,scale:2)
        else { return XCTFail("Manca la prima pagina del PDF") }
        XCTAssertGreaterThan(preview.size.width,0)
    }

    @MainActor func testPhotoKeepsOriginalAndExportsOnlyWhenRequested() async throws {
        let data = UIGraphicsImageRenderer(size:CGSize(width:400,height:200)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x:0,y:0,width:400,height:200))
        }
        let photo = try DocumentPhoto(data:data, filename:"Appunti.jpg")
        XCTAssertEqual(photo.name,"Appunti.png")
        XCTAssertEqual(photo.ext,"png")
        XCTAssertFalse(Documents.canAnalyze(photo.ext))
        guard case .image(let preview) = await DocumentPreview.make(data:data,ext:photo.ext,side:56,scale:2)
        else { return XCTFail("Miniatura della foto assente") }
        let thumbnail = try XCTUnwrap(preview.cgImage)
        XCTAssertLessThanOrEqual(thumbnail.width,112)
        XCTAssertEqual(thumbnail.width,2 * thumbnail.height)
        let config = ModelConfiguration(isStoredInMemoryOnly:true)
        let container = try ModelContainer(for:SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,
                                           Participant.self,SchoolFile.self,ChatLine.self,configurations:config)
        let db = container.mainContext
        let file = try Documents.save(photo.data,name:photo.name,ext:photo.ext,source:"",in:db)
        file.category = "Lezioni"
        let again = try Documents.save(data,name:"Copia.png",ext:"png",source:"",in:db)
        XCTAssertEqual(again.name,photo.name)
        XCTAssertEqual(again.category,"Lezioni")
        XCTAssertEqual(again.contents,data)
        XCTAssertEqual(try db.fetchCount(FetchDescriptor<SchoolFile>()),1)
        for include in [false,true] {
            let json = try LocalData.export(db,includeDocuments:include)
            let archive = try XCTUnwrap(JSONSerialization.jsonObject(with:json) as? [String:Any])
            let files = try XCTUnwrap(archive["documenti"] as? [[String:String]])
            XCTAssertEqual(files.count,include ? 1 : 0)
            if include { XCTAssertEqual(files.first?["base64"],data.base64EncodedString()) }
        }
    }

    func testDocumentReadPreviewAndTemporaryFileCleanup() async throws {
        let data = Data("  Appunti di storia\nSeconda riga".utf8)
        let url = try await Documents.temporaryCopy(data,name:"../Appunti.txt",ext:"txt")
        defer { Documents.removeCopy(url) }
        XCTAssertEqual(url.lastPathComponent,"Appunti.txt")
        let imported = try await Documents.read(url)
        XCTAssertEqual(imported,data)
        let passages = try await SchoolRetrieval.importFile(url)
        XCTAssertEqual(passages.first?.body,String(decoding:data,as:UTF8.self))
        guard case .text(let excerpt) = await DocumentPreview.make(data:data,ext:"TXT",side:56,scale:2)
        else { return XCTFail("Estratto mancante") }
        XCTAssertEqual(excerpt,"Appunti di storia\nSeconda riga")
        Documents.removeCopy(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.deletingLastPathComponent().path))
    }

    func testInvalidDocumentAndSizeLimit() async throws {
        let data = Data("Non è una foto".utf8)
        XCTAssertThrowsError(try DocumentPhoto(data:data,filename:"Foto.jpg"))
        for ext in ["jpg","pdf"] {
            guard case .unavailable = await DocumentPreview.make(data:data,ext:ext,side:56,scale:2)
            else { return XCTFail("Anteprima inattesa per \(ext)") }
        }
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to:url)
        defer { try? FileManager.default.removeItem(at:url) }
        let handle = try FileHandle(forWritingTo:url)
        try handle.truncate(atOffset:UInt64(Documents.maxBytes + 1))
        try handle.close()
        do {
            _ = try await Documents.read(url)
            XCTFail("File oltre il limite accettato")
        } catch let error as FRBError {
            XCTAssertTrue(error.message.contains("20 MB"))
        }
    }

    func testSearchTermsAndReadableExtensions() {
        XCTAssertEqual(SchoolRetrieval.terms("Lezioni, VERIFICHE e compiti entro la scadènza dei moduli"),
                       ["lezione","verifica","compito","entro","scadenze","la","moduli"])
        XCTAssertEqual(SchoolRetrieval.terms("Entro quando?"),["entro","quando","scadenze"])
        XCTAssertEqual(["PDF","txt","Md","CSV","jpeg","heic","docx",""].filter(Documents.canAnalyze),
                       ["PDF","txt","Md","CSV"])
    }
}

