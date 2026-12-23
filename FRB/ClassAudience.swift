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

/// Confronta solo gli attributi scolastici riconosciuti, senza salvare un secondo profilo.
struct StudentClass: Equatable, Sendable {
    private let grade: Int?
    private let course: String?
    private let school: String?
    let site: SchoolSite?
    let code: String
    var hasClass: Bool { !code.isEmpty }
    var label: String {
        [code, site?.rawValue ?? ""].filter { !$0.isEmpty }.joined(separator:" · ")
    }

    private static let names = ["prima","seconda","terza","quarta","quinta"]
    private static let roman = ["I","II","III","IV","V"]
    // Nei titoli tutti maiuscoli «IIS», «IN» e «IL» sono molto più spesso sigle o parole.
    private static let ambiguous: Set<String> = ["IL","IN","IO","IT","IIS","VI","II","III","IV"]
    private static let classes = try! NSRegularExpression(pattern:
        #"\b([1-5]|(?i:prima|seconda|terza|quarta|quinta)|III|II|IV|I|V)[ª°º^]?\s*([A-Za-z])\b"#)
    private static let years = try! NSRegularExpression(pattern:
        #"\b(?:class[ei]\s+(prima|seconda|terza|quarta|quinta|[1-5])[ª°º]?|(prime|seconde|terze|quarte|quinte)|((?:primo |secondo )?biennio|triennio)(?!\s+20\d\d))\b"#)
    private static let targets = try! NSRegularExpression(pattern:
        #"\b(i\.?\s?t\.?\s?i\.?\s?s?|ipsia|ipsasr|liceo|informatica|inf|elettronica|elettrotecnica)\b"#)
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

    private static func identifiers(_ text: String) -> [String] {
        SchoolDay.captures(classes,in:text).compactMap { match in
            let word = match[1]
            let numeral = roman.firstIndex(of:word)
            if numeral != nil && (match[2] != match[2].uppercased() || ambiguous.contains(match[0])) { return nil }
            let index = names.firstIndex(of:word.lowercased()) ?? numeral
            guard let year = Int(word) ?? index.map({ $0 + 1 }) else { return nil }
            // Evita «3 e 4 marzo» e «prima di ...» come sezioni.
            if ["e","a"].contains(match[2]) && match[0].contains(" ") { return nil }
            return "\(year)" + match[2].uppercased()
        }
    }

    private struct Tracks {
        var schools = Set<String>()
        var courses = Set<String>()

        init(_ text: String) {
            for match in SchoolDay.captures(StudentClass.targets,in:text) {
                switch match[0] {
                case "liceo","ipsia","ipsasr": schools.insert(match[0])
                case "inf","informatica","elettronica","elettrotecnica":
                    courses.insert(match[0] == "inf" ? "informatica" : match[0])
                    schools.insert("itis")
                default: schools.insert("itis")
                }
            }
        }
    }

    init?(_ raw: String, site: SchoolSite? = nil, profile: StudentClass? = nil) {
        let id = Self.identifiers(raw).first ?? ""
        guard !id.isEmpty || site != nil else { return nil }
        code = id
        grade = Int(id.prefix(1))
        let tracks = Tracks(ItalianText.fold(raw))
        let same = profile?.code == id && (tracks.schools.isEmpty || tracks.schools.first == profile?.school)
        course = tracks.courses.first ?? (same ? profile?.course : nil)
        school = tracks.schools.first ?? (same ? profile?.school : nil)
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
        let tracks = Tracks(text)
        let sites = Self.sites(in:text)
        if let site, !sites.isEmpty && !sites.contains(site) { return .excluded }
        if grade == nil && (!ids.isEmpty || !grades.isEmpty) { return .uncertain }
        if !ids.isEmpty && !ids.contains(code) { return .excluded }
        if let grade, ids.isEmpty && !grades.isEmpty && !grades.contains(grade) { return .excluded }
        if let school, !tracks.schools.isEmpty && !tracks.schools.contains(school) { return .excluded }
        if let course, !tracks.courses.isEmpty && !tracks.courses.contains(course) && tracks.schools.count == 1 { return .excluded }
        if site == nil && !sites.isEmpty { return .uncertain }
        if (school == nil && !tracks.schools.isEmpty && sites.isEmpty) || (course == nil && !tracks.courses.isEmpty) { return .uncertain }
        let everyone = ItalianText.matches(text,#"\b(?:tutte le (?:classi|sedi)|tutti (?:gli studenti|gli alunni|i plessi))\b"#)
        if !ids.isEmpty || !grades.isEmpty || !tracks.schools.isEmpty || !sites.isEmpty || everyone { return .included }
        return .unspecified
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
        if !hasClass {
            if audience == .included { return "Per la tua sede" }
            if audience == .excluded { return "Altre sedi" }
        }
        return audience.label
    }
}
