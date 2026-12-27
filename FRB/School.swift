import SwiftUI
import SwiftData

enum SchoolRoute: String, Hashable {
    case agenda, promemoria, attivita, raccolte, orario, widget

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .agenda: AgendaView()
        case .promemoria: AgendaView(kind:.reminder)
        case .attivita: StudyPlan()
        case .raccolte: BooksView()
        case .orario: Timetable()
        case .widget: WidgetSettings()
        }
    }
}

struct SchoolView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tourStep) private var tour
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    ServiceBanner(symbol:"book.fill",title:"Servizi scolastici",detail:"Francesco Redi · Area personale")
                    if tour == nil && CloudSettings.enabled { AccountLinks() }
                    LazyVGrid(columns:typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum:305),spacing:16)],spacing:12) {
                        tile(.agenda,"calendar.badge.clock","Appuntamenti e promemoria") { AgendaView() }
                        tile(.tasks,"checklist","Compiti, verifiche e scadenze") { StudyPlan() }
                        tile(.timetable,"clock","Materie, aule e docenti") { Timetable() }
                        tile(.collections,"person.2","Quote e autorizzazioni") { BooksView() }
                        tile(.documents,"folder","File e allegati salvati") { FilesView() }
                        tile(.settings,"gearshape","Aspetto, privacy e avvisi") { SettingsView() }
                    }
                }
                .padding(18).frame(maxWidth:1040).frame(maxWidth:.infinity)
            }
            .onChange(of: tour, initial: true) { _, step in
                if let step, step.tab == 3 && step != .school { reader.scrollTo(step, anchor: .top) }
            }
        }.background(FRBStyle.canvas).frbNavigation("Scuola", target: .school)
    }

    private func tile<Destination:View>(_ step:TourStep, _ symbol:String, _ subtitle:String,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        let title = step.content.title
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10)) : AnyLayout(HStackLayout(spacing:14))
        return SchoolLink(destination:destination) {
            layout {
                ServiceIcon(name:symbol)
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        Text(title).font(.headline).foregroundStyle(FRBStyle.heading)
                        Spacer(minLength:4)
                        Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(FRBStyle.blue)
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.multilineTextAlignment(.leading).padding(.vertical,13).padding(.horizontal,16).modifier(HomeSurface())
        }.buttonStyle(SchoolPressStyle()).accessibilityLabel(title)
            .accessibilityHint(subtitle)
            .tourTarget(step).id(step)
    }
}

struct StudyPlan: View {
    @Environment(\.modelContext) var db
    @Query(sort:\Assignment.due) var assignments: [Assignment]
    @State var date = Date()
    @State var all = true
    @State var addTask = false
    var body: some View {
        let calendar = SchoolTime.calendar
        let visible = all ? assignments : assignments.filter { calendar.isDate($0.due,inSameDayAs:date) }
        let completed = visible.lazy.filter(\.done).count
        List {
            Section("Piano di studio") {
                Toggle("Mostra tutte le attività",isOn:$all)
                if !all { DatePicker("Giorno",selection:$date,displayedComponents:.date) }
                if !visible.isEmpty {
                    VStack(alignment:.leading,spacing:8) {
                        Text("\(completed) di \(visible.count) completate").font(.subheadline.bold()).monospacedDigit()
                        ProgressView(value:Double(completed),total:Double(visible.count)).tint(FRBStyle.blue)
                    }.padding(.vertical,6).accessibilityElement(children:.combine)
                }
                Button("Nuova attività",systemImage:"plus.circle.fill") { addTask = true }
            }
            Section("Scadenze") {
                if visible.isEmpty {
                    Text(all ? "Aggiungi il primo compito per iniziare il tuo piano di studio." : "Nessuna attività per questo giorno.")
                        .foregroundStyle(.secondary)
                }
                ForEach(visible) { item in
                    NavigationLink { EditTask(item:item) } label: {
                        HStack(alignment:.top,spacing:12) {
                            Image(systemName:item.done ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(item.done ? Color.green : Color.secondary)
                                .accessibilityLabel(item.done ? "Completata" : "Da fare")
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.title).font(.headline).strikethrough(item.done)
                                Text([item.kind,item.subject].filter { !$0.isEmpty }.joined(separator:" · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                AssignmentDeadline(item:item)
                            }
                        }.padding(.vertical,5)
                    }
                }.onDelete { indices in
                    for index in indices { db.delete(visible[index]) }
                }
            }
        }.navigationTitle("Attività")
        .sheet(isPresented:$addTask) {
            NavigationStack { NewTask(source:"",due:all ? NewTask.defaultDue : NewTask.suggestedDue(on:date)) }
        }
    }
}

struct AssignmentDeadline: View {
    let item: Assignment
    var body: some View {
        let calendar = SchoolTime.calendar
        let late = !item.done && item.due < .now
        let prefix = late ? "Scaduta · " : ""
        Group {
            if calendar.isDateInToday(item.due) {
                Text("\(prefix)Oggi · \(item.due,format:.dateTime.hour().minute())")
            } else if calendar.isDateInTomorrow(item.due) {
                Text("Domani · \(item.due,format:.dateTime.hour().minute())")
            } else {
                Text("\(prefix)\(item.due,format:.dateTime.day().month().year().hour().minute())")
            }
        }.font(.caption.weight(.medium)).monospacedDigit()
        .foregroundStyle(late ? Color.red : Color.secondary)
    }
}

struct Timetable: View {
    @Environment(\.modelContext) var db
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort:\Lesson.start) var lessons: [Lesson]
    @State var addLesson = false
    @State private var expanded = Set<Int>()
    private let days = [2,3,4,5,6,7,1]

    var body: some View {
        let week = Dictionary(grouping:lessons,by:\.day)
        List {
            if !week.isEmpty && typeSize <= .large {
                HStack(alignment:.bottom,spacing:4) {
                    let maximum = week.values.map(\.count).max() ?? 1
                    ForEach(days,id:\.self) { day in
                        dayBar(day,count:week[day]?.count ?? 0,maximum:maximum)
                    }
                }.padding(.vertical,6)
            }
            Section("Orario settimanale") {
                if week.isEmpty {
                    Text("Inserisci materia, giorno e orari. Puoi aggiungere anche aula, docente e materiali da portare.")
                        .foregroundStyle(.secondary)
                }
                ForEach(days,id:\.self) { day in
                    if let rows = week[day] {
                        DisclosureGroup(isExpanded:daySelection(day)) {
                            ForEach(rows) { lesson in
                                NavigationLink { LessonEditor(existing:lesson) } label: { LessonRow(lesson:lesson) }
                            }.onDelete { for i in $0 { db.delete(rows[i]) } }
                        } label: {
                            HStack {
                                Text(SchoolTime.weekdays[day-1])
                                Spacer()
                                Text(rows.count == 1 ? "1 lezione" : "\(rows.count) lezioni")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Button("Aggiungi lezione",systemImage:"plus") { addLesson = true }
            }
        }.navigationTitle("Orario")
        .sheet(isPresented:$addLesson) { NavigationStack { LessonEditor(existing:nil) } }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func daySelection(_ day:Int) -> Binding<Bool> {
        Binding(get:{ expanded.contains(day) },set:{ value in
            if value { expanded.insert(day) } else { expanded.remove(day) }
        })
    }

    private func dayBar(_ day:Int, count:Int, maximum:Int) -> some View {
        let name = SchoolTime.weekdays[day-1]
        let open = expanded.contains(day)
        let height = 4 + 38 * CGFloat(count) / CGFloat(maximum)
        return Button {
            withAnimation(reduceMotion ? nil : .smooth(duration:0.22)) {
                daySelection(day).wrappedValue = !open
            }
        } label: {
            VStack(spacing:6) {
                Text("\(count)").font(.caption.bold()).monospacedDigit()
                Capsule().fill(open ? FRBStyle.blue : FRBStyle.blue.opacity(count == 0 ? 0.1 : 0.4))
                    .frame(width:12,height:height)
                    .frame(height:42,alignment:.bottom)
                Text(name.prefix(3)).font(.caption2.weight(.semibold))
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(count == 0)
            .accessibilityLabel(name)
            .accessibilityValue(count == 1 ? "1 lezione" : "\(count) lezioni")
            .accessibilityHint(open ? "Chiudi il giorno" : "Mostra le lezioni")
    }
}

struct LessonRow: View {
    let lesson: Lesson
    var current = false
    var body: some View {
        let details = [lesson.teacher,lesson.room,lesson.notes].filter { !$0.isEmpty }.joined(separator:" · ")
        HStack(spacing:12) {
            Capsule().fill(current ? FRBStyle.blue : Color.secondary.opacity(0.25)).frame(width:4)
            VStack(alignment:.leading,spacing:4) {
                let hours = SchoolTime.clock(lesson.start) + "–" + SchoolTime.clock(lesson.end)
                Text(current ? "In corso · " + hours : hours)
                    .font(.caption.bold()).monospacedDigit().foregroundStyle(current ? FRBStyle.blue : Color.secondary)
                Text(lesson.subject).font(.headline)
                if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.secondary) }
            }
        }.fixedSize(horizontal:false,vertical:true).accessibilityElement(children:.combine)
    }
}

struct LessonEditor: View {
    let existing: Lesson?
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var db
    @State var subject = ""
    @State var teacher = ""
    @State var room = ""
    @State var notes = ""
    @State var day = 2
    @State var start = 480
    @State var end = 540
    @State var problem = ""
    var body: some View {
        Form {
            TextField("Materia",text:$subject)
            Picker("Giorno",selection:$day) {
                ForEach(1...7,id:\.self) { Text(SchoolTime.weekdays[$0-1]).tag($0) }
            }
            timePicker("Inizio", $start)
            timePicker("Fine", $end)
            TextField("Docente",text:$teacher)
            TextField("Aula",text:$room)
            TextField("Materiali e note",text:$notes,axis:.vertical)
            Button("Salva lezione") {
                let lesson = existing ?? Lesson(subject,day:day,start:start,end:end)
                lesson.subject = subject
                lesson.day = day
                lesson.start = start
                lesson.end = end
                lesson.teacher = teacher
                lesson.room = room
                lesson.notes = notes
                if existing == nil { db.insert(lesson) }
                do { try db.save(); dismiss() } catch { problem = error.localizedDescription }
            }.disabled(subject.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || start >= end)
            if !problem.isEmpty { Text(problem) }
        }.navigationTitle("Lezione").onAppear {
            if let l = existing {
                subject = l.subject; teacher = l.teacher; room = l.room; notes = l.notes
                day = l.day; start = l.start; end = l.end
            }
        }
    }
    func timePicker(_ label:String,_ minutes:Binding<Int>) -> some View {
        let c = SchoolTime.calendar
        return DatePicker(label,selection:Binding(get:{
            c.date(bySettingHour:minutes.wrappedValue / 60,minute:minutes.wrappedValue % 60,second:0,of:Date()) ?? Date()
        },set:{ minutes.wrappedValue = c.component(.hour,from:$0)*60 + c.component(.minute,from:$0) }),displayedComponents:.hourAndMinute)
    }
}

struct NewTask: View {
    static var defaultDue: Date { Date.now.addingTimeInterval(3600) }
    static func suggestedDue(on day: Date) -> Date {
        let calendar = SchoolTime.calendar
        let proposed = defaultDue
        if calendar.isDate(day,inSameDayAs:proposed) { return proposed }
        return calendar.date(bySettingHour:calendar.isDateInToday(day) ? 23 : 17,
                             minute:calendar.isDateInToday(day) ? 59 : 0,second:0,of:day) ?? day
    }
    static let kinds = ["Compito","Verifica","Interrogazione","Progetto","Ricerca","Esercizio","Ripasso","Sessione di studio"]
    let source: String
    @State var title = ""
    @State var due = NewTask.defaultDue
    @State var subject = ""
    @State var kind = "Compito"
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var db
    @State var problem = ""
    var onCreated: ((Assignment) -> Void)? = nil
    var body: some View {
        Form {
            TextField("Titolo",text:$title)
            TextField("Materia",text:$subject)
            Picker("Tipo",selection:$kind) { ForEach(Self.kinds,id:\.self) { Text($0) } }
            DatePicker("Scadenza",selection:$due)
            Button("Crea attività") {
                let task = Assignment(title,due:due)
                task.subject = subject.trimmingCharacters(in:.whitespacesAndNewlines)
                task.kind = kind
                task.source = source
                db.insert(task)
                do { try db.save(); onCreated?(task); dismiss() } catch { problem = error.localizedDescription }
            }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            if !problem.isEmpty { Text(problem) }
        }.navigationTitle("Nuova attività")
    }
}

struct EditTask: View {
    @Bindable var item: Assignment
    @Query(sort:\SchoolFile.name) var files: [SchoolFile]
    var body: some View {
        Form {
            TextField("Titolo",text:$item.title)
            TextField("Materia",text:$item.subject)
            Picker("Tipo",selection:$item.kind) {
                ForEach(NewTask.kinds,id:\.self) { Text($0) }
            }
            DatePicker("Scadenza",selection:$item.due)
            Picker("Priorità",selection:$item.priority) { ForEach(["Bassa","Normale","Alta"],id:\.self) { Text($0) } }
            TextField("Descrizione e note",text:$item.notes,axis:.vertical)
            Toggle("Completata",isOn:$item.done)
            if let u = URL(string:item.source), u.scheme == "https" { Link("Circolare originale",destination:u) }
            Section("Documenti associati") {
                ForEach(files) { file in
                    Toggle(file.name,isOn:Binding(get:{item.documentIDs.contains(file.digest)},set:{ value in
                        item.documentIDs.removeAll { $0 == file.digest }
                        if value { item.documentIDs.append(file.digest) }
                    }))
                }
            }
        }.navigationTitle("Attività")
    }
}

