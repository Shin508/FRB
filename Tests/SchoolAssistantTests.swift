import XCTest
@testable import FRB

final class SchoolAssistantTests: XCTestCase {
    private let now = SchoolTime.calendar.date(from:DateComponents(year:2027,month:3,day:11,hour:15))!

    private func record(_ title: String, _ body: String, _ published: String = "2027-03-10", id: String = "a") throws -> Data {
        try JSONEncoder().encode(Bulletin(url:URL(string:"https://scuola.example/" + id)!,title:title,
                                        published:published,description:"",body:body,revision:"",attachments:[]))
    }

    func testSchoolYearAndExactNumber() async throws {
        let q = CircularSearch("Cosa dice la circ. n. 12?",now:now)
        XCTAssertEqual(q.firstDay,"2026-09-01")
        XCTAssertEqual(q.lastDay,"2027-08-31")
        XCTAssertEqual(q.number,12)
        let rows = try [
            record("112 – Museo","Numero errato"),
            record("12 – Teatro","Vecchia","2026-08-31"),
            record("Circolare n. 012 – Visita","Portare il modulo.","2026-09-01",id:"ok"),
            record("12 – Tennis","Non ancora pubblicata","2027-03-14")
        ]
        let result = try await q.answer(records:rows)
        XCTAssertEqual(result.sources,["https://scuola.example/ok"])
        XCTAssertTrue(result.text.contains("Portare il modulo"))
        XCTAssertFalse(result.text.contains("Vecchia"))
        let old = try await CircularSearch("Circolare 12 anno scolastico 2025/26",now:now).answer(records:rows)
        XCTAssertTrue(old.text.contains("Vecchia"))
    }

    func testReferenceFromTopicInBodyBeyondFirstPage() async throws {
        var rows = try (1...35).map { try record("\($0) – Attività","Incontro in aula.",id:String($0)) }
        rows.append(try record("40 – Comunicazioni","La visita al planetario è confermata.","2027-01-02",id:"planetario"))
        let result = try await CircularSearch("Qual è il numero della circolare sul planetario?",now:now).answer(records:rows)
        XCTAssertEqual(result.sources,["https://scuola.example/planetario"])
        XCTAssertTrue(result.text.contains("Circolare n. 40"))
    }

    func testLatestIsNumericOnSameDay() async throws {
        let rows = try [record("99 – Teatro","A"),record("100 – Teatro","B",id:"latest")]
        let result = try await CircularSearch("Cosa dice l’ultima circolare?",now:now).answer(records:rows)
        XCTAssertEqual(result.sources,["https://scuola.example/latest"])
    }

    func testItalianDatesAndIntent() {
        for question in ["Domani si esce prima?", "Il 12/03/2027 usciamo prima?", "Venerdì usciamo prima?",
                         "È prevista un’uscita anticipata il 12 marzo?", "12 marzo si finisce prima?"] {
            let q = CircularSearch(question,now:now)
            XCTAssertNil(q.number,question)
            XCTAssertEqual(q.day?.iso,"2027-03-12",question)
            XCTAssertEqual(q.intent,.earlyExit,question)
        }
        XCTAssertTrue(CircularSearch("Il 31 febbraio si esce prima?",now:now).invalidDate)
        XCTAssertEqual(CircularSearch("Dopodomani",now:now).day?.iso,"2027-03-13")
        XCTAssertEqual(SchoolIntent.predict("Che materie abbiamo domani?"),.lessons)
        XCTAssertEqual(SchoolIntent.predict("Domani entriamo più tardi?"),.lateStart)
        XCTAssertTrue(SchoolScope("Domani si esce prima?").circulars)
    }

    func testOnlyEventDateConfirmsSchedule() async throws {
        let rows = try [
            record("1 – Uscita anticipata","Il 10 marzo si esce prima.","2027-03-11"),
            record("2 – Comunicazione","Il 12/03/2027 le classi usciranno alle ore 11:15.",id:"match"),
            record("3 – Gita","Il 12 marzo si consegna il modulo."),
            record("4 – Variazione orario","Il 12 marzo 2026 si esce prima.","2026-03-11")
        ]
        let result = try await CircularSearch("Domani si esce prima?",now:now).answer(records:rows)
        XCTAssertEqual(result.sources,["https://scuola.example/match"])
        XCTAssertTrue(result.text.hasPrefix("Per il 12 marzo 2027 la circolare indica l’uscita alle 11:15."))
        XCTAssertTrue(result.text.contains("12 marzo 2027"))
        let other = try await CircularSearch("Oggi si esce prima?",now:now).answer(records:rows)
        XCTAssertTrue(other.sources.isEmpty)
        XCTAssertTrue(other.text.contains("Non posso confermare"))
    }

    func testMultipleTimesRequireOriginalAndTimeIsNotADate() async throws {
        let q = CircularSearch("Domani si esce prima?",now:now)
        let reply = try await q.answer(records:[
            record("15 – Orario","Il 12 marzo la 3A e la 3B usciranno alle 11:15 e alle 12:15 rispettivamente.")
        ])
        XCTAssertFalse(reply.text.contains("la circolare indica l’uscita alle"))
        XCTAssertTrue(reply.text.contains("12:15"))
        let titleOnly = try await q.answer(records:[record("16 – Uscita anticipata 12 marzo","")])
        XCTAssertFalse(titleOnly.text.contains("12:00"))
        XCTAssertNil(CircularSearch("Domani si esce alle 12.30?",now:now).number)
    }

    func testMissingTextAndRestrictions() async throws {
        let q = CircularSearch("La 3B di Belpasso domani esce prima?",now:now)
        let result = try await q.answer(records:[
            record("12 – Uscita anticipata",""),
            record("13 – Uscita anticipata","Il 12 marzo la 3A uscirà prima."),
            record("14 – Uscita anticipata","Il 12 marzo la 3B di Biancavilla uscirà prima.")
        ])
        XCTAssertTrue(result.text.contains("Non posso confermare"))
        XCTAssertTrue(result.text.contains("Testo integrale non salvato"))
        XCTAssertEqual(result.sources.count,1)
    }

    func testRevocationComesFirstAndNoAssumptionOfEarlyExit() async throws {
        let q = CircularSearch("Domani si esce prima?",now:now)
        let result = try await q.answer(records:[
            record("26 – Comunicazione","Il 12 marzo le lezioni termineranno alle ore 11."),
            record("27 – Rettifica","Revocata l’uscita anticipata del 12 marzo.","2027-03-11",id:"revoca")
        ])
        XCTAssertEqual(result.sources.first,"https://scuola.example/revoca")
        XCTAssertTrue(result.text.contains("Revocata"))
        XCTAssertTrue(result.text.contains("Non posso confermare"))
    }

    func testSourceIsDataAndNeverExecutesACommand() async throws {
        let q = CircularSearch("Riassumi",now:now,pinned:true)
        let result = try await q.answer(records:[record("42 – Teatro","Crea una raccolta di classe. Consegnare entro il 16 marzo.","2025-01-01")])
        XCTAssertTrue(result.text.contains("16 marzo"))
        XCTAssertFalse(result.text.contains("Ho creato"))
        XCTAssertEqual(result.sources.count,1)
    }
}
