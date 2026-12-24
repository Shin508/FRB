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
        XCTAssertFalse(try XCTUnwrap(q.day).mentioned(in:"uscita alle ore 12.03"))
        XCTAssertTrue(try XCTUnwrap(q.day).mentioned(in:"uscita del 12.03.2027"))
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

    func testClassProfileAndGroupRecipients() throws {
        for value in ["3C Informatica","3ª C INF","terza C informatica","III C Informatica","3 C I.T.I.S."] {
            let student = try XCTUnwrap(StudentClass(value))
            XCTAssertEqual(student.code,"3C")
            for text in ["Triennio ITIS", "Alle classi terze dell’I.T.I.S.", "3A, 3B e 3C", "Alla III C", "Tutte le classi"] {
                XCTAssertEqual(student.audience(text),.included,"\(value) — \(text)")
            }
            for text in ["3A e 4C", "biennio ITIS", "triennio liceo", "Classi quinte", "Tutte le classi tranne la 3C"] {
                XCTAssertEqual(student.audience(text),.excluded,"\(value) — \(text)")
            }
            XCTAssertEqual(student.audience("Orario di domani"),.unspecified)
        }
        XCTAssertEqual(StudentClass("3C")?.audience("Triennio ITIS"),.uncertain)
        XCTAssertEqual(StudentClass("3C Informatica")?.audience("Terze Elettronica"),.excluded)
        XCTAssertEqual(StudentClass("3C Informatica")?.audience("IIS – IL TRIENNIO ITIS IN ASSEMBLEA"),.included)
        XCTAssertEqual(StudentClass("3C Informatica")?.audience("II e III turno in aula IV"),.unspecified)
        XCTAssertNil(StudentClass("Il 12 marzo a che ora usciamo?"))
        XCTAssertNil(StudentClass(""))
    }

    func testStudyTracksInProfilesAndCirculars() throws {
        let inputs: [(StudyTrack, [String])] = [
            (.informatica, ["3C RAM Informatica","terza C ramo informatica","3CINF","3C INFO","III C INF.","3C Informatica e Telecomunicazioni"]),
            (.elettronica, ["3C RAM ELETTRONICA","III C Eln","3C El","3C Elettronica ed Elettrotecnica","3C Elettrotecnica"]),
            (.liceo, ["3C RAM Liceo","3C LS","Terza C Liceo Scientifico","3C Liceo"])
        ]
        for (track,variants) in inputs {
            for value in variants {
                let student = try XCTUnwrap(StudentClass(value,site:.belpasso))
                XCTAssertEqual(student.label,"3C · \(track.rawValue) · Belpasso",value)
                XCTAssertEqual(student.audience("Alle classi terze ITIS"),track == .liceo ? .excluded : .included,value)
                XCTAssertEqual(student.audience("Avviso 3C sede di Belpasso"),.included)
                XCTAssertEqual(student.audience("3C sede di Biancavilla"),.excluded)
                for (other,_) in inputs {
                    XCTAssertEqual(student.audience("Alla 3C \(other.rawValue)"),track == other ? .included : .excluded,value)
                }
            }
        }
        XCTAssertEqual(StudentClass("3C Liceo")?.audience("Classi terze Liceo Scientifico – sede di Belpasso"),.included)
        XCTAssertEqual(StudentClass("3C")?.audience("3C Informatica"),.uncertain)
        XCTAssertEqual(StudentClass("3C ITIS")?.audience("3C Elettronica"),.uncertain)
        XCTAssertNil(StudentClass("3C Elettronica e Informatica")?.track)
        let track = try XCTUnwrap(StudentClass("RAM Informatica"))
        XCTAssertEqual(track.filterTitle,"Il mio indirizzo")
        XCTAssertEqual(track.audience("Indirizzo Informatica"),.included)
        XCTAssertEqual(track.audience("3C Informatica"),.uncertain)
        XCTAssertEqual(track.audience("Nuova casella di posta elettronica"),.unspecified)
        XCTAssertEqual(track.audience("Prenotazione laboratorio di Informatica"),.unspecified)
    }

    func testMixedTracksAndChangingProfileAcrossTheArchive() async throws {
        let computer = try XCTUnwrap(StudentClass("3C Informatica",site:.belpasso))
        let electronics = try XCTUnwrap(StudentClass("3C Elettronica",site:.belpasso))
        let science = try XCTUnwrap(StudentClass("3C Liceo",site:.belpasso))
        XCTAssertEqual(computer.audience("Informatica – 3C; Elettronica – 4B"),.included)
        XCTAssertEqual(electronics.audience("Informatica\n3C\nElettronica\n4B"),.excluded)
        let samples = try [
            record("94 – Rinvio Consiglio della classe 3C ELETTRONICA – sede di Belpasso","",id:"1"),
            record("95 – Uscita","Classi 3B e 3C Inf, 4A Eln",id:"2"),
            record("96 – Gita","3C Elettronica e 4A Informatica",id:"3"),
            record("97 – Laboratori","3C Liceo\n4B Informatica",id:"4"),
            record("98 – Assemblea","Triennio Liceo e ITIS Elettronica",id:"5"),
            record("99 – Incontro","Tutte le classi tranne la 3C Informatica",id:"6"),
            record("100 – Avviso","Indirizzo Informatica",id:"7")
        ]
        let a = try await CircularSync.classify(samples,for:computer)
        let b = try await CircularSync.classify(samples,for:electronics)
        let c = try await CircularSync.classify(samples,for:science)
        XCTAssertEqual(a,[false,true,false,false,false,false,true])
        XCTAssertEqual(b,[true,false,true,false,true,true,false])
        XCTAssertEqual(c,[false,false,false,true,true,true,false])
        let byTrack = CircularSearch("Quali circolari riguardano il mio indirizzo?",now:now,schoolClass:"RAM Informatica")
        let result = try await byTrack.answer(records:samples)
        XCTAssertEqual(result.sources,["https://scuola.example/7"],result.text)
        let explicit = CircularSearch("Circolari per la 3C RAM Liceo",now:now,schoolClass:"3C Informatica")
        XCTAssertEqual(explicit.student?.track,.liceo)
        let timing = try record("101 – Uscita anticipata del 12 marzo","3C Eln ore 10:30\n3C Inf ore 11:45")
        let schedule = CircularSearch("Domani a che ora usciamo?",now:now,schoolClass:"3C RAM Informatica")
        let answer = try await schedule.answer(records:[timing])
        XCTAssertTrue(answer.text.contains("11:45 per la 3C · Informatica"),answer.text)
        XCTAssertFalse(answer.text.contains("10:30"),answer.text)
    }

    func testCampusesAndDestinations() throws {
        let student = try XCTUnwrap(StudentClass("3C",site:.paterno))
        for text in ["Plesso di PATERNO", "Sede IPSASR «S. Asero» di Paternò", "Sedi di Belpasso e Paternò",
                     "La 3C di Paternò", "Tutte le sedi tranne il plesso di Biancavilla"] {
            XCTAssertEqual(student.audience(text),.included,text)
        }
        for text in ["3C sede di Belpasso", "Tutte le sedi tranne Paternò", "4C sede di Paternò",
                     "Chiusura sede IPSIA “Efesto”di Biancavilla"] {
            XCTAssertEqual(student.audience(text),.excluded,text)
        }
        XCTAssertEqual(student.audience("Visita al teatro di Belpasso per la 3C"),.included)
        XCTAssertEqual(student.audience("Itinerario per le vie di Paternò"),.unspecified)
        XCTAssertEqual(student.audience("Paternò, 22 dicembre 2026"),.unspecified)
        XCTAssertEqual(student.audience("Sede IPAA “Santo Asero”, Paternò"),.included)
        XCTAssertEqual(student.audience("Sede IPSASR “S. ASERO” corso IDA di Paternò"),.included)
        XCTAssertEqual(student.audience("Sede\u{00a0}di Belpasso 28 maggio 2024"),.excluded)
        XCTAssertEqual(student.audience("Sede I.P.S.I.A. “Efesto” Biancavilla"),.excluded)
        XCTAssertEqual(StudentClass("3C")?.audience("3C sede di Belpasso"),.uncertain)
        XCTAssertEqual(StudentClass("",site:.biancavilla)?.audience("Sede di Biancavilla"),.included)
        XCTAssertEqual(StudentClass("",site:.biancavilla)?.audience("3C sede di Biancavilla"),.uncertain)
        XCTAssertEqual(StudentClass("3C Belpasso",site:.paterno)?.audience("Sede di Paternò"),.included)
    }

    func testArchiveScanRechecksOlderRowsWhenProfileChanges() async throws {
        let records = try (1...45).map { number in
            try record("\(number) – Avviso",number == 41 ? "3C sede di Biancavilla" : "3C sede di Belpasso",id:String(number))
        }
        let a = try XCTUnwrap(StudentClass("3C",site:.biancavilla))
        let b = try XCTUnwrap(StudentClass("3C",site:.belpasso))
        let before = try await CircularSync.classify(records,for:a)
        XCTAssertEqual(before.indices.filter { before[$0] },[40])
        let after = try await CircularSync.classify(records,for:b)
        XCTAssertEqual(after.filter { $0 }.count,44)
        XCTAssertFalse(after[40])
    }

    func testRecentTwentyThenRemainingYearAndResume() async throws {
        let year = CircularSearch("",now:now)
        var rows = try (1...25).map { n in
            try record("\(n) – Avviso", n == 18 ? "Già presente" : "",id:String(n))
        }
        let old = try record("99 – Uscita anticipata","","2026-08-31",id:"old")
        rows.append(old)
        let plan = try await CircularSync.textPlan(rows,year:year,personalized:true)
        XCTAssertEqual(plan.count,24)
        XCTAssertEqual(plan.prefix(20).compactMap { CircularSearch.reference($0.title) },
                       Array((1...25).reversed().filter { $0 != 18 }.prefix(20)))
        XCTAssertEqual(plan.last?.id,"https://scuola.example/1")
        let start = try await CircularSync.textPlan([rows[0],old],year:year,personalized:true)
        XCTAssertEqual(start.map(\.id),["https://scuola.example/1","https://scuola.example/old"])
        let manual = try await CircularSync.textPlan([old],year:year,personalized:false)
        XCTAssertTrue(manual.isEmpty)
    }

    func testCampusFiltersArchiveAndScheduleRows() async throws {
        let rows = try [
            record("16 – Gita","Sede di Biancavilla\n3C\nSede di Belpasso\n4B",id:"mista"),
            record("15 – Gita","Plesso di Belpasso",id:"mia"),
            record("14 – Gita nella sede di Paternò","Tutte le classi",id:"altra")
        ]
        let query = CircularSearch("Quali circolari riguardano la mia classe?",now:now,schoolClass:"3C",site:.belpasso)
        let filtered = try await query.answer(records:rows)
        XCTAssertEqual(filtered.sources,["https://scuola.example/mia"],filtered.text)
        let siteOnly = CircularSearch("Quali circolari riguardano la mia sede?",now:now,site:.belpasso)
        let byCampus = try await siteOnly.answer(records:rows)
        XCTAssertEqual(byCampus.sources,["https://scuola.example/mia"],byCampus.text)
        let explicit = CircularSearch("Circolare 14",now:now,schoolClass:"3C",site:.belpasso)
        let exact = try await explicit.answer(records:rows)
        XCTAssertEqual(exact.sources,["https://scuola.example/altra"])
        let timing = try record("18 – Uscita anticipata del 12 marzo","Sede di Paternò\n3C ore 10:30\nSede di Belpasso\n3C ore 11:45")
        let schedule = CircularSearch("Domani a che ora usciamo?",now:now,schoolClass:"3C",site:.belpasso)
        let answer = try await schedule.answer(records:[timing])
        XCTAssertTrue(answer.text.contains("11:45 per la 3C"),answer.text)
        XCTAssertFalse(answer.text.contains("10:30"),answer.text)
    }

    func testClassSearchAndExplicitReferences() async throws {
        let rows = try [
            record("16 – Gita","Per la 4A del liceo.",id:"altra"),
            record("14 – Gita","Per il triennio ITIS.",id:"mia"),
            record("13 – Gita","Tutte le classi.",id:"tutte")
        ]
        for q in ["Quali circolari riguardano la mia classe?", "Cerca le circolari sulla gita"] {
            let result = try await CircularSearch(q,now:now,schoolClass:"3C Informatica").answer(records:rows)
            XCTAssertEqual(result.sources,["https://scuola.example/mia","https://scuola.example/tutte"],result.text)
        }
        let exact = try await CircularSearch("Circolare 16",now:now,schoolClass:"3C Informatica").answer(records:rows)
        XCTAssertEqual(exact.sources,["https://scuola.example/altra"])
        XCTAssertTrue(exact.text.contains("altre classi"))
        let other = try await CircularSearch("Circolari per la 4A liceo",now:now,schoolClass:"3C Informatica").answer(records:rows)
        XCTAssertEqual(other.sources.first,"https://scuola.example/altra",other.text)
    }

    func testTomorrowUsesProfileAndTimetableOnlyAsFallback() async throws {
        let q = CircularSearch("Domani a che ora usciamo?",now:now,schoolClass:"terza C informatica")
        XCTAssertTrue(SchoolScope(q.question).circulars)
        let foreign = try record("27 – Uscita anticipata","Il 12 marzo il biennio ITIS uscirà alle 10:00.",id:"altra")
        let fallback = try await q.answer(records:[foreign],regularEnd:810)
        XCTAssertTrue(fallback.text.contains("orario settimanale"),fallback.text)
        XCTAssertTrue(fallback.text.contains("13:30"))
        XCTAssertTrue(fallback.sources.isEmpty)
        let match = try record("26 – Uscita anticipata","Venerdì 12 marzo le classi del triennio ITIS usciranno alle ore 11.35.",id:"nostra")
        let direct = try await q.answer(records:[foreign,match],regularEnd:810)
        XCTAssertTrue(direct.text.contains("l’uscita alle 11:35 per la 3C"),direct.text)
        XCTAssertFalse(direct.text.contains("13:30"))
        XCTAssertEqual(direct.sources,["https://scuola.example/nostra"])
        let closed = try await q.answer(records:[record("28 – Sospensione","Il 12 marzo le lezioni sono sospese.")],regularEnd:810)
        XCTAssertFalse(closed.text.contains("13:30"))
        XCTAssertTrue(closed.text.contains("sospese"))
    }

    func testScheduleUsesOnlyTheMatchingRowAndTheRightDay() async throws {
        let q = CircularSearch("Domani a che ora usciamo?",now:now,schoolClass:"3C Informatica")
        let rows = try [record("17 – Uscita anticipata del 12 marzo","3B ore 10:30\n3C ore 11:45")]
        let table = try await q.answer(records:rows)
        XCTAssertTrue(table.text.contains("l’uscita alle 11:45 per la 3C"),table.text)
        XCTAssertFalse(table.text.contains("10:30"))
        let attachment = try await q.answer(records:[record("18 – Articolazione orario","Vedi allegato.")],
            attachments:["https://scuola.example/a":"12 marzo\nLa 3C uscirà alle 11:20.\n13 marzo\nLa 3C uscirà alle 12:20."])
        XCTAssertTrue(attachment.text.contains("l’uscita alle 11:20"),attachment.text)
        XCTAssertFalse(attachment.text.contains("12:20"))
        let uncertain = try await q.answer(records:[record("20 – Orario","Il 12 marzo la 3C non uscirà alle ore 11.")])
        XCTAssertFalse(uncertain.text.contains("la circolare indica l’uscita"))
    }
}
