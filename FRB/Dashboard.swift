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
            VStack(alignment:.leading,spacing:16) {
                if CloudSettings.enabled { PortalHome() }
                TimelineView(.everyMinute) { clock in focus(at:clock.date) }
                    .tourTarget(.today)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:typeSize.isAccessibilitySize ? 1 : 2),spacing:12) {
                    SchoolLink { StudyPlan() } label: {
                        shortcut("Attività", detail:pending.count == 1 ? "1 aperta" : "\(pending.count) aperte", icon:"checklist")
                    }
                    SchoolLink { BooksView() } label: {
                        shortcut("Raccolte", detail:"\(active.count) in corso", icon:"person.2")
                    }
                }
                if let deadline {
                    SchoolLink { BookDetail(book:deadline.0) } label: {
                        HStack(spacing:12) {
                            Image(systemName:"tray.full.fill").foregroundStyle(FRBStyle.blue)
                            VStack(alignment:.leading,spacing:4) {
                                Text(deadline.1 < .now ? "Raccolta scaduta" : "Raccolta in scadenza").font(.caption).foregroundStyle(.secondary)
                                Text(deadline.0.title).font(.headline)
                                Text(deadline.1,format:.dateTime.day().month().hour().minute()).font(.subheadline)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.padding(16).modifier(HomeSurface())
                    }
                }
                LazyVGrid(columns:typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum:320,maximum:720),spacing:16,alignment:.top)],spacing:16) {
                    ForEach(HomeCards.decode(order),id:\.self) { card in
                        panel(card)
                    }
                }
            }.padding(.horizontal,18).padding(.top,16).padding(.bottom,24).frame(maxWidth:1120)
                .frame(maxWidth:.infinity)
        }
        .background(FRBStyle.canvas)
        .buttonStyle(SchoolPressStyle())
        .frbNavigation("Oggi")
        .sheet(isPresented:$addingTask) { NavigationStack { NewTask(source:"") } }
        .toolbar {
            ToolbarItem(placement:.topBarLeading) { ProfileLink().tourTarget(.profile) }
            ToolbarItem(placement:.topBarTrailing) {
                NavigationLink { DashboardSettings() } label: { Image(systemName:"slider.horizontal.3") }
                    .accessibilityLabel("Personalizza Oggi")
            }
        }
    }

    private func panel(_ card: String) -> some View {
        let icons = ["clock","checklist","doc.text","calendar","bell"]
        let index = HomeCards.all.firstIndex(of:card) ?? 0
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                ServiceIcon(name:icons[index],size:34)
                Text(HomeCards.title(card)).font(.headline).foregroundStyle(FRBStyle.heading)
                if card == "Attività aperte" {
                    Spacer(minLength:0)
                    Button { addingTask = true } label: {
                        Image(systemName:"plus.circle.fill").font(.title2).foregroundStyle(FRBStyle.blue).frame(width:44,height:44)
                    }.accessibilityLabel("Nuova attività")
                }
            }
            content(card)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).modifier(HomeSurface())
    }

    private func focus(at date:Date) -> some View {
        let schedule = LessonSchedule(lessons, at:date)
        let now = schedule.minute
        let next = schedule.remaining.first
        let lesson = next ?? schedule.nextDayLesson
        return SchoolLink { Timetable() } label: {
            VStack(alignment:.leading,spacing:14) {
                Label {
                    Text(date,format:.dateTime.weekday(.wide).day().month(.wide))
                } icon: { Image(systemName:"calendar") }
                .font(.subheadline.weight(.semibold))
                VStack(alignment:.leading,spacing:4) {
                    if let next {
                        Label(next.start <= now ? "In corso" : "Tra \(next.start - now) min",systemImage:"clock.fill")
                            .font(.caption.bold()).monospacedDigit()
                            .padding(.horizontal,10).padding(.vertical,5).background(.white.opacity(0.16),in:Capsule())
                    } else if lesson != nil {
                        Text("Prossima lezione").font(.subheadline.weight(.medium))
                    }
                    Text(lesson?.subject ?? "Crea il tuo orario").font(.system(.title,weight:.bold))
                    if let lesson {
                        let hours = SchoolTime.clock(lesson.start) + "–" + SchoolTime.clock(lesson.end)
                        Text([next == nil ? SchoolTime.weekdays[lesson.day-1] : "",hours,lesson.room].filter { !$0.isEmpty }.joined(separator:" · "))
                    } else {
                        Text("Aggiungi la prima lezione per vedere qui materia, aula e orari.").font(.subheadline)
                    }
                }
                if let next, next.start <= now, next.end > next.start {
                    ProgressView(value:Double(now-next.start),total:Double(next.end-next.start))
                        .tint(.white).accessibilityLabel("Avanzamento lezione")
                    Text("\(next.end-now) min alla fine").monospacedDigit().font(.caption.weight(.medium))
                } else {
                    Label("Apri orario",systemImage:"arrow.up.right").font(.subheadline.bold())
                }
            }.multilineTextAlignment(.leading).padding(20).frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white)
                .background { BannerBackground() }
        }
    }

    private func shortcut(_ title:String,detail:String,icon:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                ServiceIcon(name:icon,size:38)
                Spacer()
                Image(systemName:"arrow.right").font(.footnote.weight(.semibold)).foregroundStyle(FRBStyle.blue)
            }
            Text(title).font(.headline).foregroundStyle(FRBStyle.heading)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText())
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).modifier(HomeSurface())
    }

    @ViewBuilder func content(_ card:String) -> some View {
        switch card {
        case HomeCards.all[0]:
            TimelineView(.everyMinute) { clock in
                let schedule = LessonSchedule(lessons,at:clock.date)
                VStack(alignment:.leading,spacing:12) {
                    if schedule.remaining.isEmpty {
                        Text(schedule.today.isEmpty ? "Nessuna lezione in orario oggi." : "Le lezioni di oggi sono finite.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(schedule.remaining.prefix(3)) { lesson in
                        LessonRow(lesson:lesson, current:lesson.start <= schedule.minute)
                    }
                    if schedule.remaining.count > 3 {
                        Text("Altre \(schedule.remaining.count - 3) in orario").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink { Timetable() } label: { Label("Orario settimanale",systemImage:"calendar").foregroundStyle(FRBStyle.blue) }
        case HomeCards.all[1]:
            if pending.isEmpty { Text("Nessuna attività aperta. Tocca + per aggiungere un compito o una verifica.").foregroundStyle(.secondary) }
            ForEach(pending.prefix(3)) { task in
                HStack(spacing:12) {
                    Button { withAnimation(reduceMotion ? nil : .easeOut(duration:0.2)) { task.done = true } } label: { Image(systemName:"circle").frame(width:44,height:44) }
                        .accessibilityLabel("Completa " + task.title)
                    NavigationLink { EditTask(item:task) } label: {
                        VStack(alignment:.leading) {
                            Text(task.title)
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
                    Text(agenda.connected(.event) ? "Nessun appuntamento nei prossimi 30 giorni." : "Collega Calendario nell’agenda per vedere i tuoi appuntamenti.")
                        .foregroundStyle(.secondary)
                }
            }
            NavigationLink { AgendaView() } label: { Label("Apri agenda",systemImage:"calendar").foregroundStyle(FRBStyle.blue) }
        default:
            let calendar = SchoolTime.calendar
            let today = agenda.reminders.filter { SchoolTime.reminderDate($0.dueDateComponents).map { calendar.isDateInToday($0) } ?? false }
            ForEach(today,id:\.calendarItemIdentifier) { Text($0.title ?? "Promemoria") }
            if today.isEmpty {
                Text(agenda.connected(.reminder) ? "Nessun promemoria per oggi." : "Collega Promemoria nell’agenda per vedere le scadenze di oggi.")
                    .foregroundStyle(.secondary)
            }
            NavigationLink { AgendaView(kind:.reminder) } label: { Label("Apri promemoria",systemImage:"list.bullet").foregroundStyle(FRBStyle.blue) }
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
                else { Text("Nessuna corrispondenza. In Circolari apri Tutte per vedere l’archivio.").foregroundStyle(.secondary) }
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
            Text("Apri Circolari e tocca Aggiorna per caricare l’archivio.").foregroundStyle(.secondary)
        }
        ForEach(rows.prefix(2)) { row in
            SchoolLink { BulletinDetail(row:row) } label: { BulletinRow(row:row) }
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

struct HomeSurface: ViewModifier {
    func body(content:Content) -> some View {
        content.background(FRBStyle.surface,in:RoundedRectangle(cornerRadius:12))
            .overlay { RoundedRectangle(cornerRadius:12).strokeBorder(FRBStyle.line,lineWidth:1).allowsHitTesting(false) }
    }
}
