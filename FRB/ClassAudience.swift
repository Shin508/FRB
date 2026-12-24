import Foundation

enum SchoolSite: String, Codable, CaseIterable, Sendable {
    case belpasso = "Belpasso"
    case biancavilla = "Biancavilla"
    case paterno = "Paternò"

    var key: String { ItalianText.fold(rawValue) }

    static func mentioned(in text: String) -> SchoolSite? {
        let folded = ItalianText.fold(text)
        let matches = allCases.filter { ItalianText.matches(folded, #"\b"# + $0.key + #"\b"#) }
        return matches.count == 1 ? matches[0] : nil
    }
}

enum ClassAudience: Equatable {
    case included, excluded, uncertain, unspecified

    var label: String {
        switch self {
        case .included: return "Per la tua classe"
        case .excluded: return "Altre classi"
        case .uncertain: return "Destinatari da verificare"
        case .unspecified: return "Classe non specificata"
        }
    }
}

enum StudyTrack: String, CaseIterable, Sendable {
    case informatica = "Informatica"
    case elettronica = "Elettronica"
    case liceo = "Liceo"
    case itis = "ITIS"
    case ipsia = "IPSIA"
    case ipsasr = "IPSASR"

    var institute: Self {
        switch self {
        case .informatica, .elettronica: .itis
        default: self
        }
    }

    // Sigle usate nei titoli dell’archivio, comprese le forme unite alla sezione.
    private static let names = try! NSRegularExpression(pattern: #"""
        (?x)
        (?:\b|(?<=\b[1-5][a-z]))
        (?<!posta\h)(?<!firma\h)(?<!ingegneria\h)(?<!laboratorio\hdi\h)(?<!laboratorio\hd['’])
        (informatica|inf|(?<=\b[1-5][a-z]\h?)info|elettronica|elettrotecnica|elettr|eln|elt|el|liceo|lic|ls|
         i\.?\h?t\.?\h?i(?:\.?\h?s)?|i\.?p\.?s\.?i\.?a|i\.?p\.?s\.?a\.?s\.?r|i\.?p\.?a\.?a)\b
        """#)

    static func mentioned(in folded: String) -> Set<Self> {
        var result = Set<Self>()
        for match in SchoolDay.captures(names,in:folded) {
            switch match[1].replacingOccurrences(of:".",with:"") {
            case "inf","info","informatica": result.insert(.informatica)
            case "el","eln","elt","elettr","elettronica","elettrotecnica": result.insert(.elettronica)
            case "liceo","lic","ls": result.insert(.liceo)
            case "ipsia": result.insert(.ipsia)
            case "ipsasr","ipaa": result.insert(.ipsasr)
            default: result.insert(.itis)
            }
        }
        if result.contains(.informatica) || result.contains(.elettronica) { result.remove(.itis) }
        return result
    }
}

/// Confronta solo gli attributi scolastici riconosciuti, senza salvare un secondo profilo.
struct StudentClass: Equatable, Sendable {
    private let grade: Int?
    let track: StudyTrack?
    let site: SchoolSite?
    let code: String
    var hasClass: Bool { !code.isEmpty }
    var filterTitle: String {
        hasClass ? "La mia classe" : (track != nil ? "Il mio indirizzo" : "La mia sede")
    }
    var label: String {
        [code, track?.rawValue ?? "", site?.rawValue ?? ""].filter { !$0.isEmpty }.joined(separator:" · ")
    }
    var recipient: String {
        (hasClass ? "la " : (track != nil ? "l’indirizzo " : "la sede di ")) + label
    }

    private static let names = ["prima","seconda","terza","quarta","quinta"]
    private static let roman = ["I","II","III","IV","V"]
    // Nei titoli tutti maiuscoli «IIS», «IN» e «IL» sono molto più spesso sigle o parole.
    private static let ambiguous: Set<String> = ["IL","IN","IO","IT","IIS","VI","II","III","IV"]
    private static let classes = try! NSRegularExpression(pattern:
        #"\b([1-5]|(?i:prima|seconda|terza|quarta|quinta)|III|II|IV|I|V)[ª°º^]?\h*(?i:sez(?:ione)?\.?\h*)?([A-Za-z])(?:\b|(?=(?i:inf|info|eln|elt|el|lic|ls|informatica|elettronica|liceo)\b))"#)
    private static let years = try! NSRegularExpression(pattern:
        #"\b(?:class[ei]\s+(prima|seconda|terza|quarta|quinta|[1-5])[ª°º]?|(prime|seconde|terze|quarte|quinte)|((?:primo |secondo )?biennio|triennio)(?!\s+20\d\d))\b"#)
    // Una città citata come meta di una visita non identifica il plesso dei destinatari.
    // Ammette le varianti storiche di Efesto e Asero, scartando le intestazioni con luogo e data.
    private static let campuses = try! NSRegularExpression(pattern: #"""
        (?x)
        (?:
            \b(?:sed[ei]|pless[oi]|i\.?p\.?(?:s\.?i\.?a|s\.?a\.?s\.?r|a\.?a))\b
            (?:[\h.,:«»“”"’'–-]*
                (?:di|del|dell|centrale|scolastic[aoie]|corso\h+ida|i\.?t\.?i\.?s|
                   i\.?p\.?(?:s\.?i\.?a|s\.?a\.?s\.?r|a\.?a)|liceo|efesto|s(?:anto|[.’'])?\h*asero)\b
            ){0,6}[\h.,:«»“”"’'–-]*
          | \b(?:studenti|alunni|classi|[1-5][ª°º^]?\h?[a-z]|itis|liceo)\h+(?:di\h+)?
          | [;:–-]\h*
          | (?:^|\n)\h*(?!(?:belpasso|biancavilla|paterno)\h*,?\h*(?:li\h*)?\d{1,2}(?:[./-]\d|\h+[a-z]{3,}))
        )
        ((?:belpasso|biancavilla|paterno)\b
         (?:\h*(?:,|/|e|–|-)\h*(?:di\h+)?(?:belpasso|biancavilla|paterno)\b)*)
        """#)
    private static let exclusion = try! NSRegularExpression(pattern:
        #"(?i)\b(?:tranne|eccetto|esclus[aeio]|ad eccezione (?:di|del(?:la|le)?))\b"#)

    private static func identifiers(_ text: String) -> [(code: String, range: Range<String.Index>)] {
        classes.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap { match in
            guard let range = Range(match.range,in:text),
                  let yearRange = Range(match.range(at:1),in:text),
                  let sectionRange = Range(match.range(at:2),in:text) else { return nil }
            let word = String(text[yearRange])
            let section = String(text[sectionRange])
            let numeral = roman.firstIndex(of:word)
            if numeral != nil && (section != section.uppercased() || ambiguous.contains(String(text[range]))) { return nil }
            let index = names.firstIndex(of:word.lowercased()) ?? numeral
            guard let year = Int(word) ?? index.map({ $0 + 1 }) else { return nil }
            // Evita «3 e 4 marzo» e «prima di ...» come sezioni.
            if ["e","a"].contains(section) && text[range].contains(" ") { return nil }
            return ("\(year)" + section.uppercased(),range)
        }
    }

    init?(_ raw: String, site: SchoolSite? = nil, profile: StudentClass? = nil, allowTrackOnly: Bool = true) {
        let id = Self.identifiers(raw).first?.code ?? ""
        let tracks = StudyTrack.mentioned(in:ItalianText.fold(raw))
        let explicit = tracks.count == 1 ? tracks.first : nil
        guard !id.isEmpty || site != nil || (allowTrackOnly && explicit != nil) else { return nil }
        code = id
        grade = Int(id.prefix(1))
        let same = profile?.code == id && (tracks.isEmpty || explicit?.institute == profile?.track?.institute)
        track = same && (tracks.isEmpty || explicit == .itis) ? profile?.track : explicit
        self.site = site ?? SchoolSite.mentioned(in:raw) ?? (same ? profile?.site : nil)
    }

    static func sites(in text: String) -> Set<SchoolSite> {
        var result = Set<SchoolSite>()
        for match in SchoolDay.captures(campuses, in:text) {
            for site in SchoolSite.allCases where match[1].contains(site.key) { result.insert(site) }
        }
        return result
    }

    private func group(_ raw: String) -> ClassAudience {
        let text = ItalianText.fold(raw)
        let ids = Self.identifiers(raw)
        var grades = Set<Int>()
        for match in SchoolDay.captures(Self.years,in:text) {
            switch match[3] {
            case "triennio": grades.formUnion([3,4,5])
            case "secondo biennio": grades.formUnion([3,4])
            case "biennio","primo biennio": grades.formUnion([1,2])
            default:
                let name = match[1].isEmpty ? String(match[2].dropLast()) + "a" : match[1]
                if let year = Int(name) ?? Self.names.firstIndex(of:name).map({ $0 + 1 }) { grades.insert(year) }
            }
        }
        var tracks = StudyTrack.mentioned(in:text)
        let sites = Self.sites(in:text)
        if let site, !sites.isEmpty && !sites.contains(site) { return .excluded }
        if grade != nil && !ids.isEmpty && !ids.contains(where:{ $0.code == code }) { return .excluded }
        if let grade, ids.isEmpty && !grades.isEmpty && !grades.contains(grade) { return .excluded }

        // Mantieni insieme le sezioni e il rispettivo indirizzo, anche con intestazioni di riga.
        if tracks.count > 1, ids.count > 1, hasClass {
            tracks = tracksForClass(in:raw)
            if tracks.isEmpty { return .uncertain }
        }
        if let track, !tracks.isEmpty, !tracks.contains(track), !tracks.contains(track.institute) {
            if tracks.contains(where:{ $0.institute == track }) { return .uncertain }
            return .excluded
        }
        if grade == nil && (!ids.isEmpty || !grades.isEmpty) { return .uncertain }
        if site == nil && !sites.isEmpty {
            guard let track, tracks.contains(track) || tracks.contains(track.institute),
                  [.itis,.liceo].contains(track.institute), sites.contains(.belpasso) else { return .uncertain }
        }
        if track == nil && !tracks.isEmpty && (sites.isEmpty || !tracks.isDisjoint(with:[.informatica,.elettronica,.liceo,.itis])) {
            return .uncertain
        }
        let everyone = ItalianText.matches(text,#"\b(?:tutte le (?:classi|sedi)|tutti (?:gli studenti|gli alunni|i plessi))\b"#)
        if !ids.isEmpty || !grades.isEmpty || !tracks.isEmpty || !sites.isEmpty || everyone { return .included }
        return .unspecified
    }

    private func tracksForClass(in raw: String) -> Set<StudyTrack> {
        var own = Set<StudyTrack>()
        var heading = Set<StudyTrack>()
        for line in raw.split(whereSeparator:{ $0.isNewline || $0 == ";" }) {
            let row = String(line)
            let ids = Self.identifiers(row)
            let prefix = row[..<(ids.first?.range.lowerBound ?? row.endIndex)]
            let named = StudyTrack.mentioned(in:ItalianText.fold(String(prefix)))
            if !named.isEmpty { heading = named }
            // In «3B e 3C Informatica, 4A Elettronica» l’indirizzo segue l’ultima sezione del gruppo.
            var next = Set<StudyTrack>()
            var end = row.endIndex
            for entry in ids.reversed() {
                let part = String(row[entry.range.lowerBound..<end])
                let suffix = StudyTrack.mentioned(in:ItalianText.fold(part))
                if !suffix.isEmpty { next = suffix }
                if entry.code == code { own.formUnion(next.isEmpty ? heading : next) }
                end = entry.range.lowerBound
            }
        }
        return own
    }

    func audience(_ text: String) -> ClassAudience {
        if let match = Self.exclusion.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
           let range = Range(match.range,in:text) {
            let excluded = String(text[range.upperBound...].prefix { !".;\n".contains($0) })
            let exception = group(excluded.trimmingCharacters(in:.whitespaces))
            if exception == .included { return .excluded }
            if exception != .excluded { return .uncertain }
            return group(String(text[..<range.lowerBound]))
        }
        return group(text)
    }

    func audience(of item: Bulletin) -> ClassAudience {
        let content = item.body.isEmpty ? item.description : item.body
        let title = audience(item.title)
        if title == .excluded { return .excluded }
        if content.isEmpty { return title == .unspecified ? .uncertain : title }
        // Non associare la classe di una riga al plesso di un'altra riga.
        if let site, Self.sites(in:ItalianText.fold(content)).count > 1 {
            var groups = [(sites:Set<SchoolSite>, text:String)]()
            for line in content.split(whereSeparator:{ $0.isNewline || $0 == ";" }) {
                let sites = Self.sites(in:ItalianText.fold(String(line)))
                if !sites.isEmpty { groups.append((sites,String(line))) }
                else if !groups.isEmpty { groups[groups.count-1].text += "\n" + String(line) }
            }
            if groups.count > 1 {
                let own = groups.filter { $0.sites.contains(site) }.map { audience($0.text) }
                if own.contains(.included) { return .included }
                return own.contains(.uncertain) ? .uncertain : .excluded
            }
        }
        let result = audience(item.title + "\n" + content)
        if result == .unspecified && item.body.isEmpty { return .uncertain }
        return result
    }

    func label(for audience: ClassAudience) -> String {
        if !hasClass, track != nil {
            if audience == .included { return "Per il tuo indirizzo" }
            if audience == .excluded { return "Altri destinatari" }
            return audience.label
        }
        if !hasClass {
            if audience == .included { return "Per la tua sede" }
            if audience == .excluded { return "Altre sedi" }
        }
        return audience.label
    }
}
