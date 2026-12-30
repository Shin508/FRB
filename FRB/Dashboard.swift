import SwiftUI
import SwiftData

enum HomeCards {
    static let all = ["Prossime lezioni","Attività aperte","Ultime circolari","Appuntamenti","Promemoria di oggi"]
    static let defaultOrder = ["Attività aperte","Prossime lezioni","Appuntamenti","Ultime circolari","Promemoria di oggi"].joined(separator:"|")
    static func title(_ key:String) -> String { key == "Prossime lezioni" ? "Orario di oggi" : key }
    static func decode(_ value:String) -> [String] {
        var seen = Set<String>()
        return value.split(separator:"|").map(String.init).filter { all.contains($0) && seen.insert($0).inserted }
    }
}
struct DashboardSettings: View {
    @AppStorage("cards") var order = HomeCards.defaultOrder
    var body: some View {
        let cards = HomeCards.decode(order)
        List {
            Section("In evidenza") {
                ForEach(cards,id:\.self) { Text(HomeCards.title($0)) }
                .onMove { from,to in var items = HomeCards.decode(order); items.move(fromOffsets:from,toOffset:to); order = items.joined(separator:"|") }
                .onDelete { at in var items = HomeCards.decode(order); items.remove(atOffsets:at); order = items.joined(separator:"|") }
            }
            Section("Aggiungi alla home") {
                ForEach(HomeCards.all.filter { !cards.contains($0) },id:\.self) { value in
                    Button(HomeCards.title(value),systemImage:"plus") { order = (HomeCards.decode(order) + [value]).joined(separator:"|") }
                }
            }
        }.navigationTitle("Personalizza").toolbar { EditButton() }
    }
}
// Lessons arrive sorted by start time. The end minute belongs to the next lesson.
struct LessonSchedule {
    let minute: Int
    let today: [Lesson]
    let remaining: [Lesson]
    let nextDayLesson: Lesson?

    init(_ lessons: [Lesson], at date: Date) {
        let calendar = SchoolTime.calendar
        let weekday = calendar.component(.weekday, from: date)
        let now = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        minute = now
        today = lessons.filter { $0.day == weekday }
        remaining = today.filter { $0.end > now }
        if remaining.isEmpty, let next = SchoolTime.nextDay(Set(lessons.map(\.day)), from: date) {
            let day = calendar.component(.weekday, from: next)
            nextDayLesson = lessons.first { $0.day == day }
        } else {
            nextDayLesson = nil
        }
    }
}

struct Dashboard: View {
    let openMail: () -> Void
    @AppStorage("cards") var order = HomeCards.defaultOrder
    @Query(sort:\Lesson.start) var lessons:[Lesson]
    @Query(filter: #Predicate<Assignment> { !$0.done }, sort:\Assignment.due) var pending:[Assignment]
    @Query var books:[CollectionBook]
    @EnvironmentObject var agenda:Agenda
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var typeSize

    @State private var addingTask = false
    var body: some View {
        let active = books.filter { !$0.isFinished }
        let deadline = active.compactMap { book in book.due.map { (book, $0) } }.min { $0.1 < $1.1 }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if CloudSettings.enabled { PortalHome() }
                VStack(spacing: 0) {
                    TimelineView(.everyMinute) { clock in focus(at: clock.date) }
                        .tourTarget(.today)
                    let layout = typeSize > .xLarge
                        ? AnyLayout(VStackLayout(spacing: 0))
                        : AnyLayout(HStackLayout(spacing: 0))
                    layout {
                        SchoolLink { StudyPlan() } label: {
                            shortcut("Attività", count: pending.count, detail: pending.count == 1 ? "aperta" : "aperte",
                                     icon: "checklist", color: FRBStyle.blue)
                        }
                        if typeSize <= .xLarge { Divider().frame(height: 32) }
                        SchoolLink { BooksView() } label: {
                            shortcut("Raccolte", count: active.count, detail: "in corso",
                                     icon: "person.2.fill", color: FRBStyle.success)
                        }
                    }
                }
                .background(FRBStyle.surface).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: DeskStyle.ink.opacity(0.10), radius: 12, y: 5)

                if let deadline {
                    SchoolLink { BookDetail(book:deadline.0) } label: {
                        let late = deadline.1 < .now
                        HStack(spacing: 12) {
                            Image(systemName: "tray.full.fill").font(.title3)
                                .foregroundStyle(late ? FRBStyle.missing : FRBStyle.blue)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(late ? "Raccolta scaduta" : "Raccolta in scadenza")
                                    .font(.caption.bold()).foregroundStyle(late ? FRBStyle.missing : FRBStyle.blue)
                                Text(deadline.0.title).font(DeskStyle.heading)
                                Text(deadline.1,format:.dateTime.day().month().hour().minute()).font(.subheadline)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading).padding(16).modifier(HomeSurface())
                    }
                }
                let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())]
                    : [GridItem(.adaptive(minimum: 330, maximum: 620), spacing: 14, alignment: .top)]
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(HomeCards.decode(order), id: \.self) { card in panel(card) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
            .frame(maxWidth: 1020).frame(maxWidth: .infinity)
        }
        .background(FRBStyle.canvas)
        .buttonStyle(SchoolPressStyle())
        .frbNavigation("Oggi")
        .sheet(isPresented:$addingTask) { NavigationStack { NewTask(source:"") } }
        .toolbar {
            ToolbarItem(placement:.topBarLeading) { ProfileLink().tourTarget(.profile) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: openMail) {
                    Image(systemName: "envelope").frame(minWidth: 36, minHeight: 40)
                }
                .accessibilityLabel("Gmail").tourTarget(.mail)
                NavigationLink { DashboardSettings() } label: { Image(systemName:"slider.horizontal.3") }
                    .accessibilityLabel("Personalizza Oggi")
            }
        }
    }

    @ViewBuilder private func panel(_ card: String) -> some View {
        switch card {
        case HomeCards.all[0]:
            NavigationLink { Timetable() } label: { panelBody(card, icon: "clock", linked: true) }
                .accessibilityHint("Orario settimanale")
        case HomeCards.all[1]:
            panelBody(card, icon: "checklist")
        case HomeCards.all[2]:
            panelBody(card, icon: "newspaper")
        case HomeCards.all[3]:
            NavigationLink { AgendaView() } label: { panelBody(card, icon: "calendar", linked: true) }
                .accessibilityHint("Apri agenda")
        default:
            NavigationLink { AgendaView(kind: .reminder) } label: { panelBody(card, icon: "bell", linked: true) }
                .accessibilityHint("Apri promemoria")
        }
    }

    private func panelBody(_ card: String, icon: String, linked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(FRBStyle.blue)
                    .font(.headline).accessibilityHidden(true)
                Text(HomeCards.title(card)).font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if card == "Attività aperte" {
                    Button { addingTask = true } label: {
                        Image(systemName: "plus").font(.headline).foregroundStyle(.white)
                            .frame(width: 32, height: 32).background(DeskStyle.iris, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Nuova attività").padding(.vertical, -6)
                } else if linked {
                    Image(systemName: "arrow.up.right").font(.footnote.bold()).foregroundStyle(FRBStyle.blue)
                }
            }
            content(card)
        }
        .multilineTextAlignment(.leading).padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HomeSurface()).contentShape(Rectangle())
    }

    private func focus(at date: Date) -> some View {
        let schedule = LessonSchedule(lessons, at:date)
        let now = schedule.minute
        let next = schedule.remaining.first
        let lesson = next ?? schedule.nextDayLesson
        return SchoolLink { Timetable() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(date, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.caption.bold()).tracking(0.8).textCase(.uppercase).foregroundStyle(DeskStyle.mint)
                        if let next {
                            Text(next.start <= now ? "In corso" : "Tra \(next.start - now) min")
                                .font(.subheadline.bold()).monospacedDigit()
                        } else if lesson != nil {
                            Text("Prossima lezione").font(.subheadline.bold())
                        }
                        Text(lesson?.subject ?? "Crea il tuo orario")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                        if let lesson {
                            let hours = SchoolTime.clock(lesson.start) + "–" + SchoolTime.clock(lesson.end)
                            Text([next == nil ? SchoolTime.weekdays[lesson.day-1] : "",hours,lesson.room]
                                .filter { !$0.isEmpty }.joined(separator:" · ")).font(.subheadline).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if typeSize <= .xLarge {
                        Notebook(symbol: lesson == nil ? "plus" : "clock.fill", size: 78)
                    }
                }
                if let next, next.start <= now, next.end > next.start {
                    ProgressView(value:Double(now-next.start),total:Double(next.end-next.start))
                        .tint(DeskStyle.mint).accessibilityLabel("Avanzamento lezione")
                    Text("\(next.end-now) min alla fine").monospacedDigit().font(.caption.weight(.medium))
                } else {
                    HStack(spacing: 6) {
                        Text("Apri orario")
                        Image(systemName: "arrow.right")
                    }.font(.subheadline.bold())
                }
            }
            .multilineTextAlignment(.leading).padding(20)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
            .background {
                DeskStyle.cover.overlay(alignment: .trailing) { SchoolArcs().frame(width: 180) }.clipped()
            }
        }
    }

    private func shortcut(_ title: String, count: Int, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.headline)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold()).foregroundStyle(FRBStyle.heading)
                Text("\(count) \(detail)").font(.caption).foregroundStyle(.secondary)
                    .monospacedDigit().contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading).padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    @ViewBuilder func content(_ card:String) -> some View {
        switch card {
        case HomeCards.all[0]:
            TimelineView(.everyMinute) { clock in
                let schedule = LessonSchedule(lessons,at:clock.date)
                VStack(alignment:.leading,spacing:12) {
                    if schedule.remaining.isEmpty {
                        Text(schedule.today.isEmpty ? "Nessuna lezione oggi." : "Lezioni di oggi concluse.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(schedule.remaining.prefix(3)) { lesson in
                        LessonRow(lesson:lesson, current:lesson.start <= schedule.minute)
                    }
                    if schedule.remaining.count > 3 {
                        Text("Altre \(schedule.remaining.count - 3) in orario").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case HomeCards.all[1]:
            if pending.isEmpty { Text("Nessuna attività in sospeso.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(pending.prefix(3)) { task in
                HStack(spacing:6) {
                    Button { withAnimation(reduceMotion ? nil : .easeOut(duration:0.2)) { task.done = true } } label: {
                        Image(systemName:"circle").font(.title2).foregroundStyle(FRBStyle.blue)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }
                        .accessibilityLabel("Completa " + task.title)
                    NavigationLink { EditTask(item:task) } label: {
                        VStack(alignment:.leading) {
                            Text(task.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                            AssignmentDeadline(item:task)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        case HomeCards.all[2]:
            LatestCirculars()
        case HomeCards.all[3]:
            TimelineView(.everyMinute) { clock in
                if let event = agenda.events.first(where:{$0.endDate > clock.date}) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(event.title ?? "Evento")
                        Text(event.startDate,format:.dateTime.day().month().hour().minute()).font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Text(agenda.connected(.event) ? "Nessun evento nei prossimi 30 giorni." : "Calendario da collegare.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        default:
            let calendar = SchoolTime.calendar
            let today = agenda.reminders.filter { SchoolTime.reminderDate($0.dueDateComponents).map { calendar.isDateInToday($0) } ?? false }
            ForEach(today,id:\.calendarItemIdentifier) { Text($0.title ?? "Promemoria") }
            if today.isEmpty {
                Text(agenda.connected(.reminder) ? "Nessun promemoria per oggi." : "Promemoria da collegare.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LatestCirculars: View {
    @EnvironmentObject private var session: AccountSession
    @EnvironmentObject private var sync: CircularSync

    var body: some View {
        if let student = session.student {
            Text(student.label).font(.subheadline.weight(.medium)).foregroundStyle(FRBStyle.blue)
            if sync.student != student || sync.included.isEmpty {
                if sync.indexing || sync.busy { ProgressView("Controllo delle circolari…") }
                else { Text("Nessuna corrispondenza. Vedi Circolari → Tutte.").font(.subheadline).foregroundStyle(.secondary) }
            } else {
                LatestRows(sources:Array(sync.included))
            }
        } else {
            LatestRows()
        }
    }
}

private struct LatestRows: View {
    @Query private var rows: [SavedBulletin]

    init(sources: [String]? = nil) {
        var request = SavedBulletin.archive(limit:2)
        if let sources { request.predicate = #Predicate<SavedBulletin> { sources.contains($0.source) } }
        _rows = Query(request)
    }

    var body: some View {
        if rows.isEmpty {
            Text("Per caricare l’archivio apri Circolari → Aggiorna.").font(.subheadline).foregroundStyle(.secondary)
        }
        ForEach(rows.prefix(2)) { row in
            SchoolLink { BulletinDetail(row:row) } label: { BulletinRow(row:row, compact: true) }
        }
    }
}

struct SchoolPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:configuration.isPressed)
    }
}
