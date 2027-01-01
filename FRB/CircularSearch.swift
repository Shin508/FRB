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

    static let explicitDate = try! NSRegularExpression(pattern:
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
            + #"(?:\s+"# + String(year) + #")?(?!\s+\d{4})|(?:[/-]|\.(?=\d{1,2}\.\d{2}))0?"# + String(month)
            + #"(?:[./-](?:"# + String(year) + "|" + String(year % 100) + #"))?(?![./-]\d))\b"#
        return ItalianText.matches(text,pattern) || text.contains(iso)
    }
}

struct CircularSearch {
    let question: String
    let todayISO: String
    let year: Int
    let number: Int?
    let day: SchoolDay?
    let invalidDate: Bool
    let intent: SchoolIntent?
    let terms: Set<String>
    let topic: Set<String>
    let pinned: Bool
    let student: StudentClass?
    let asksForClass: Bool
    let wantsBrief: Bool
    var firstDay: String { "\(year)-09-01" }
    var lastDay: String { "\(year+1)-08-31" }
    var schoolYearLabel: String { "\(year)/\(year+1)" }

    private static let schoolYear = try! NSRegularExpression(pattern:#"\b(20\d{2})\s*[/–-]\s*(?:20)?\d{2}\b"#)
    private static let requested = try! NSRegularExpression(pattern:
        #"(?:\b(?:circ(?:olare)?\.?\s*(?:(?:n(?:umero)?\.?[°º]?|#)\s*)?|numero\s+(?:della\s+circolare\s+)?|n[.°º]\s*)|^#?)(\d{1,4})\b(?![/.-]\d|\s+(?:gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre))"#)
    private static let heading = try! NSRegularExpression(pattern:#"(?i)^\s*(?:circ(?:olare)?\.?\s*)?(?:n(?:umero)?\.?[°º]?\s*)?(\d{1,4})\b"#)

    init(_ raw: String, now: Date = .now, pinned: Bool = false, schoolClass: String = "", site: SchoolSite? = nil) {
        let q = ItalianText.fold(raw).trimmingCharacters(in:.whitespacesAndNewlines)
        let current = SchoolDay(date:now)
        let specified = SchoolDay.captures(Self.schoolYear,in:q).first.flatMap { Int($0[1]) }
        let cleaned = Self.schoolYear.stringByReplacingMatches(in:q,range:NSRange(q.startIndex...,in:q),withTemplate:"")
        let requestedYear = specified ?? (current.schoolYear - (q.contains("anno scorso") || q.contains("anno scolastico precedente") ? 1 : 0))
        let event = SchoolDay.parse(cleaned,now:now,year:requestedYear)
        let ref = SchoolDay.captures(Self.requested,in:cleaned).first.flatMap { Int($0[1]) }
        self.todayISO = current.iso
        self.year = specified ?? event.day?.schoolYear ?? requestedYear
        self.question = q
        self.pinned = pinned
        let requestedSite = SchoolSite.mentioned(in:raw)
        let profile = StudentClass(schoolClass,site:requestedSite ?? site)
        let explicit = StudentClass(raw,profile:profile,allowTrackOnly:false)
        self.student = explicit ?? profile
        self.asksForClass = explicit != nil || ItalianText.matches(q,#"\b(?:(?:mia|nostra) (?:classe|sede)|(?:mio|nostro) (?:plesso|indirizzo)|ci riguard\w*|per noi|mi riguard\w*)\b"#)
        self.wantsBrief = ItalianText.matches(q,#"\b(?:sintesi|riassum\w*|riassunto|in breve|modo semplice|messaggio (?:alla|per la) classe)\b"#)
        self.number = ref
        self.day = event.day
        self.invalidDate = event.invalid
        let inferred = SchoolIntent.predict(q)
        self.intent = Self.scheduleIntent(q) ?? (inferred?.concernsSchedule == true ? inferred : nil)
        let words = ItalianText.keywords(cleaned).filter { !$0.allSatisfy(\.isNumber) }
        self.terms = words
        let filters = self.asksForClass ? ["classe","classi","nostra","noi","riguardano","interessano","pertinenti","indirizzate","destinate","nuove","nuovi","sede","plesso","mio","nostro","indirizzo"] : []
        let classTerms: [String] = explicit.map { [$0.code.lowercased(),"prima","seconda","terza","quarta","quinta","ram","ramo","informatica","inf","telecomunicazioni","elettronica","elettrotecnica","eln","elt","el","itis","liceo","scientifico","ls","ipsia","ipsasr"] } ?? []
        self.topic = words.subtracting(filters).subtracting(classTerms).subtracting(["dettagli","argomento","pubblicata","pubblicate","oggi","giorno","mese"])
            .subtracting(SchoolTime.weekdays.map(ItalianText.fold))
            .subtracting(["gennaio","febbraio","marzo","aprile","maggio","giugno","luglio","agosto","settembre","ottobre","novembre","dicembre"])
    }

    static func reference(_ title: String) -> Int? {
        SchoolDay.captures(heading,in:ItalianText.fold(title)).first.flatMap { Int($0[1]) }
    }

    static func scheduleIntent(_ text: String) -> SchoolIntent? {
        if ItalianText.matches(text,#"\b(?:uscit[ae] anticipat[ae]|(?:usciamo|usciro|esce|finisce|finiamo|terminano|finiscono|usciremo)(?:\s+\w+){0,3} (?:prima|presto|in anticipo)|orario ridotto|(?:a che or[ae]|quando|a che orario) (?:usciamo|si esce|usciremo|finiamo|si finisce|terminano|finiscono|esce)|(?:ora|orario) (?:di |d['’]|dell['’])?uscita|(?:usciamo|si esce|finiamo) (?:a che ora|alle))\b"#) { return .earlyExit }
        if ItalianText.matches(text,#"\b(?:(?:ingress[oi]|entrat[ae]) (?:posticipat\w+|ritardat\w+)|(?:si entra|entriamo) (?:dopo|piu tardi|in seconda ora))\b"#) { return .lateStart }
        if ItalianText.matches(text,#"\b(?:chiusura|scuola chiusa|sospensione|lezioni sospese|sciopero)\b"#) { return .closure }
        if ItalianText.matches(text,#"\b(?:variazion\w*|modific\w*|cambiament\w*|articolazione|riduzione) (?:di |dell['’])?orario\b"#) { return .change }
        return nil
    }

    func includes(_ publication: String) -> Bool {
        pinned || (publication >= firstDay && publication <= lastDay && publication <= todayISO)
    }

    private func relevantChange(_ text: String) -> Bool {
        let early = #"\b(?:uscit[ae] (?:anticipat\w+|alle|ore)|(?:usciranno|uscira|escono|esce|si esce|termineranno|terminera|terminano|finiranno|finiscono|cesseranno|si concluderanno|avranno termine|si uscira|si concludono)(?:\s+\w+){0,4}\s+(?:prima|anticipatamente|alle|ore|al termine)|anticip\w+ (?:l['’])?uscita|orario ridotto|termine (?:anticipato|delle lezioni)|uscita (?:degli alunni|degli studenti)|licenziat[ei] alle)\b"#
        let late = #"\b(?:ingress\w*|entrat[ae]|entreranno|inizieranno|inizio delle lezioni)(?:\s+\w+){0,3} (?:posticipat\w*|ritardat\w*|alle|ore|in seconda)\b"#
        let closed = #"\b(?:chiusura|chius[aoie]|sospens\w+|sospes\w+|sciopero|non si svolgeranno|non avranno luogo|interruzione delle lezioni)\b"#
        let change = #"\b(?:rettifica|revoca|annullamento|variazione|modifica|articolazione|riduzione|orario regolare|orario ordinario|regolarmente)\b"#
        if ItalianText.matches(text,change) && ItalianText.matches(text,#"\b(?:orario|uscita|entrata|ingresso|lezioni|chiusura|sospensione)\b"#) { return true }
        switch intent {
        case .earlyExit: return ItalianText.matches(text,early) || ItalianText.matches(text,closed)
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
        let dated: Bool
        let exit: Int?
    }

    private func hit(_ item: Bulletin, attachment: String) -> Hit? {
        guard number == nil || Self.reference(item.title) == number else { return nil }
        let full = !item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let content = full ? item.body : item.description
        let fixed = pinned || number != nil
        var score = 0
        if intent != nil && !fixed {
            let combined = attachment.isEmpty ? content : content + "\n" + attachment
            return scheduleHit(item,content:combined,full:full || !attachment.isEmpty)
        }
        if !fixed {
            let audience = student?.audience(of:item)
            guard audience != .excluded else { return nil }
            if asksForClass, let audience, audience != .included { return nil }
            if let day, !day.mentioned(in:ItalianText.fold(item.title + "\n" + content)) && item.published != day.iso { return nil }
            if !topic.isEmpty {
                let titleMatches = topic.intersection(SchoolRetrieval.terms(item.title)).count
                let bodyMatches = topic.intersection(SchoolRetrieval.terms(content)).count
                guard titleMatches + bodyMatches > 0 else { return nil }
                if !question.contains("ultim") { score = titleMatches * 4 + bodyMatches }
            }
            if audience == .included && (asksForClass || !question.contains("ultim")) { score += 2 }
        }
        return Hit(item:item,excerpt:"",score:score,matchedDay:false,dated:false,exit:nil)
    }

    private static let exitTime = try! NSRegularExpression(pattern:
        #"\b(?:uscit[ae](?: anticipat[ae]| degli (?:studenti|alunni))?|usciranno|uscira|escono|esce|si uscira|licenziat[ei]|(?:termineranno|finiranno) le lezioni|(?:lezioni|attivita didattiche) (?:termineranno|terminano|finiranno|finiscono|si concluderanno|cesseranno|avranno termine))\s*(?:anticipatamente\s+)?(?:[:–-]\s*)?(?:alle\s+(?:ore\s+)?|ore\s+)([0-2]?\d)(?:[:.,]([0-5]\d))?\b"#)
    private static let clock = try! NSRegularExpression(pattern:
        #"\b(?:(?:alle|ore)\s+(?:ore\s+)?([0-2]?\d)(?:[:.,]([0-5]\d))?|([0-2]?\d)[:.]([0-5]\d))\b(?!\.\d)"#)
    private static let doubtful = #"\b(?:revoc\w*|annull\w*|rettific\w*|non|eventual\w*|possibil\w*|potr\w*|regolarmente|ordinario|regolare|sciopero|sospes\w*|sospensione|chiusura|salvo|rispettivamente)\b"#

    private func scheduleHit(_ item: Bulletin, content: String, full: Bool) -> Hit? {
        let raw = item.title + "\n" + content
        let text = ItalianText.fold(raw)
        if let day, full && !day.mentioned(in:text) { return nil }
        guard relevantChange(text) else { return nil }
        let sites = Set(SchoolSite.allCases.map(\.key))
        let requested = sites.filter { question.contains($0) }
        let mentioned = sites.filter { text.contains($0) }
        if !requested.isEmpty && !mentioned.isEmpty && requested.isDisjoint(with:mentioned) { return nil }

        let dates = SchoolDay.captures(SchoolDay.explicitDate,in:text)
        guard let day, day.mentioned(in:text) else {
            if let day, full || item.published > day.iso || !dates.isEmpty { return nil }
            guard student?.audience(raw) != .excluded else { return nil }
            return Hit(item:item,excerpt:"",score:0,matchedDay:false,dated:false,exit:nil)
        }

        // Una data nell'intestazione può valere per tutte le righe della tabella.
        // Quando cambiano giorno o destinatario non si eredita l'ora di un'altra riga.
        let lines = [item.title] + ItalianText.lines(content.replacingOccurrences(of:";",with:"\n"))
        let title = ItalianText.fold(item.title)
        let header = relevantChange(title)
        let general = student?.audience(raw)
        if student?.audience(item.title) == .excluded { return nil }
        var activeDay = false
        var dateLine = ""
        var group = student?.audience(item.title)
        var evidence = [String]()
        var times = Set<Int>()
        var uncertain = ItalianText.matches(title,Self.doubtful)
        var skipped = false
        var direct = false
        var table = header
        var campus: Set<SchoolSite> = []
        for line in lines {
            let folded = ItalianText.fold(line)
            let lineDates = SchoolDay.captures(SchoolDay.explicitDate,in:folded)
            let isDay = day.mentioned(in:folded)
            if !lineDates.isEmpty || isDay {
                activeDay = isDay
                dateLine = line
            }
            let named = StudentClass.sites(in:folded)
            if !named.isEmpty { campus = named }
            let otherSite = student?.site.map { !campus.isEmpty && !campus.contains($0) } ?? false
            let target = otherSite ? ClassAudience.excluded : student?.audience(line)
            let clocks = SchoolDay.captures(Self.clock,in:folded)
            let change = relevantChange(folded)
            if clocks.isEmpty && change { table = true }
            if clocks.isEmpty && target != nil && target != .unspecified && !change { group = target }
            guard activeDay else { continue }
            let tableRow = table && !clocks.isEmpty && target != nil && target != .unspecified
            guard change || tableRow else { continue }
            let recipient = target == .unspecified ? (group == .unspecified ? general : group) : target
            if recipient == .excluded { skipped = true; continue }
            if recipient == .uncertain || lineDates.contains(where:{ !day.mentioned(in:$0[0]) })
                || ItalianText.matches(folded,Self.doubtful) {
                uncertain = true
            }
            if !dateLine.isEmpty && !isDay && dateLine != item.title && !evidence.contains(dateLine)
                && student?.audience(dateLine) != .excluded && !relevantChange(ItalianText.fold(dateLine)) {
                evidence.append(dateLine)
            }
            if !evidence.contains(line) { evidence.append(line) }
            direct = true
            guard intent == .earlyExit else { continue }
            let exits = SchoolDay.captures(Self.exitTime,in:folded)
            if clocks.count > 1 { uncertain = true }
            if exits.isEmpty && !clocks.isEmpty && tableRow &&
                ItalianText.matches(title,#"\buscit[ae] anticipat[ae]\b"#) &&
                !ItalianText.matches(folded,#"\b(?:entrata|ingresso|inizio|entrer\w*)\b"#) {
                let clock = clocks[0]
                if let hour = Int(clock[1]+clock[3]), (7...20).contains(hour) {
                    times.insert(hour*60 + (Int(clock[2]+clock[4]) ?? 0))
                }
            } else if let exit = exits.first, let hour = Int(exit[1]), (7...20).contains(hour) {
                times.insert(hour*60 + (Int(exit[2]) ?? 0))
            } else if !clocks.isEmpty { uncertain = true }
        }
        if skipped && times.isEmpty && evidence.allSatisfy({ $0 == item.title }) { return nil }
        if evidence.isEmpty {
            guard general != .excluded else { return nil }
            evidence = lines.filter { day.mentioned(in:ItalianText.fold($0)) }
        }
        let confirmed = direct && full && !uncertain
        let exit = confirmed && times.count == 1 ? times.first : nil
        return Hit(item:item,excerpt:evidence.prefix(4).joined(separator:"\n"),score:0,
                   matchedDay:confirmed,dated:true,exit:exit)
    }

    private func timeAnswer(_ hit: Hit) -> String? {
        guard intent == .earlyExit, let day, let minutes = hit.exit else { return nil }
        let who = student.map { " per " + $0.recipient } ?? ""
        return "Per il \(day.label) la circolare indica l’uscita alle \(SchoolTime.clock(minutes))\(who). Verifica classe e sede."
    }

    private func details(_ hit: Hit) -> String {
        let item = hit.item
        let full = !item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        if wantsBrief {
            let brief = CircularBrief.render(item)
            return "\n" + (brief.isEmpty ? "Controlla i dettagli nell’originale." : brief)
        }
        var passage = hit.excerpt
        if passage.isEmpty {
            var focus = terms
            if !focus.isDisjoint(with:["entro","scadenze","consegna"]) { focus.formUnion(["entro","scadenze","consegna","termine"]) }
            passage = SchoolAssistant.excerpt(full ? item.body : item.description,focus:focus,limit:2)
        }
        if passage == item.title { passage = "" }
        let warning = full ? "" : "\nTesto integrale non salvato."
        return warning + (passage.isEmpty ? "" : "\n" + String(passage.prefix(800)) + (passage.count > 800 ? "…" : ""))
    }

    func answer(records: [Data], limit: Int = 3, regularEnd: Int? = nil,
                attachments: [String:String] = [:]) async throws -> SchoolAnswer {
        if invalidDate && number == nil {
            return SchoolAnswer(text:"Indica una sola data valida, ad esempio «il 12 marzo» o «domani».")
        }
        let schedule = intent != nil && number == nil && !pinned
        let single = question.contains("ultima") || question.contains("ultimo") || question.contains("piu recente")
        let maximum = single && !schedule ? 1 : limit
        let decoder = JSONDecoder()
        var hits = [Hit]()
        var datedHits = 0
        var missing = 0
        var latest = ""
        for record in records {
            try Task.checkCancellation()
            guard let item = try? decoder.decode(Bulletin.self,from:record) else { missing += 1; continue }
            guard includes(item.published) else { continue }
            latest = max(latest,item.published)
            if item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { missing += 1 }
            guard let result = hit(item,attachment:attachments[item.id] ?? "") else { continue }
            if result.dated { datedHits += 1 }
            hits.append(result)
            hits.sort { a,b in
                if a.dated != b.dated { return a.dated }
                if a.score != b.score { return a.score > b.score }
                if a.item.published != b.item.published { return a.item.published > b.item.published }
                return (Self.reference(a.item.title) ?? 0) > (Self.reference(b.item.title) ?? 0)
            }
            if hits.count > maximum { hits.removeLast() }
        }

        if datedHits > 0 { hits.removeAll { !$0.dated } }
        let when = day.map { " per il " + $0.label } ?? ""
        var parts = [String]()
        if schedule {
            if day == nil {
                parts.append("Per quale giorno? Indica la data per verificare la variazione.")
            } else if intent == .earlyExit, datedHits == 0, let regularEnd {
                parts.append("L’ultima lezione nell’orario settimanale finisce alle \(SchoolTime.clock(regularEnd)). Non ho trovato variazioni confermate\(when) nelle circolari salvate. Controlla gli aggiornamenti.")
            } else if hits.first?.matchedDay != true {
                parts.append("Non posso confermare una variazione\(when) dai testi salvati. Verifica eventuali avvisi e allegati.")
            } else if datedHits == 1, let hit = hits.first, let answer = timeAnswer(hit) {
                parts.append(answer)
            } else {
                parts.append("Ho trovato un avviso\(when). Controlla se riguarda la tua classe e la tua sede.")
            }
            if datedHits > 1 { parts.append("Verifica prima la comunicazione più recente e le eventuali rettifiche.") }
        } else if asksForClass && student == nil && !pinned && number == nil {
            parts.append("Puoi chiedere all’amministratore di completare il profilo scolastico. Per ora cerco in tutte le classi.")
        } else if asksForClass, let student, !pinned, number == nil, hits.isEmpty {
            parts.append("Non ho trovato circolari con destinatari riconoscibili per \(student.label)\(when). Controlla anche gli avvisi generali e gli allegati.")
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
            var audience = ""
            if let student, !schedule {
                switch student.audience(of:item) {
                case .included: audience = "\nPer " + student.recipient
                case .excluded: audience = "\nDestinata ad altre classi o sedi"
                case .uncertain, .unspecified: audience = "\nDestinatari da verificare"
                }
            }
            parts.append((wantsBrief ? reference : heading) + audience + details(hit))
        }
        if !pinned {
            var status = "Archivio locale \(schoolYearLabel)"
            if !latest.isEmpty { status += " · Ultima pubblicazione salvata " + SchoolDay.publication(latest) }
            if missing == 1 { status += "\nManca un testo integrale. Puoi scaricarlo in Circolari." }
            else if missing > 1 { status += "\nMancano \(missing) testi integrali. Puoi scaricarli in Circolari." }
            else if latest.isEmpty { status += "\nAggiorna la scheda Circolari." }
            parts.append(status)
        }
        return SchoolAnswer(text:parts.joined(separator:"\n\n"),sources:hits.map { $0.item.id })
    }
}
