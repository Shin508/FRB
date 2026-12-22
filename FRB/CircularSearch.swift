import Foundation

struct SchoolDay {
    let date: Date
    static func publication(_ raw: String) -> String {
        let parts = raw.split(separator:"-",omittingEmptySubsequences:false)
        guard parts.count == 3, parts[0].count == 4, let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else { return raw }
        return "\(day) \(italianMonths[month-1]) \(parts[0])"
    }
    private static let italianMonths: [String] = {
        var calendar = SchoolTime.calendar
        calendar.locale = Locale(identifier:"it_IT")
        return calendar.monthSymbols
    }()
    private static let months = ["gennaio","febbraio","marzo","aprile","maggio","giugno","luglio","agosto","settembre","ottobre","novembre","dicembre"]
    private static var calendar: Calendar { SchoolTime.calendar }
    var year: Int { Self.calendar.component(.year,from:date) }
    var month: Int { Self.calendar.component(.month,from:date) }
    var day: Int { Self.calendar.component(.day,from:date) }
    var label: String { "\(day) \(Self.months[month-1]) \(year)" }
    var iso: String { String(format:"%04d-%02d-%02d",year,month,day) }
    var schoolYear: Int { month < 9 ? year-1 : year }

    static func captures(_ regex: NSRegularExpression, in text: String) -> [[String]] {
        regex.matches(in:text,range:NSRange(text.startIndex...,in:text)).map { match in
            (0..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at:index),in:text) else { return "" }
                return String(text[range])
            }
        }
    }

    private static let explicitDate = try! NSRegularExpression(pattern:
        #"\b([0-3]?\d)(?:[°º]?\s+("# + months.joined(separator:"|") + #")(?:\s+(\d{4}))?|[/-](0?[1-9]|1[0-2])(?:[/-](\d{4}|\d{2}))?|\.(0?[1-9]|1[0-2])\.(\d{4}|\d{2}))\b"#)
    private static let relative = try! NSRegularExpression(pattern:
        #"\b(oggi|domani|dopodomani|ieri|lunedi|martedi|mercoledi|giovedi|venerdi|sabato|domenica)\b"#)

    static func parse(_ text: String, now: Date, year: Int) -> (day: SchoolDay?, invalid: Bool) {
        let dates = captures(explicitDate,in:text)
        if let match = dates.first {
            let d = Int(match[1]) ?? 0
            let m = months.firstIndex(of:match[2]).map { $0 + 1 } ?? Int(match[4] + match[6]) ?? 0
            let y = Int(match[3] + match[5] + match[7]).map { $0 < 100 ? 2000 + $0 : $0 } ?? (m < 9 ? year+1 : year)
            guard dates.count == 1, let date = calendar.date(from:DateComponents(year:y,month:m,day:d)),
                  calendar.component(.day,from:date) == d else { return (nil,true) }
            return (SchoolDay(date:date),false)
        }
        let days = captures(relative,in:text)
        guard let word = days.first?.first else { return (nil,false) }
        guard days.count == 1 else { return (nil,true) }
        var delta = ["oggi":0,"domani":1,"dopodomani":2,"ieri":-1][word] ?? 0
        if let weekday = SchoolTime.weekdays.firstIndex(where:{ ItalianText.fold($0) == word }) {
            delta = (weekday + 1 - calendar.component(.weekday,from:now) + 7) % 7
            if delta == 0 && text.contains("prossim") { delta = 7 }
        }
        return (calendar.date(byAdding:.day,value:delta,to:now).map { SchoolDay(date:$0) },false)
    }

    // Una data nella testata dell'archivio non identifica il giorno dell'evento.
    func mentioned(in text: String) -> Bool {
        let pattern = #"\b0?"# + String(day) + #"(?:[°º]?\s+"# + Self.months[month-1]
            + #"(?:\s+"# + String(year) + #")?(?!\s+\d{4})|[./-]0?"# + String(month)
            + #"(?:[./-](?:"# + String(year) + "|" + String(year % 100) + #"))?(?![./-]\d))\b"#
        return ItalianText.matches(text,pattern) || text.contains(iso)
    }
}

struct CircularSearch {
    let question: String
    let today: SchoolDay
    let year: Int
    let number: Int?
    let day: SchoolDay?
    let invalidDate: Bool
    let intent: SchoolIntent?
    let terms: Set<String>
    let pinned: Bool
    var firstDay: String { "\(year)-09-01" }
    var lastDay: String { "\(year+1)-08-31" }
    var schoolYearLabel: String { "\(year)/\(year+1)" }

    private static let schoolYear = try! NSRegularExpression(pattern:#"\b(20\d{2})\s*[/–-]\s*(?:20)?\d{2}\b"#)
    private static let requested = try! NSRegularExpression(pattern:
        #"(?:\b(?:circ(?:olare)?\.?\s*(?:(?:n(?:umero)?\.?[°º]?|#)\s*)?|numero\s+(?:della\s+circolare\s+)?|n[.°º]\s*)|^#?)(\d{1,4})\b(?![/.-]\d|\s+(?:gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre))"#)
    private static let heading = try! NSRegularExpression(pattern:#"(?i)^\s*(?:circ(?:olare)?\.?\s*)?(?:n(?:umero)?\.?[°º]?\s*)?(\d{1,4})\b"#)
    private static let schoolClass = try! NSRegularExpression(pattern:#"\b([1-5])\s*[ª°]?\s*([a-z])\b"#)

    init(_ raw: String, now: Date = .now, pinned: Bool = false) {
        let q = ItalianText.fold(raw).trimmingCharacters(in:.whitespacesAndNewlines)
        let current = SchoolDay(date:now)
        let specified = SchoolDay.captures(Self.schoolYear,in:q).first.flatMap { Int($0[1]) }
        let cleaned = Self.schoolYear.stringByReplacingMatches(in:q,range:NSRange(q.startIndex...,in:q),withTemplate:"")
        let requestedYear = specified ?? (current.schoolYear - (q.contains("anno scorso") || q.contains("anno scolastico precedente") ? 1 : 0))
        let event = SchoolDay.parse(cleaned,now:now,year:requestedYear)
        let ref = SchoolDay.captures(Self.requested,in:cleaned).first.flatMap { Int($0[1]) }
        self.today = current
        self.year = specified ?? event.day?.schoolYear ?? requestedYear
        self.question = q
        self.pinned = pinned
        self.number = ref
        self.day = event.day
        self.invalidDate = event.invalid
        let inferred = SchoolIntent.predict(q)
        self.intent = Self.scheduleIntent(q) ?? (inferred?.concernsSchedule == true ? inferred : nil)
        self.terms = ItalianText.keywords(cleaned).filter { !$0.allSatisfy(\.isNumber) }
    }

    static func reference(_ title: String) -> Int? {
        SchoolDay.captures(heading,in:ItalianText.fold(title)).first.flatMap { Int($0[1]) }
    }

    static func scheduleIntent(_ text: String) -> SchoolIntent? {
        if ItalianText.matches(text,#"\b(?:uscit[ae] anticipat[ae]|(?:usciamo|usciro|esce|finisce|finiamo|terminano|finiscono)(?:\s+\w+){0,3} (?:prima|presto|in anticipo)|orario ridotto|ora (?:usciamo|si esce))\b"#) { return .earlyExit }
        if ItalianText.matches(text,#"\b(?:(?:ingress[oi]|entrat[ae]) (?:posticipat\w+|ritardat\w+)|(?:si entra|entriamo) (?:dopo|piu tardi|in seconda ora))\b"#) { return .lateStart }
        if ItalianText.matches(text,#"\b(?:chiusura|scuola chiusa|sospensione|lezioni sospese|sciopero)\b"#) { return .closure }
        if ItalianText.matches(text,#"\b(?:variazion\w*|modific\w*|cambiament\w*) (?:di |dell['’])?orario\b"#) { return .change }
        return nil
    }

    func includes(_ publication: String) -> Bool {
        pinned || (publication >= firstDay && publication <= lastDay && publication <= today.iso)
    }

    private func relevantChange(_ text: String) -> Bool {
        let early = #"\b(?:uscit[ae] (?:anticipat\w+|alle|ore)|(?:usciranno|escono|termineranno|terminano|finiranno|finiscono|cesseranno|si concluderanno)(?:\s+\w+){0,4}\s+(?:prima|anticipatamente|alle|ore|al termine)|anticip\w+ (?:l['’])?uscita|orario ridotto|termine (?:anticipato |delle lezioni))\b"#
        let late = #"\b(?:ingress\w*|entrat[ae]|entreranno|inizieranno|inizio delle lezioni)(?:\s+\w+){0,3} (?:posticipat\w*|ritardat\w*|alle|ore|in seconda)\b"#
        let closed = #"\b(?:chiusura|chius[aoie]|sospens\w+|sospes\w+|sciopero|non si svolgeranno|non avranno luogo|interruzione delle lezioni)\b"#
        let change = #"\b(?:rettifica|revoca|annullamento|variazione|modifica|orario regolare|orario ordinario|regolarmente)\b"#
        if ItalianText.matches(text,change) && ItalianText.matches(text,#"\b(?:orario|uscita|entrata|ingresso|lezioni|chiusura|sospensione)\b"#) { return true }
        switch intent {
        case .earlyExit: return ItalianText.matches(text,early)
        case .lateStart: return ItalianText.matches(text,late)
        case .closure: return ItalianText.matches(text,closed)
        case .change: return ItalianText.matches(text,early) || ItalianText.matches(text,late) || ItalianText.matches(text,closed)
        default: return false
        }
    }

    private struct Hit {
        let item: Bulletin
        let excerpt: String
        let score: Int
        let matchedDay: Bool
    }

    private func hit(_ item: Bulletin) -> Hit? {
        guard includes(item.published), number == nil || Self.reference(item.title) == number else { return nil }
        let full = !item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let content = full ? item.body : item.description
        let text = ItalianText.fold(item.title + "\n" + content)
        let fixed = pinned || number != nil
        var matched = false
        var score = 0
        var passage = ""
        if intent != nil && !fixed {
            guard relevantChange(text) else { return nil }
            let classes = SchoolDay.captures(Self.schoolClass,in:question).map { $0[1]+$0[2] }
            if !classes.isEmpty {
                let found = SchoolDay.captures(Self.schoolClass,in:text).map { $0[1]+$0[2] }
                if !found.isEmpty && Set(classes).isDisjoint(with:found) { return nil }
            }
            let sites: Set<String> = ["biancavilla","belpasso","paterno"]
            let requestedSites = sites.filter { question.contains($0) }
            let mentionedSites = sites.filter { text.contains($0) }
            if !requestedSites.isEmpty && !mentionedSites.isEmpty && requestedSites.isDisjoint(with:mentionedSites) { return nil }
            let lines = [item.title] + ItalianText.lines(content)
            let folded = lines.map(ItalianText.fold)
            if let day {
                // Il giorno e la variazione devono essere vicini. Non unire
                // eventi distinti in una circolare con più date.
                let dated = folded.indices.filter { day.mentioned(in:folded[$0]) }
                if !dated.isEmpty {
                    let direct = dated.first { relevantChange(folded[$0]) }
                    let index = direct ?? dated[0]
                    var start = index
                    var end = index
                    if direct == nil {
                        if index+1 < lines.count && relevantChange(folded[index+1]) { end += 1 }
                        else if index > 0 && relevantChange(folded[index-1]) { start -= 1 }
                    }
                    matched = direct != nil && !ItalianText.matches(folded[index],#"\b(?:revoc\w*|annull\w*|non|eventual\w*|possibil\w*|potr\w*|regolarmente|ordinario|regolare|sciopero)\b"#)
                    passage = lines[start...end].joined(separator:" ")
                } else {
                    guard !full && item.published <= day.iso && !ItalianText.matches(text,#"\b\d{1,2}(?:/\d{1,2}| (?:gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre))\b"#) else { return nil }
                }
            }
            if passage.isEmpty, let line = folded.indices.dropFirst().first(where:{ relevantChange(folded[$0]) }) {
                passage = lines[line]
            }
        } else if !fixed {
            if let day, !day.mentioned(in:text) && item.published != day.iso { return nil }
            let keys = terms.subtracting(["dettagli","argomento","pubblicata","pubblicate","oggi","giorno","mese"])
                .subtracting(SchoolTime.weekdays.map(ItalianText.fold))
                .subtracting(["gennaio","febbraio","marzo","aprile","maggio","giugno","luglio","agosto","settembre","ottobre","novembre","dicembre"])
            if !keys.isEmpty {
                let titleTerms = SchoolRetrieval.terms(item.title)
                let titleMatches = keys.intersection(titleTerms).count
                let bodyMatches = keys.intersection(SchoolRetrieval.terms(content)).count
                guard titleMatches + bodyMatches > 0 else { return nil }
                if !question.contains("ultim") { score = titleMatches * 4 + bodyMatches }
            }
        }
        if passage.isEmpty && !content.isEmpty {
            var focus = terms
            if !focus.isDisjoint(with:["entro","scadenze","consegna"]) { focus.formUnion(["entro","scadenze","consegna","termine"]) }
            passage = SchoolAssistant.excerpt(content,focus:focus,limit:2)
        }
        if !full { passage = "Testo integrale non salvato." + (passage.isEmpty ? "" : "\n" + passage) }
        return Hit(item:item,excerpt:passage,score:score,matchedDay:matched)
    }

    func answer(records: [Data], limit: Int = 3) async throws -> SchoolAnswer {
        if invalidDate && number == nil {
            return SchoolAnswer(text:"Indica una sola data valida, ad esempio «il 12 marzo» o «domani».")
        }
        let schedule = intent != nil && number == nil && !pinned
        let single = question.contains("ultima") || question.contains("ultimo") || question.contains("piu recente")
        let maximum = single && !schedule ? 1 : limit
        let decoder = JSONDecoder()
        var hits = [Hit]()
        var missing = 0
        var latest = ""
        for record in records {
            try Task.checkCancellation()
            guard let item = try? decoder.decode(Bulletin.self,from:record) else { missing += 1; continue }
            guard includes(item.published) else { continue }
            latest = max(latest,item.published)
            if item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { missing += 1 }
            guard let result = hit(item) else { continue }
            hits.append(result)
            hits.sort { a,b in
                if schedule && day != nil && a.excerpt.hasPrefix("Testo integrale non salvato.") != b.excerpt.hasPrefix("Testo integrale non salvato.") { return !a.excerpt.hasPrefix("Testo integrale non salvato.") }
                if a.score != b.score { return a.score > b.score }
                if a.item.published != b.item.published { return a.item.published > b.item.published }
                return (Self.reference(a.item.title) ?? 0) > (Self.reference(b.item.title) ?? 0)
            }
            if hits.count > maximum { hits.removeLast() }
        }

        let when = day.map { " per il " + $0.label } ?? ""
        var parts = [String]()
        if schedule {
            if day == nil {
                parts.append("Per quale giorno? Indica la data per verificare la variazione.")
            } else if hits.first?.matchedDay != true {
                parts.append("Non posso confermare una variazione\(when) dai testi salvati. Verifica eventuali avvisi e allegati.")
            } else {
                parts.append("Ho trovato un avviso\(when). Controlla se riguarda la tua classe e la tua sede.")
            }
            if hits.count > 1 { parts.append("Verifica prima la comunicazione più recente e le eventuali rettifiche.") }
        } else if hits.isEmpty {
            let which = number.map { " n. \($0)" } ?? ""
            parts.append("Non trovo una circolare\(which) pertinente\(when) nell’archivio locale \(schoolYearLabel).")
        }
        for hit in hits {
            let item = hit.item
            let reference = Self.reference(item.title).map { "Circolare n. \($0)" } ?? "Circolare"
            let title = Self.heading.stringByReplacingMatches(in:item.title,range:NSRange(item.title.startIndex...,in:item.title),
                                                              withTemplate:"").trimmingCharacters(in:CharacterSet(charactersIn:" –-—.:"))
            let heading = reference + " · " + SchoolDay.publication(item.published) + (title.isEmpty ? "" : "\n" + title)
            let details = hit.excerpt == item.title ? "" : "\n" + String(hit.excerpt.prefix(800)) + (hit.excerpt.count > 800 ? "…" : "")
            parts.append(heading + details)
        }
        if !pinned {
            var status = "Archivio locale \(schoolYearLabel)"
            if !latest.isEmpty { status += " · Ultima pubblicazione salvata " + SchoolDay.publication(latest) }
            if missing > 0 { status += "\n\(missing) testi integrali mancanti. Puoi scaricarli in Circolari." }
            else if latest.isEmpty { status += "\nAggiorna la scheda Circolari." }
            parts.append(status)
        }
        return SchoolAnswer(text:parts.joined(separator:"\n\n"),sources:hits.map { $0.item.id })
    }
}
