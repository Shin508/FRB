import Foundation

struct WeekLesson: Codable, Equatable {
    let day: Int
    let minutes: Int
    let subject: String
}

enum WidgetSection: String, Codable {
    case books = "raccolte", circulars = "circolari", agenda, tasks = "attivita", week = "orario"

    var url: URL { URL(string: "stefy://" + rawValue)! }
    static let settings = URL(string: "stefy://widget")!
}

// Nessun modello SwiftData o EventKit passa all'estensione.
struct WidgetItem: Codable, Equatable {
    let title: String
    var date: Date?
    var detail = ""
    var source: String?
    var publicFeed = false
    var end: Date?
    var allDay = false
    var reminder = false
    var completed: Int?
    var total: Int?

    func destination(in section: WidgetSection) -> URL {
        if section == .agenda && reminder { return URL(string:"stefy://promemoria")! }
        if section == .circulars, let source {
            var link = URLComponents(url:section.url,resolvingAgainstBaseURL:false)
            link?.queryItems = [URLQueryItem(name:publicFeed ? "pubblica" : "fonte",value:source)]
            return link?.url ?? section.url
        }
        return section.url
    }
}

// nil indica condivisione spenta, [] una sezione attiva senza elementi.
struct WidgetSnapshot: Codable, Equatable {
    static let limit = 5
    var theme = "Automatico"
    var week: [WeekLesson]?
    var books: [WidgetItem]?
    var circulars: [WidgetItem]?
    var filtered = false
    var tasks: [WidgetItem]?
    var agenda: [WidgetItem]?
    var agendaConnected = false

    func items(for section: WidgetSection, at date: Date) -> [WidgetItem]? {
        switch section {
        case .books: return books
        case .circulars: return circulars
        case .tasks: return tasks
        case .agenda: return agenda?.filter { ($0.end ?? .distantFuture) > date }
        case .week:
            guard let week else { return nil }
            guard let (day, rows) = WidgetData.next(date,week:week) else { return [] }
            return rows.map {
                WidgetItem(title:$0.subject, date:day, detail:String(format:"%02d:%02d",$0.minutes/60,$0.minutes%60))
            }
        }
    }

    func timelineDates(from now: Date, for section: WidgetSection) -> [Date] {
        let calendar = WidgetData.calendar
        let midnight = calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:now))!
        let changes = (items(for:section, at:now) ?? []).flatMap { item -> [Date] in
            switch section {
            case .agenda: return [item.date, item.end].compactMap { $0 }
            case .books, .tasks: return [item.date].compactMap { $0 }
            default: return []
            }
        }
        return [now] + Set(changes.filter { $0 > now && $0 < midnight }).sorted() + [midnight]
    }

    func circularSource(for url: URL) -> String? {
        guard url.scheme == "stefy", url.host == WidgetSection.circulars.rawValue,
              let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems else { return nil }
        if let source = query.first(where: { $0.name == "pubblica" })?.value,
           let link = URL(string:source), SchoolRSS.isArticle(link) { return source }
        guard let source = query.first(where: { $0.name == "fonte" })?.value,
              circulars?.contains(where: { $0.source == source }) == true else { return nil }
        return source
    }
}

enum WidgetData {
    // La rifirma può rimappare il gruppo originale, anche per la sola estensione.
    static func groupCandidates(original: String, remapped: [String], appID: String?) -> [String] {
        guard original.hasPrefix("group."), original.count > 6 else { return [] }
        var result = [original]
        for group in remapped where group.hasPrefix(original + ".") && !result.contains(group) {
            result.append(group)
        }
        if let appID, !appID.isEmpty, !result.contains("group." + appID) {
            result.append("group." + appID)
        }
        return result
    }

    static let groupID: String? = {
        let bundle = Bundle.main
        let host = bundle.bundleURL.pathExtension == "appex"
            ? Bundle(url:bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) : bundle
        let base = bundle.object(forInfoDictionaryKey:"FRBAppGroup") as? String ?? ""
        let groups = [host, bundle].compactMap { $0?.object(forInfoDictionaryKey:"ALTAppGroups") }.flatMap { raw in
            (raw as? [String]) ?? (raw as? String).map { [$0] } ?? []
        }
        return groupCandidates(original:base,remapped:groups,appID:host?.bundleIdentifier).first {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:$0) != nil
        }
    }()

    static var container: URL? {
        guard let groupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:groupID)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/Rome")!
        calendar.locale = Locale(identifier:"it_IT")
        return calendar
    }

    private struct Envelope: Codable {
        let id: UUID
        let snapshot: WidgetSnapshot
    }
    private struct Receipt: Codable {
        let id: UUID
        let date: Date
    }

    private static let filename = "FRB-widget.json"
    private static let receipt = "FRB-widget-read.json"

    private static func envelope(in folder: URL) -> Envelope? {
        guard let data = try? Data(contentsOf:folder.appendingPathComponent(filename)) else { return nil }
        return try? JSONDecoder().decode(Envelope.self,from:data)
    }

    // Solo la timeline dell’estensione conferma la lettura, mai l’app o la galleria.
    static func read(from folder: URL? = container, confirm: Bool = false) -> WidgetSnapshot? {
        guard let folder, let entry = envelope(in:folder) else { return nil }
        if confirm, let data = try? JSONEncoder().encode(Receipt(id:entry.id,date:.now)) {
            try? data.write(to:folder.appendingPathComponent(receipt),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        }
        return entry.snapshot
    }

    static func lastRead(in folder: URL? = container) -> Date? {
        guard let folder, let current = envelope(in:folder),
              let data = try? Data(contentsOf:folder.appendingPathComponent(receipt)),
              let value = try? JSONDecoder().decode(Receipt.self,from:data), value.id == current.id else { return nil }
        return value.date
    }

    // Scrittura sincrona prima di chiedere il ricaricamento a WidgetKit.
    static func replace(_ snapshot: WidgetSnapshot?, in folder: URL? = container) throws -> Bool {
        guard let folder else { return false }
        let url = folder.appendingPathComponent(filename)
        if let snapshot {
            guard read(from:folder) != snapshot else { return false }
            let data = try JSONEncoder().encode(Envelope(id:UUID(),snapshot:snapshot))
            try data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        } else {
            let exists = FileManager.default.fileExists(atPath:url.path)
            if exists { try FileManager.default.removeItem(at:url) }
            let receiptURL = folder.appendingPathComponent(receipt)
            if FileManager.default.fileExists(atPath:receiptURL.path) {
                try? FileManager.default.removeItem(at:receiptURL)
            }
            return exists
        }
        return true
    }

    static func removeLegacyCopies(from store: UserDefaults) -> Bool {
        var changed = false
        for key in ["week","FRB.widget.v1"] where store.object(forKey:key) != nil {
            store.removeObject(forKey:key)
            changed = true
        }
        return changed
    }

    static func next(_ date: Date, week: [WeekLesson]) -> (Date,[WeekLesson])? {
        let c = calendar
        for offset in 1...7 {
            let day = c.date(byAdding:.day,value:offset,to:c.startOfDay(for:date))!
            let rows = week.filter { $0.day == c.component(.weekday,from:day) }.sorted { $0.minutes < $1.minutes }
            if !rows.isEmpty { return (day,rows) }
        }
        return nil
    }
}
