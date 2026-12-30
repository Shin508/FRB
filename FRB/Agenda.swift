import EventKit
import SwiftUI

enum NativeKind: String, CaseIterable { case event = "Evento", reminder = "Promemoria" }

extension SchoolTime {
    static func reminderDate(_ components: DateComponents?) -> Date? {
        guard var parts = components, parts.year != nil, parts.month != nil, parts.day != nil else { return nil }
        // Floating reminders (including all-day reminders) may have no calendar or zone.
        if parts.calendar == nil { parts.calendar = calendar }
        if parts.timeZone == nil { parts.timeZone = calendar.timeZone }
        return parts.date
    }
}

@MainActor final class Agenda: ObservableObject {
    let store = EKEventStore()
    @Published var events: [EKEvent] = []
    @Published var reminders: [EKReminder] = []
    @Published var status = ""
    @Published var hiddenCalendars = Set(FRBSpace.defaults.stringArray(forKey:"hiddenEventCalendars") ?? [])
    var personalCalendars:[EKCalendar] {
        store.calendars(for:.event).filter {
            $0.allowsContentModifications && !$0.isSubscribed && $0.type != .birthday && $0.type != .subscription
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    func setVisible(_ calendar:EKCalendar,visible:Bool) async {
        if visible { hiddenCalendars.remove(calendar.calendarIdentifier) }
        else { hiddenCalendars.insert(calendar.calendarIdentifier) }
        FRBSpace.defaults.set(Array(hiddenCalendars),forKey:"hiddenEventCalendars")
        await reload()
    }
    var owned: Set<String> { Set(FRBSpace.defaults.stringArray(forKey:"ownedEvents") ?? []) }
    func remember(_ id: String) { FRBSpace.defaults.set(Array(owned.union([id])),forKey:"ownedEvents") }
    private var revision = 0
    private var reloadID = 0

    func connected(_ kind: NativeKind) -> Bool {
        let type: EKEntityType = kind == .event ? .event : .reminder
        return FRBSpace.defaults.bool(forKey: "agenda." + kind.rawValue)
            && EKEventStore.authorizationStatus(for: type) == .fullAccess
    }

    func invalidate() {
        revision += 1
        reloadID += 1
        events = []
        reminders = []
        store.reset()
    }
    func disconnectAll() {
        revision += 1
        for kind in NativeKind.allCases {
            FRBSpace.defaults.removeObject(forKey: "agenda." + kind.rawValue)
        }
        events = []
        reminders = []
        status = ""
        hiddenCalendars = []
        store.reset()
    }

    func access(_ kind: NativeKind) async throws {
        let current = revision
        let allowed: Bool
        if kind == .event { allowed = try await store.requestFullAccessToEvents() }
        else { allowed = try await store.requestFullAccessToReminders() }
        guard current == revision else { throw CancellationError() }
        guard allowed else { throw FRBError("Accesso negato. Puoi modificarlo nelle Impostazioni di iOS.") }
        FRBSpace.defaults.set(true, forKey: "agenda." + kind.rawValue)
    }
    func reload() async {
        reloadID += 1
        let request = reloadID
        let current = revision
        let today = SchoolTime.calendar.startOfDay(for:.now)
        if connected(.event) {
            let until = SchoolTime.calendar.date(byAdding:.day,value:30,to:today)!
            let personal = personalCalendars.filter { !hiddenCalendars.contains($0.calendarIdentifier) }
            let ownedIDs = owned
            events = personal.isEmpty ? [] : store.events(matching:store.predicateForEvents(withStart:today,end:until,calendars:personal))
                .filter { $0.organizer == nil || $0.organizer?.isCurrentUser == true || ownedIDs.contains($0.calendarItemIdentifier) }
                .sorted { $0.startDate < $1.startDate }
        } else { events = [] }
        if connected(.reminder) {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting:nil,ending:nil,calendars:nil)
            let results: [EKReminder] = await withCheckedContinuation { continuation in
                store.fetchReminders(matching:predicate) { results in continuation.resume(returning:results ?? []) }
            }
            if request == reloadID && current == revision && connected(.reminder) { reminders = results }
        } else { reminders = [] }
    }
}

private struct OccurrenceID: Hashable {
    let calendarItem: String
    let date: Date
}

private extension EKEvent {
    var agendaID: OccurrenceID {
        OccurrenceID(calendarItem:calendarItemIdentifier, date:occurrenceDate ?? startDate)
    }
}

struct AgendaView: View {
    @EnvironmentObject var agenda: Agenda
    @State var kind: NativeKind = .event
    @State var new = false
    var body: some View {
        List {
            Picker("Mostra",selection:$kind) { ForEach(NativeKind.allCases,id:\.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            if !agenda.connected(kind) {
                VStack(spacing: 12) {
                    Notebook(symbol: kind == .event ? "calendar" : "bell.fill")
                    Text(kind == .event ? "Calendario Apple" : "Promemoria Apple")
                        .font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
                    Text("L’accesso completo consente di leggere e modificare gli elementi. Le modifiche possono sincronizzarsi con altri dispositivi. Puoi revocarlo nelle impostazioni di iOS.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.center).padding(.vertical, 16).frame(maxWidth: .infinity)
                Button("Collega " + (kind == .event ? "Calendario Apple":"Promemoria Apple")) {
                    Task { do { try await agenda.access(kind); await agenda.reload() } catch { agenda.status = error.localizedDescription } }
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            } else if kind == .event {
                let calendars = agenda.personalCalendars
                let owned = agenda.owned
                if calendars.count > 1 || calendars.contains(where: { agenda.hiddenCalendars.contains($0.calendarIdentifier) }) {
                    DisclosureGroup("Calendari visibili") {
                        ForEach(calendars,id:\.calendarIdentifier) { calendar in
                            Toggle(calendar.title,isOn:Binding(
                                get:{ !agenda.hiddenCalendars.contains(calendar.calendarIdentifier) },
                                set:{ value in Task { await agenda.setVisible(calendar,visible:value) } }))
                        }
                    }
                }
                Section("Prossimi 30 giorni") {
                    ForEach(agenda.events,id:\.agendaID) { event in
                        if owned.contains(event.calendarItemIdentifier) {
                            NavigationLink { NativeEditor(kind:.event,title:event.title,date:event.startDate,notes:event.notes ?? "",existing:event) } label: { eventRow(event) }
                        } else { eventRow(event) }
                    }
                    if agenda.events.isEmpty { Text("Nessun appuntamento").foregroundStyle(.secondary) }
                }
            } else {
                ForEach(agenda.reminders,id:\.calendarItemIdentifier) { item in
                    NavigationLink(item.title ?? "Promemoria") {
                        NativeEditor(kind:.reminder,title:item.title,date:SchoolTime.reminderDate(item.dueDateComponents) ?? Date(),notes:item.notes ?? "",existing:item)
                    }
                }
                if agenda.reminders.isEmpty { Text("Nessun promemoria in sospeso") }
            }
            if !agenda.status.isEmpty { Text(agenda.status) }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas)
        .navigationTitle("Agenda").toolbar { Button("Aggiungi",systemImage:"plus") { new = true } }
        .sheet(isPresented:$new) { NavigationStack { NativeEditor(kind:kind,title:"",date:.now,notes:"") } }
        .task { await agenda.reload() }
    }
    func eventRow(_ event:EKEvent) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(name: "calendar", size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title ?? "Evento").font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                Text(event.startDate.formatted()).font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}

struct NativeEditor: View {
    let kind: NativeKind
    var existing: EKCalendarItem?
    @EnvironmentObject var agenda: Agenda
    @Environment(\.dismiss) var dismiss
    @State var title: String
    @State var date: Date
    @State var end: Date
    @State var notes: String
    @State var location: String
    @State var priority: Int
    @State var completed: Bool
    @State var calendarID = ""
    @State var calendars: [EKCalendar] = []
    @State var alertMinutes = -1
    @State var error = ""
    @State var confirm = false
    @State var delete = false
    let onCreated: ((String) -> Void)?
    init(kind:NativeKind,title:String,date:Date,notes:String,existing:EKCalendarItem? = nil, onCreated: ((String) -> Void)? = nil) {
        self.onCreated = onCreated
        _alertMinutes = State(initialValue: kind == .reminder && existing == nil && onCreated != nil ? 0 : -1)
        self.kind = kind; self.existing = existing
        _title = State(initialValue:title); _date = State(initialValue:date)
        _end = State(initialValue:(existing as? EKEvent)?.endDate ?? date.addingTimeInterval(3600))
        _notes = State(initialValue:notes); _location = State(initialValue:(existing as? EKEvent)?.location ?? "")
        _priority = State(initialValue:(existing as? EKReminder)?.priority ?? 0)
        _completed = State(initialValue:(existing as? EKReminder)?.isCompleted ?? false)
    }
    var body: some View {
        Form {
            TextField("Titolo",text:$title)
            DatePicker(kind == .event ? "Inizio":"Scadenza",selection:$date)
            if kind == .event {
                DatePicker("Fine",selection:$end,in:date...)
                TextField("Luogo",text:$location)
            } else {
                Stepper("Priorità \(priority)",value:$priority,in:0...9)
                Toggle("Completato",isOn:$completed)
            }
            TextField("Note",text:$notes,axis:.vertical)
            Picker(kind == .event ? "Calendario":"Elenco",selection:$calendarID) {
                if calendars.isEmpty { Text("Nessun elenco disponibile").tag("") }
                ForEach(calendars,id:\.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
            }
            Picker("Avviso",selection:$alertMinutes) {
                Text(existing == nil ? "Nessuno":"Mantieni avvisi attuali").tag(-1)
                ForEach([0,5,15,30,60,1440],id:\.self) { Text("\($0) minuti prima").tag($0) }
            }
            Button(existing == nil ? "Crea in Apple \(kind == .event ? "Calendario":"Promemoria")":"Salva modifiche") {
                if existing == nil { save() } else { confirm = true }
            }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || calendarID.isEmpty || (kind == .event && end <= date))
            if let e = existing as? EKEvent, agenda.owned.contains(e.calendarItemIdentifier) {
                Button("Elimina evento",role:.destructive) { delete = true }
            }
            if !error.isEmpty { Text(error) }
        }.navigationTitle(kind.rawValue).task {
            do {
                guard !FRBApp.testing else { return }
                try await agenda.access(kind)
                try Task.checkCancellation()
                calendars = agenda.store.calendars(for:kind == .event ? .event:.reminder).filter(\.allowsContentModifications)
                let preferred = FRBSpace.defaults.string(forKey:"calendar." + kind.rawValue)
                let system = kind == .event ? agenda.store.defaultCalendarForNewEvents : agenda.store.defaultCalendarForNewReminders()
                let choices = [existing?.calendar?.calendarIdentifier, preferred, system?.calendarIdentifier].compactMap { $0 }
                calendarID = choices.first(where:{ id in calendars.contains { $0.calendarIdentifier == id } }) ?? calendars.first?.calendarIdentifier ?? ""
                if calendars.isEmpty { error = "Nessun elenco modificabile disponibile. Controlla la configurazione di Apple \(kind == .event ? "Calendario" : "Promemoria")." }
            } catch { self.error = error.localizedDescription }
        }.confirmationDialog("Salvare le modifiche sul tuo dispositivo?",isPresented:$confirm) { Button("Salva") { save() } }
        .confirmationDialog("Eliminare questo evento dal Calendario?",isPresented:$delete) {
            Button("Elimina",role:.destructive) {
                guard let e = existing as? EKEvent else { return }
                do { try agenda.store.remove(e,span:.thisEvent); finish() } catch { self.error = error.localizedDescription }
            }
        }
        .onChange(of:date) { old,new in if kind == .event && end <= new { end = new.addingTimeInterval(max(60,end.timeIntervalSince(old))) } }
    }
    func finish() { Task { await agenda.reload() }; dismiss() }
    func save() {
        guard let cal = calendars.first(where:{$0.calendarIdentifier == calendarID}) else { return }
        let item: EKCalendarItem
        if kind == .event {
            let event = (existing as? EKEvent) ?? EKEvent(eventStore:agenda.store)
            event.startDate = date; event.endDate = end; event.location = location
            item = event
        } else {
            let rem = (existing as? EKReminder) ?? EKReminder(eventStore:agenda.store)
            var components = SchoolTime.calendar.dateComponents([.year,.month,.day,.hour,.minute],from:date)
            components.timeZone = SchoolTime.calendar.timeZone
            rem.dueDateComponents = components; rem.priority = priority; rem.isCompleted = completed
            item = rem
        }
        item.title = title; item.notes = notes; item.calendar = cal
        if alertMinutes >= 0 {
            item.alarms = [EKAlarm(relativeOffset:-Double(alertMinutes)*60)]
        }
        do {
            if let event = item as? EKEvent {
                try agenda.store.save(event,span:.thisEvent); agenda.remember(event.calendarItemIdentifier)
            } else if let rem = item as? EKReminder { try agenda.store.save(rem,commit:true) }
            FRBSpace.defaults.set(calendarID,forKey:"calendar." + kind.rawValue)
            if existing == nil { onCreated?(title) }
            finish()
        } catch { self.error = error.localizedDescription }
    }
}

