import Foundation
import SwiftData

struct Attachment: Codable, Hashable {
    let url: URL
    let name: String
}

struct Bulletin: Codable, Hashable, Identifiable {
    var id: String { url.absoluteString }
    let url: URL
    let title, published, description, body, revision: String
    let attachments: [Attachment]
}

@Model final class SavedBulletin {
    @Attribute(.unique) var source: String
    var data: Data
    var summary = ""
    // Le sintesi precedenti contenevano interi paragrafi. Rigenerarle al primo tocco.
    private static let briefPrefix = "In breve\n"
    var brief: String {
        get { summary.hasPrefix(Self.briefPrefix) ? String(summary.dropFirst(Self.briefPrefix.count)) : "" }
        set { summary = newValue.isEmpty ? "" : Self.briefPrefix + newValue }
    }
    var indexedTitle = ""
    var indexedDate = ""
    var value: Bulletin? { try? JSONDecoder().decode(Bulletin.self, from: data) }
    init(_ item: Bulletin) throws {
        source = item.id
        data = try JSONEncoder().encode(item)
        indexedTitle = item.title
        indexedDate = item.published
    }
    func update(_ item: Bulletin) throws {
        data = try JSONEncoder().encode(item)
        indexedTitle = item.title
        indexedDate = item.published
    }
}

@Model final class Lesson {
    var subject: String
    var day: Int
    var start: Int
    var end: Int
    var teacher = ""
    var room = ""
    var notes = ""
    init(_ subject: String, day: Int, start: Int, end: Int) {
        self.subject = subject
        self.day = day
        self.start = start
        self.end = end
    }
}

@Model final class Assignment {
    var alertID = UUID().uuidString
    var title: String
    var due: Date
    var subject = ""
    var kind = "Compito"
    var notes = ""
    var priority = "Normale"
    var done = false
    var source = ""
    var documentIDs: [String] = []
    init(_ title: String, due: Date) {
        self.title = title
        self.due = due
    }
}

@Model final class CollectionBook {
    var alertID = UUID().uuidString
    var title: String
    var source: String
    var due: Date?
    var notes = ""
    // Existing books tracked both requirements.
    var closed: Bool = false
    var unassignedCents: Int = 0
    var unassignedForms: Int = 0
    var tracksPayment: Bool = true
    var tracksForm: Bool = true
    var cents = 0
    @Relationship(deleteRule: .cascade) var people: [Participant] = []
    init(_ title: String, source: String) {
        self.title = title
        self.source = source
    }
}

@Model final class Participant {
    var alias: String
    var payment = "In attesa"
    var form = "In attesa"
    var notes = ""
    init(_ alias: String) { self.alias = alias }
}

@Model final class SchoolFile {
    @Attribute(.unique) var digest: String
    var name: String
    var category = "Scuola"
    var source = ""
    var ext: String
    @Attribute(.externalStorage) var contents: Data
    init(name: String, ext: String, data: Data, digest: String) {
        self.name = name
        self.ext = ext
        self.contents = data
        self.digest = digest
    }
}

@Model final class ChatLine {
    var date: Date
    var conversationID: String?
    var bulletinSource: String?
    var sourceLinks: [String]?
    var role: String
    var text: String
    init(_ role: String, _ text: String) {
        self.date = .now
        self.role = role
        self.text = text
    }
}

enum SchoolTime {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }
    static let weekdays = ["Domenica","Lunedì","Martedì","Mercoledì","Giovedì","Venerdì","Sabato"]
    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func nextDay(_ days: Set<Int>, from date: Date = .now) -> Date? {
        guard !days.isEmpty else { return nil }
        let calendar = Self.calendar
        let today = calendar.startOfDay(for: date)
        for offset in 1...7 {
            if let next = calendar.date(byAdding: .day, value: offset, to: today),
               days.contains(calendar.component(.weekday, from: next)) { return next }
        }
        return nil
    }
}

struct FRBError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

