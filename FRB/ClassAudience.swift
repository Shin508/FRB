import Foundation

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
struct StudentClass {
    private let grade: Int
    private let section: String
    private let course: String?
    private let school: String?
    private let site: String?
    var code: String { "\(grade)" + section.uppercased() }

    private static let names = ["prima","seconda","terza","quarta","quinta"]
    private static let roman = ["I","II","III","IV","V"]
    // Nei titoli tutti maiuscoli «IIS», «IN» e «IL» sono molto più spesso sigle o parole.
    private static let ambiguous: Set<String> = ["IL","IN","IO","IT","IIS","VI","II","III","IV"]
    private static let classes = try! NSRegularExpression(pattern:
        #"\b([1-5]|(?i:prima|seconda|terza|quarta|quinta)|III|II|IV|I|V)[ª°º^]?\s*([A-Za-z])\b"#)
    private static let years = try! NSRegularExpression(pattern:
        #"\b(?:class[ei]\s+(prima|seconda|terza|quarta|quinta|[1-5])[ª°º]?|(prime|seconde|terze|quarte|quinte)|((?:primo |secondo )?biennio|triennio)(?!\s+20\d\d))\b"#)
    private static let targets = try! NSRegularExpression(pattern:
        #"\b(i\.?\s?t\.?\s?i\.?\s?s?|ipsia|liceo|informatica|inf|elettronica|elettrotecnica|biancavilla|belpasso|paterno)\b"#)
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
        var sites = Set<String>()

        init(_ text: String) {
            for match in SchoolDay.captures(StudentClass.targets,in:text) {
                switch match[0] {
                case "liceo","ipsia": schools.insert(match[0])
                case "inf","informatica","elettronica","elettrotecnica":
                    courses.insert(match[0] == "inf" ? "informatica" : match[0])
                    schools.insert("itis")
                case "biancavilla","belpasso","paterno": sites.insert(match[0])
                default: schools.insert("itis")
                }
            }
        }
    }

    init?(_ raw: String, profile: StudentClass? = nil) {
        guard let id = Self.identifiers(raw).first, let year = Int(id.prefix(1)) else { return nil }
        grade = year
        section = String(id.suffix(1))
        let tracks = Tracks(ItalianText.fold(raw))
        let same = profile?.code == id && (tracks.schools.isEmpty || tracks.schools.first == profile?.school)
        course = tracks.courses.first ?? (same ? profile?.course : nil)
        school = tracks.schools.first ?? (same ? profile?.school : nil)
        site = tracks.sites.first ?? (same ? profile?.site : nil)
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
        if !ids.isEmpty && !ids.contains(code) { return .excluded }
        if ids.isEmpty && !grades.isEmpty && !grades.contains(grade) { return .excluded }
        if let school, !tracks.schools.isEmpty && !tracks.schools.contains(school) { return .excluded }
        if let course, !tracks.courses.isEmpty && !tracks.courses.contains(course) && tracks.schools.count == 1 { return .excluded }
        if let site, !tracks.sites.isEmpty && !tracks.sites.contains(site) { return .excluded }
        if school == nil && !tracks.schools.isEmpty || course == nil && !tracks.courses.isEmpty { return .uncertain }
        let everyone = ItalianText.matches(text,#"\b(?:tutte le classi|tutti (?:gli studenti|gli alunni|i plessi))\b"#)
        if !ids.isEmpty || !grades.isEmpty || !tracks.schools.isEmpty || everyone { return .included }
        return .unspecified
    }

    func audience(_ text: String) -> ClassAudience {
        if let match = Self.exclusion.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
           let range = Range(match.range,in:text) {
            let exception = group(String(text[range.upperBound...].prefix { !".;\n".contains($0) }))
            if exception == .included { return .excluded }
            if exception != .excluded { return .uncertain }
            return group(String(text[..<range.lowerBound]))
        }
        return group(text)
    }

    func audience(of item: Bulletin) -> ClassAudience {
        let content = item.body.isEmpty ? item.description : item.body
        let result = audience(item.title + "\n" + content)
        if result == .unspecified && item.body.isEmpty { return .uncertain }
        return result
    }
}
