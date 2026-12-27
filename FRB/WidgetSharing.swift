import EventKit
import SwiftData
import SwiftUI
import WidgetKit

@MainActor
enum WidgetSharing {
    static let switches = ["shareWeek", "widgetBooks", "widgetCirculars", "widgetPersonal", "widgetAgenda", "widgetTasks"]
    static let reload = Notification.Name("FRBReloadWidgets")

    static func publish(_ snapshot: WidgetSnapshot?, force: Bool = false) {
        guard !FRBApp.testing else { return }
        let locked = !FRBSpace.available || FRBSpace.defaults.bool(forKey:"lock")
        guard let id = WidgetData.groupID else { return }
        let legacy = UserDefaults(suiteName:id).map { WidgetData.removeLegacyCopies(from:$0) } ?? false
        do {
            let changed = try WidgetData.replace(locked ? nil : snapshot)
            FRBSpace.defaults.removeObject(forKey:"widgetWriteFailed")
            if changed || legacy || force { WidgetCenter.shared.reloadAllTimelines() }
        } catch {
            // Una copia precedente può contenere dati non più autorizzati.
            _ = try? WidgetData.replace(nil)
            FRBSpace.defaults.set(true,forKey:"widgetWriteFailed")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func erase() {
        for key in switches { FRBSpace.defaults.removeObject(forKey:key) }
        publish(nil)
    }

    static func title(_ text: String) -> String {
        String(text.prefix(160)).trimmingCharacters(in:.whitespacesAndNewlines)
    }

    static func books(_ books: [CollectionBook]) -> [WidgetItem] {
        books.filter { !$0.isFinished }.sorted { a, b in
            if a.due == b.due { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }.prefix(WidgetSnapshot.limit).map {
            WidgetItem(title:title($0.title), date:$0.due, detail:$0.kind.rawValue,
                       completed:$0.finishedCount, total:$0.people.count)
        }
    }

    static func tasks(_ tasks: [Assignment]) -> [WidgetItem] {
        tasks.filter { !$0.done }.sorted { $0.due < $1.due }.prefix(WidgetSnapshot.limit).map {
            WidgetItem(title:title($0.title), date:$0.due, detail:title($0.subject.isEmpty ? $0.kind : $0.subject))
        }
    }

    static func circulars(_ rows: [SavedBulletin]) -> [WidgetItem] {
        rows.prefix(WidgetSnapshot.limit).map {
            WidgetItem(title:title($0.indexedTitle), detail:SchoolDay.publication($0.indexedDate), source:$0.source)
        }
    }

    // Il controllo RSS in background può usare un altro ModelContext, senza alcuna scena.
    static func refreshCirculars(_ db: ModelContext) {
        let prefs = FRBSpace.defaults
        guard prefs.bool(forKey:"widgetCirculars"), !prefs.bool(forKey:"lock"),
              var current = WidgetData.read(), !current.filtered,
              let rows = try? db.fetch(SavedBulletin.archive(limit:WidgetSnapshot.limit)) else { return }
        current.circulars = circulars(rows)
        publish(current)
    }

    static func agenda(_ agenda: Agenda, at now: Date) -> [WidgetItem] {
        var items: [WidgetItem] = []
        if agenda.connected(.event) {
            for event in agenda.events where event.endDate > now {
                items.append(WidgetItem(title:title(event.title ?? "Evento"), date:event.startDate,
                                        end:event.endDate, allDay:event.isAllDay))
            }
        }
        if agenda.connected(.reminder) {
            for reminder in agenda.reminders where !reminder.isCompleted {
                let parts = reminder.dueDateComponents
                items.append(WidgetItem(title:title(reminder.title ?? "Promemoria"),
                                        date:SchoolTime.reminderDate(parts), allDay:parts?.hour == nil, reminder:true))
            }
        }
        return Array(items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }.prefix(12))
    }
}

// Osserva anche i cambiamenti dei singoli partecipanti e delle scadenze in SwiftData.
struct WidgetPublisher: View {
    let lessons: [Lesson]
    let tasks: [Assignment]
    let books: [CollectionBook]
    @EnvironmentObject private var agenda: Agenda
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CircularSync
    @AppStorage("theme") private var theme = "Automatico"
    @AppStorage("lock") private var locked = false
    @AppStorage("shareWeek") private var shareWeek = false
    @AppStorage("widgetBooks") private var shareBooks = false
    @AppStorage("widgetTasks") private var shareTasks = false
    @AppStorage("widgetCirculars") private var shareCirculars = false
    @AppStorage("widgetPersonal") private var personal = false
    @AppStorage("widgetAgenda") private var shareAgenda = false

    private var snapshot: WidgetSnapshot {
        var result = WidgetSnapshot(theme:theme)
        if shareWeek {
            result.week = lessons.map { WeekLesson(day:$0.day,minutes:$0.start,subject:$0.subject) }
        }
        if shareBooks { result.books = WidgetSharing.books(books) }
        if shareTasks { result.tasks = WidgetSharing.tasks(tasks) }
        if shareAgenda {
            result.agendaConnected = agenda.connected(.event) || agenda.connected(.reminder)
            result.agenda = WidgetSharing.agenda(agenda,at:.now)
        }
        return result
    }

    var body: some View {
        if !locked && !FRBApp.testing {
            if shareCirculars {
                let filtered = personal && account.student != nil
                let matches = filtered && account.student == sync.student ? Array(sync.included) : []
                WidgetCirculars(snapshot:snapshot, sources:filtered ? matches : nil)
            } else {
                WidgetWriter(snapshot:snapshot)
            }
        }
    }
}

private struct WidgetCirculars: View {
    let snapshot: WidgetSnapshot
    @Query private var rows: [SavedBulletin]

    init(snapshot: WidgetSnapshot, sources: [String]?) {
        var request = SavedBulletin.archive(limit:WidgetSnapshot.limit)
        var value = snapshot
        if let sources {
            request.predicate = #Predicate<SavedBulletin> { sources.contains($0.source) }
            value.filtered = true
        }
        self.snapshot = value
        _rows = Query(request)
    }

    var body: some View {
        var value = snapshot
        value.circulars = WidgetSharing.circulars(rows)
        return WidgetWriter(snapshot:value)
    }
}

private struct WidgetWriter: View {
    let snapshot: WidgetSnapshot
    private let owner = FRBSpace.domain

    var body: some View {
        Color.clear
            .onChange(of:snapshot,initial:true) { _, value in if owner == FRBSpace.domain { WidgetSharing.publish(value) } }
            .onReceive(NotificationCenter.default.publisher(for:WidgetSharing.reload)) { _ in
                if owner == FRBSpace.domain { WidgetSharing.publish(snapshot,force:true) }
            }
    }
}
