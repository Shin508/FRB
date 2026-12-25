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
    var end: Date?
    var allDay = false
    var reminder = false
    var completed: Int?
    var total: Int?

    func destination(in section: WidgetSection) -> URL {
        if section == .agenda && reminder { return URL(string:"stefy://promemoria")! }
        if section == .circulars, let source {
            var link = URLComponents(url:section.url,resolvingAgainstBaseURL:false)
            link?.queryItems = [URLQueryItem(name:"fonte",value:source)]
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
              let source = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where: { $0.name == "fonte" })?.value,
              circulars?.contains(where: { $0.source == source }) == true else { return nil }
        return source
    }
}

enum WidgetData {
    static var defaults: UserDefaults? {
        guard let id = Bundle.main.object(forInfoDictionaryKey:"FRBAppGroup") as? String,!id.isEmpty,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:id) != nil else { return nil }
        return UserDefaults(suiteName:id)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/Rome")!
        calendar.locale = Locale(identifier:"it_IT")
        return calendar
    }

    private static let key = "FRB.widget.v1"

    static func read(from store: UserDefaults? = defaults) -> WidgetSnapshot? {
        guard let data = store?.data(forKey:key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self,from:data)
    }

    // Una sola sostituzione anche per il widget misto. Elimina la vecchia copia dell'orario.
    static func replace(_ snapshot: WidgetSnapshot?, in store: UserDefaults? = defaults) -> Bool {
        guard let store else { return false }
        let legacy = store.object(forKey:"week") != nil
        if legacy { store.removeObject(forKey:"week") }
        if let snapshot, let data = try? JSONEncoder().encode(snapshot) {
            guard read(from:store) != snapshot else { return legacy }
            store.set(data,forKey:key)
        } else {
            guard store.object(forKey:key) != nil else { return legacy }
            store.removeObject(forKey:key)
        }
        return true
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
