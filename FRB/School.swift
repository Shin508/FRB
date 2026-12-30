import SwiftUI
import SwiftData

enum SchoolRoute: String, Hashable {
    case raccolte, widget

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .raccolte: BooksView()
        case .widget: WidgetSettings()
        }
    }
}

enum StudyPage: String {
    case attivita, orario, agenda, promemoria

    var step: TourStep {
        switch self {
        case .attivita: .tasks
        case .orario: .timetable
        case .agenda, .promemoria: .agenda
        }
    }
}

struct StudyView: View {
    @Binding var page: StudyPage
    @Environment(\.tourStep) private var tour
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                section(.attivita)
                section(.orario)
                section(.agenda)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(4).modifier(HomeSurface())
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620)

            if let tour {
                // Il tutorial evidenzia i comandi senza aprire l'agenda personale.
                Notebook(symbol: tour.content.symbol, size: 108)
                    .padding(.top, 36)
                Spacer()
            } else {
                switch page {
                case .attivita: StudyPlan()
                case .orario: Timetable()
                case .agenda: AgendaView()
                case .promemoria: AgendaView(kind: .reminder)
                }
            }
        }
        .frame(maxWidth: 800).frame(maxWidth: .infinity)
        .background(FRBStyle.canvas)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ destination: StudyPage) -> some View {
        let step = destination.step
        let active = (tour ?? page.step) == step
        let layout = height == .compact
            ? AnyLayout(HStackLayout(spacing: 4))
            : AnyLayout(VStackLayout(spacing: 4))
        return Button {
            if !active { page = destination }
        } label: {
            layout {
                if typeSize <= .large {
                    Image(systemName: step.content.symbol).font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                }
                Text(step.content.title).font(DeskStyle.compactAction)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.85)
            }
            .foregroundStyle(active ? Color.white : FRBStyle.heading)
            .padding(.top, 7).padding(.bottom, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(active ? DeskStyle.blue : Color.clear,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottom) {
                if active { SchoolTricolor().frame(width: 30, height: 3).padding(.bottom, 5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SchoolPressStyle()).accessibilityLabel(step.content.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .tourTarget(step)
    }
}

struct SchoolView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tourStep) private var tour

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("La mia classe").font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
                        .accessibilityAddTraits(.isHeader)
                    let layout = typeSize > .xLarge
                        ? AnyLayout(VStackLayout(spacing: 12))
                        : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        tile(.collections, "Quote e autorizzazioni", color: DeskStyle.blue, accent: DeskStyle.apricot) { BooksView() }
                        tile(.documents, "File e allegati salvati", color: DeskStyle.ocean, accent: DeskStyle.mint) { FilesView() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    SchoolLink { SettingsView() } label: {
                        HStack(spacing: 12) {
                            ServiceIcon(name: "gearshape.fill")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(TourStep.settings.content.title).font(DeskStyle.action).foregroundStyle(FRBStyle.heading)
                                Text("Aspetto, privacy e avvisi").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading).padding(16).modifier(HomeSurface())
                    }
                    .buttonStyle(SchoolPressStyle()).accessibilityLabel(TourStep.settings.content.title)
                    .accessibilityHint("Aspetto, privacy e avvisi")
                    .tourTarget(.settings).id(TourStep.settings)
                    if tour == nil && CloudSettings.enabled {
                        Text("Istituto e account").font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
                            .accessibilityAddTraits(.isHeader).padding(.top, 8)
                        AccountLinks()
                    }
                }
                .padding(18).frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .onChange(of: tour, initial: true) { _, step in
                if let step, step.tab == .school && step != .school { reader.scrollTo(step, anchor: .top) }
            }
        }.background(FRBStyle.canvas).frbNavigation("Scuola", target: .school)
    }

    private func tile<Destination: View>(_ step: TourStep, _ subtitle: String, color: Color, accent: Color,
                                          @ViewBuilder destination: @escaping () -> Destination) -> some View {
        SchoolLink(destination: destination) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    if !typeSize.isAccessibilitySize {
                        Notebook(symbol: step.content.symbol, accent: accent, size: 72)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.subheadline.bold())
                        .frame(width: 30, height: 30).background(.white.opacity(0.17), in: Circle())
                        .accessibilityHidden(true)
                }.padding(.bottom, 8)
                Text(step.content.title).font(DeskStyle.action)
                Text(subtitle).font(.subheadline)
            }
            .foregroundStyle(.white).multilineTextAlignment(.leading)
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LinearGradient(colors: [color, DeskStyle.ink], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(SchoolPressStyle()).accessibilityLabel(step.content.title)
        .accessibilityHint(subtitle).tourTarget(step).id(step)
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
            Section {
                if !visible.isEmpty {
                    VStack(alignment:.leading,spacing:12) {
                        Text("\(completed) di \(visible.count) completate").font(DeskStyle.title).monospacedDigit()
                        ProgressView(value:Double(completed),total:Double(visible.count)).tint(DeskStyle.mint)
                    }
                    .foregroundStyle(.white).padding(.vertical,12).accessibilityElement(children:.combine)
                    .listRowBackground(DeskStyle.cover).listRowSeparator(.hidden)
                }
                Toggle("Mostra tutte le attività",isOn:$all)
                if !all { DatePicker("Giorno",selection:$date,displayedComponents:.date) }
                Button("Nuova attività", systemImage: "plus") { addTask = true }
                    .schoolAction()
            }
            Section {
                if visible.isEmpty {
                    VStack(spacing: 10) {
                        Notebook(symbol: "checkmark", size: 78)
                        Text(all ? "Nessuna attività" : "Nessuna attività per questo giorno").font(DeskStyle.heading)
                        if all { Text("Inizia con un compito o una verifica.").font(.subheadline).foregroundStyle(.secondary) }
                    }.multilineTextAlignment(.center).padding(.vertical, 16)
                        .frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
                ForEach(visible) { item in
                    NavigationLink { EditTask(item:item) } label: {
                        HStack(alignment:.top,spacing:12) {
                            Image(systemName:item.done ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(item.done ? FRBStyle.success : FRBStyle.blue)
                                .accessibilityLabel(item.done ? "Completata" : "Da fare")
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.title).font(DeskStyle.heading).foregroundStyle(FRBStyle.heading).strikethrough(item.done)
                                Text([item.kind,item.subject].filter { !$0.isEmpty }.joined(separator:" · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                AssignmentDeadline(item:item)
                            }
                        }.padding(.vertical,5)
                    }
                }.onDelete { indices in
                    for index in indices { db.delete(visible[index]) }
                }
            } header: {
                if !visible.isEmpty {
                    Text("Scadenze").font(DeskStyle.heading).foregroundStyle(FRBStyle.heading).textCase(nil)
                }
            }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas).navigationTitle("Attività")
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
        .foregroundStyle(late ? FRBStyle.missing : Color.secondary)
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
                }.padding(.vertical,10)
            }
            Section("Orario settimanale") {
                if week.isEmpty {
                    VStack(spacing: 10) {
                        Notebook(symbol: "clock.fill", accent: DeskStyle.apricot)
                        Text("La tua prima lezione").font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                        Text("Inserisci materia, giorno e orari. Puoi aggiungere anche aula, docente e materiali da portare.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center).padding(.vertical, 16).frame(maxWidth: .infinity)
                }
                ForEach(days,id:\.self) { day in
                    if let rows = week[day] {
                        DisclosureGroup(isExpanded:daySelection(day)) {
                            ForEach(rows) { lesson in
                                NavigationLink { LessonEditor(existing:lesson) } label: { LessonRow(lesson:lesson) }
                            }.onDelete { for i in $0 { db.delete(rows[i]) } }
                        } label: {
                            HStack {
                                Text(SchoolTime.weekdays[day-1]).font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                                Spacer()
                                Text(rows.count == 1 ? "1 lezione" : "\(rows.count) lezioni")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Button("Aggiungi lezione", systemImage: "plus") { addLesson = true }
                    .schoolAction()
            }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas).navigationTitle("Orario")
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
                    .frame(width:16,height:height)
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
                Text(lesson.subject).font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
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
            Button("Salva lezione", systemImage: "checkmark") {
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
            }.schoolAction().disabled(subject.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || start >= end)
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
            Button("Crea attività", systemImage: "checkmark") {
                let task = Assignment(title,due:due)
                task.subject = subject.trimmingCharacters(in:.whitespacesAndNewlines)
                task.kind = kind
                task.source = source
                db.insert(task)
                do { try db.save(); onCreated?(task); dismiss() } catch { problem = error.localizedDescription }
            }.schoolAction().disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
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

