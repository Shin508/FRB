import Foundation

/// Una bozza con campi riconoscibili. Non ripubblica paragrafi, elenchi di accompagnatori o firme.
enum CircularBrief {
    private static let film = try! NSRegularExpression(pattern:
        #"(?i)\b(?:docu[ -]?)?film(?:\s+documentario)?(?:\s+(?:dal titolo|intitolato))?\s*[:–-]?\s*[«"“„]([^»"”\n]{1,110})[»"”]"#)
    private static let plainFilm = try! NSRegularExpression(pattern:
        #"\b(?i:film|docufilm)\s*[:–-]?\s+([A-ZÀ-Ú][^,.;\n]{0,80}?)(?=\s+(?i:presso|con|al cinema|di |diretto|in data|il \d|per le|alle )|[.,;\n]|$)"#)
    private static let staff = #"(?i)\b(?:prof\w*|docent\w*|insegnant\w*|referent\w*|accompagnator\w*|coordinator\w*|dirigente|preside|dott\w*|firma\w*|protocollo|fonte|fonti)\b|@|https?://"#
    private static let time = try! NSRegularExpression(pattern:
        #"\b(?:alle|dalle|ore|h)\s*(?:ore\s*)?([0-2]?\d)(?:[:.,]([0-5]\d))?\b"#)
    private static let price = try! NSRegularExpression(pattern:
        #"(?:€|euro\b)\s*(\d{1,5}(?:[.,]\d{1,2})?)|\b(\d{1,5}(?:[.,]\d{1,2})?)\s*(?:€|euro\b)"#)
    private static let due = #"\b(?:entro|scadenz\w*|non oltre|termine ultimo|fino al)\b"#
    private static let form = #"\b(?:modul[oi]|autorizzazion[ei]|consenso|adesion[ei]|liberatoria)\b"#

    private static func subject(_ title: String, text: String) -> String? {
        for regex in [film,plainFilm] {
            if let value = SchoolDay.captures(regex,in:text).first?[1], !ItalianText.matches(value,staff) {
                return "Film «\(value.trimmingCharacters(in:.whitespaces))»"
            }
        }
        let topic = title.replacingOccurrences(of:#"(?i)^\s*(?:circ(?:olare)?\.?\s*)?(?:n[.°º]?\s*)?\d+\s*[-–—.:]*\s*"#,with:"",options:.regularExpression)
            .components(separatedBy:" – ").first ?? ""
        if !topic.isEmpty && topic.count <= 80 && !ItalianText.matches(topic,staff)
            && !ItalianText.matches(ItalianText.fold(topic),#"\b(?:film|docufilm|comunicazion[ei]|avviso|oggetto)\b|\d"#) {
            return topic
        }
        let folded = ItalianText.fold(text)
        for keyword in ["uscita anticipata","ingresso posticipato","visita didattica","viaggio di istruzione",
                        "uscita didattica","assemblea di istituto","assemblea d’istituto","orientamento","cinema","teatro","sciopero"] {
            if folded.contains(keyword) { return keyword.prefix(1).uppercased() + String(keyword.dropFirst()) }
        }
        return nil
    }

    private static func dateLabel(_ value: String, published: String) -> String {
        guard let year = Int(published.prefix(4)), let month = Int(published.dropFirst(5).prefix(2)),
              let day = SchoolDay.parse(value,now:.now,year:month < 9 ? year-1 : year).day else { return value }
        let weekday = SchoolTime.calendar.component(.weekday,from:day.date)
        return SchoolTime.weekdays[weekday-1] + " " + day.label.split(separator:" ").prefix(2).joined(separator:" ")
    }

    static func render(_ item: Bulletin, extra: String = "", tone: String = "Neutro") -> String {
        let content = item.body.isEmpty ? item.description : item.body
        let text = [item.title,content,extra].joined(separator:"\n")
            .replacingOccurrences(of:#"(?i)https?://\S+|\S+@\S+"#,with:"",options:.regularExpression)
        var events = [String](), deadlines = [String](), times = [String](), prices = [String]()
        var needsForm = false, signed = false, online = false, payment = false
        var cancelled = false, noPayment = false, noForm = false
        func add(_ value: String, to list: inout [String]) {
            if list.count < 2 && !list.contains(value) { list.append(value) }
        }
        for line in text.split(whereSeparator:\.isNewline) {
            if Task.isCancelled { return "" }
            let folded = ItalianText.fold(String(line))
            if ItalianText.matches(folded,#"^\s*(?:(?:il|la)\s+)?(?:dirigente|preside|firma|protocollo|f\.to|pubblicat\w+|aggiornat\w+)\b"#) { continue }
            if ItalianText.matches(folded,#"\b(?:annullat\w*|revocat\w*|rinviat\w*|rettifica)\b"#) { cancelled = true }
            if ItalianText.matches(folded,form) {
                needsForm = true
                if ItalianText.matches(folded,#"\bnon (?:e |sono )?(?:necessari\w*|richiest\w*|serv\w*|consegn\w*|compil\w*)[^.;]{0,40}(?:modul\w*|autorizzazion\w*)"#) { noForm = true }
                if ItalianText.matches(folded,#"\b(?:firmat[oaie]|sottoscritt\w*|firmare|firma dei genitori)\b"#) { signed = true }
                if ItalianText.matches(folded,#"\b(?:online|google form\w*|modulo digitale|modulo on.line)\b"#) { online = true }
            }
            if ItalianText.matches(folded,#"\b(?:gratuit\w*|gia (?:pagat\w*|versat\w*)|non (?:pagare|versare)|nessun pagamento)\b"#) { noPayment = true }
            if ItalianText.matches(folded,#"\b(?:pagare|versare|effettuare il pagamento)\b"#) { payment = true }
            for match in SchoolDay.captures(price,in:folded) {
                add((match[1]+match[2]).replacingOccurrences(of:".",with:",") + " €",to:&prices)
            }
            // Limita il contesto alla data corrente. Evento e consegna possono stare nella stessa frase.
            var start = folded.startIndex
            let dates = SchoolDay.explicitDate.matches(in:folded,range:NSRange(folded.startIndex...,in:folded))
            if dates.isEmpty, let day = SchoolTime.weekdays.first(where:{ folded.contains(ItalianText.fold($0)) }) {
                if ItalianText.matches(folded,due) { add(day,to:&deadlines) }
                else { add(day,to:&events) }
            }
            for match in dates {
                guard let range = Range(match.range,in:folded) else { continue }
                let prefix = String(folded[start..<range.lowerBound].suffix(75))
                start = range.upperBound
                if ItalianText.matches(prefix,#"\b(?:prot|circolare|delibera|decreto|legge|pubblicat\w*)\b[^,;]*$"#) { continue }
                let date = dateLabel(String(folded[range]),published:item.published)
                if ItalianText.matches(prefix,due) { add(date,to:&deadlines) }
                else { add(date,to:&events) }
            }
            for match in time.matches(in:folded,range:NSRange(folded.startIndex...,in:folded)) {
                guard let range = Range(match.range,in:folded),
                      let hourRange = Range(match.range(at:1),in:folded),
                      let hour = Int(folded[hourRange]), hour < 24 else { continue }
                let minutes = Range(match.range(at:2),in:folded).flatMap { Int(folded[$0]) } ?? 0
                let prefix = String(folded[..<range.lowerBound].suffix(36))
                let clock = SchoolTime.clock(hour*60 + minutes)
                if ItalianText.matches(prefix,due) {
                    if let last = deadlines.last, !last.contains(":") { deadlines[deadlines.count-1] = last + " alle " + clock }
                    else if deadlines.isEmpty { add(clock,to:&deadlines) }
                } else {
                    let label = ItalianText.matches(prefix,#"\b(?:ritrovo|raduno|appuntamento)\b"#) ? "Ritrovo " :
                        ItalianText.matches(prefix,#"\b(?:rientro|ritorno)\b"#) ? "Rientro " : ""
                    add(label + clock,to:&times)
                }
            }
        }
        var lines = [String]()
        if let topic = subject(item.title,text:text) { lines.append(topic) }
        if cancelled {
            lines.append("C’è una modifica. Controlla la circolare prima di dare conferma.")
        } else {
            let when = events.filter { !deadlines.contains($0) } + times
            if !when.isEmpty { lines.append(when.joined(separator:" · ")) }
            if !prices.isEmpty && !noPayment { lines.append("Quota " + prices.joined(separator:" / ")) }
            var actions = [String]()
            if needsForm && !noForm {
                actions.append(online ? "Compila il modulo online" : signed ? "Porta il modulo firmato" : "Compila il modulo")
            }
            if payment && !noPayment { actions.append(actions.isEmpty ? "Paga la quota" : "paga la quota") }
            var action = actions.joined(separator:" e ")
            if !deadlines.isEmpty {
                action += (action.isEmpty ? "Entro " : " entro ") + deadlines.joined(separator:" / ").lowercased()
            }
            if !action.isEmpty { lines.append(action + ".") }
        }
        guard !lines.isEmpty else { return "" }
        let greeting = tone == "Informale" ? "Raga, " : tone == "Formale" ? "Buongiorno a tutti,\n" : ""
        if tone == "Informale", let first = lines.first {
            lines[0] = first.prefix(1).lowercased() + String(first.dropFirst())
        }
        return greeting + lines.joined(separator:"\n")
    }

    static func prepare(_ item: Bulletin, pdfs: [Data], tone: String = "Neutro") async throws -> String {
        try SchoolAssistant.requireAccess()
        var extra = ""
        var size = item.title.count + item.body.count
        for data in pdfs {
            try Task.checkCancellation()
            let text = try await Documents.pdfText(data)
            size += text.count
            guard size <= 120_000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
            extra += "\n" + text
        }
        guard size <= 120_000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
        try Task.checkCancellation()
        let result = render(item,extra:extra,tone:tone)
        try Task.checkCancellation()
        try SchoolAssistant.requireAccess()
        guard !result.isEmpty else { throw FRBError("Non ho trovato dettagli pratici. Controlla il testo e gli allegati.") }
        return result
    }
}
