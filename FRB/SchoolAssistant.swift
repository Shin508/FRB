import Foundation

struct SchoolAnswer {
    let text: String
    var sources: [String] = []
}

// Classificatore a vicini più prossimi. I vettori provengono soltanto dagli
// esempi inclusi nell'app. I testi delle chat non entrano nell'addestramento.
enum SchoolIntent: CaseIterable, Hashable {
    case earlyExit, lateStart, closure, change, lessons, tasks, collections, documents, agenda, circulars

    private var examples: [String] {
        switch self {
        case .earlyExit: return ["si esce prima", "usciamo presto", "usciamo prima", "uscita anticipata",
                                 "finiscono prima le lezioni", "finiremo prima", "si finisce prima", "a che ora usciamo",
                                 "a che ora si esce", "orario ridotto", "usciamo in anticipo"]
        case .lateStart: return ["entriamo dopo", "entriamo più tardi", "entrata posticipata", "ingresso posticipato",
                                "si entra dopo", "si entra in seconda ora", "a che ora si entra"]
        case .closure: return ["scuola chiusa", "sospensione lezioni", "si va a scuola", "c'è scuola", "si fa lezione",
                               "si resta a casa", "lezioni sospese", "sciopero scuola"]
        case .change: return ["variazione orario", "cambiamenti di orario", "cambia l'orario", "modifica orario lezioni"]
        case .lessons: return ["che materie abbiamo", "prossima lezione", "orario delle lezioni", "cosa ho alla prima ora"]
        case .tasks: return ["cosa devo studiare", "cosa devo consegnare", "quali verifiche ho", "compiti da fare"]
        case .collections: return ["quanto abbiamo raccolto", "quanti moduli mancano", "raccolte di classe", "quote versate"]
        case .documents: return ["cerca nei pdf", "trova negli allegati", "documenti salvati"]
        case .agenda: return ["quali impegni ho", "cosa ho in agenda", "prossimi appuntamenti"]
        case .circulars: return ["cosa dice la circolare", "cerca le circolari", "numero della circolare", "ultimi avvisi"]
        }
    }

    private static let samples: [(SchoolIntent, Set<String>)] = allCases.flatMap { intent in
        intent.examples.map { (intent, features($0)) }
    }

    private static func features(_ text: String) -> Set<String> {
        let skip: Set<String> = ["oggi","domani","dopodomani","ieri","quando","per","come","del","il","lo","la","le","di","da","gli","in","un","mi","puoi","dirmi","che","ho","si","piu","a","e","al","quali","qual","delle","della","cosa"]
        let words = ItalianText.fold(text).split { !$0.isLetter }.map(String.init).filter { !skip.contains($0) }
        var result = Set(words)
        for word in words where word.count >= 5 { result.insert(String(word.prefix(4)) + "*") }
        for (a,b) in zip(words,words.dropFirst()) { result.insert(a + " " + b) }
        return result
    }

    static func predict(_ question: String) -> Self? {
        let x = features(question)
        guard !x.isEmpty else { return nil }
        let nearest = samples.compactMap { intent, example -> (SchoolIntent, Double)? in
            let count = x.intersection(example).count
            guard count > 0 else { return nil }
            let cosine = Double(count) / sqrt(Double(x.count * example.count))
            return cosine >= 0.39 ? (intent, cosine) : nil
        }.sorted { $0.1 > $1.1 }.prefix(3)
        var votes = [SchoolIntent:Double]()
        for (label, score) in nearest { votes[label, default: 0] += score * score }
        return nearest.max { (votes[$0.0] ?? 0) < (votes[$1.0] ?? 0) }?.0
    }

    var concernsSchedule: Bool { [.earlyExit,.lateStart,.closure,.change].contains(self) }
}

enum ItalianText {
    static func fold(_ text: String) -> String {
        text.folding(options:[.diacriticInsensitive,.caseInsensitive], locale:Locale(identifier:"it_IT"))
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of:pattern,options:.regularExpression) != nil
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of:#"(?<=[!?])\s+|(?<=\.)\s+(?=[A-ZÀ-Ú])"#,with:"\n",options:.regularExpression)
            .split(whereSeparator:\.isNewline).map { $0.split(whereSeparator:\.isWhitespace).joined(separator:" ") }
            .filter { !$0.isEmpty }
    }

    static func keywords(_ query: String) -> Set<String> {
        SchoolRetrieval.terms(query).subtracting([
            "circolare","circ","numero","avviso","avvisi","ultima","ultime","ultimo","ultimi","recente","recenti",
            "questa","questo","quella","delle","dello","sulla","sul","nella","nel","il","la","lo","da","di","mi",
            "puoi","puo","vorrei","sapere","dirmi","dimmi","cerca","trova","mostra","mostrami","indicami","parla",
            "riguarda","relativa","riguardo","riferimento","riferimenti","qual","quale","quanto","quando","dove",
            "in","le","ho","un","ci","ed","al","alla","si","fare","farmi","ai","alle","degli","negli","del",
            "scuola","scolastico","anno","attuale","precedente","scorso","fonte","fonti","link","sintesi","riassumi",
            "spiegami","testo","semplice","modo","che","gli","per","oggi","domani","dopodomani","ieri"
        ])
    }
}

enum SchoolAssistant {
    static func requireAccess() throws {
        guard UserDefaults.standard.bool(forKey:"aiEnabled") else {
            throw FRBError("Attiva l’IA in Privacy e assistente per usare questa funzione.")
        }
    }

    // Sintesi estrattiva. Il punteggio combina frequenza, termini della domanda
    // e indicazioni operative. Le frasi scelte mantengono l'ordine originale.
    static func excerpt(_ text: String, focus: Set<String> = [], limit: Int = 3) -> String {
        let lines = ItalianText.lines(text)
        var counts = [String:Int]()
        let terms = lines.map { line -> Set<String> in
            let words = SchoolRetrieval.terms(line)
            for term in words { counts[term,default:0] += 1 }
            return words
        }
        var best = [(index:Int, score:Double)]()
        var seen = Set<String>()
        for i in lines.indices where seen.insert(lines[i]).inserted {
            if Task.isCancelled { return "" }
            let words = terms[i]
            let overlap = words.intersection(focus).count
            let frequent = words.reduce(0.0) { $0 + log(Double(counts[$1,default:1])) }
            let important = ItalianText.matches(ItalianText.fold(lines[i]), #"\d|\b(?:entro|termine|obbligatori\w*|modul\w*|consegn\w*|autorizz\w*|euro|uscita|ingresso|scaden\w*)\b"#)
            let score = Double(overlap * 20) + (important ? 6.0 : 0.0) + (i == 0 ? 2.0 : 0.0)
                + frequent / sqrt(Double(max(1,words.count)))
            best.append((i,score))
            best.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
            if best.count > limit { best.removeLast() }
        }
        return best.sorted { $0.index < $1.index }.map {
            let line = lines[$0.index]
            return String(line.prefix(480)) + (line.count > 480 ? "…" : "")
        }.joined(separator:"\n")
    }

    static func summarize(_ text: String, limit: Int = 5) async throws -> String {
        try requireAccess()
        try Task.checkCancellation()
        guard text.count <= 120_000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
        let result = excerpt(text,limit:limit)
        try Task.checkCancellation()
        try requireAccess()
        guard !result.isEmpty else { throw FRBError("Documento senza testo leggibile.") }
        return result
    }

    static func documentAnswer(_ pages: [SchoolPassage], query: String, limit: Int) async throws -> SchoolAnswer {
        let focus = ItalianText.keywords(query)
        let selected = SchoolRetrieval.select(pages,query:query)
        try Task.checkCancellation()
        guard !selected.isEmpty else { return SchoolAnswer(text:"Non ho trovato un passaggio pertinente nei documenti leggibili.") }
        let results = selected.prefix(limit).map { page in
            page.title + "\n" + excerpt(page.body,focus:focus,limit:2)
        }
        return SchoolAnswer(text:results.joined(separator:"\n\n"))
    }
}
