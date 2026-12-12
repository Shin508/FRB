import SwiftUI
import SwiftData

struct SchoolView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tourStep) private var tour
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 600 : 305),spacing:16)],spacing:14) {
                    tile(.agenda,"calendar",.red,"Eventi e promemoria") { AgendaView() }
                    tile(.tasks,"checklist",.orange,"Compiti e verifiche") { StudyPlan() }
                    tile(.timetable,"clock.fill",.indigo,"Lezioni della settimana") { Timetable() }
                    tile(.collections,"person.2.fill",.teal,"Quote e autorizzazioni") { BooksView() }
                    tile(.documents,"folder.fill",.blue,"File e allegati salvati") { FilesView() }
                    tile(.settings,"gearshape.fill",.gray,"Aspetto, privacy e avvisi") { SettingsView() }
                }
                .padding(18).frame(maxWidth:1040).frame(maxWidth:.infinity)
            }
            .onChange(of: tour, initial: true) { _, step in
                if let step, step.tab == 3 { reader.scrollTo(step == .school ? .agenda : step, anchor: .top) }
            }
        }.background(Color(.systemGroupedBackground)).navigationTitle("Scuola")
    }

    private func tile<Destination:View>(_ step:TourStep, _ symbol:String, _ color:Color, _ subtitle:String,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        let title = step.content.title
        return NavigationLink(destination:destination()) {
            HStack(spacing:14) {
                Image(systemName:symbol).font(.title3.weight(.medium)).foregroundStyle(color)
                    .frame(width:44,height:44).background(color.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(.headline,design:.rounded))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(16).modifier(HomeSurface())
        }.buttonStyle(SchoolPressStyle()).accessibilityLabel(title)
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
        List {
            Section("Piano di studio") {
                Toggle("Mostra tutte le attività",isOn:$all)
                if !all { DatePicker("Giorno",selection:$date,displayedComponents:.date) }
                ForEach(assignments.filter { all || SchoolTime.calendar.isDate($0.due,inSameDayAs:date) }) { item in
                    NavigationLink { EditTask(item:item) } label: {
                        VStack(alignment:.leading) {
                            Label(item.title,systemImage:item.done ? "checkmark.circle.fill":"circle")
                            Text("\(item.kind) · \(item.subject) · \(item.due.formatted(date:.abbreviated,time:.shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.onDelete { indices in
                    let visible = assignments.filter { all || SchoolTime.calendar.isDate($0.due,inSameDayAs:date) }
                    for index in indices { db.delete(visible[index]) }
                }
                Button("Nuova attività",systemImage:"plus") { addTask = true }
            }
        }.navigationTitle("Attività")
        .sheet(isPresented:$addTask) { NavigationStack { NewTask(source:"") } }
    }
}

struct Timetable: View {
    @Environment(\.modelContext) var db
    @Query(sort:\Lesson.start) var lessons: [Lesson]
    @State var addLesson = false
    var body: some View {
        List {
            Section("Orario settimanale") {
                ForEach([2,3,4,5,6,7,1],id:\.self) { day in
                    let rows = lessons.filter { $0.day == day }
                    if !rows.isEmpty {
                        DisclosureGroup(SchoolTime.weekdays[day-1]) {
                            ForEach(rows) { lesson in
                                NavigationLink { LessonEditor(existing:lesson) } label: { LessonRow(lesson:lesson) }
                            }.onDelete { for i in $0 { db.delete(rows[i]) } }
                        }
                    }
                }
                Button("Aggiungi lezione",systemImage:"plus") { addLesson = true }
            }
        }.navigationTitle("Orario")
        .sheet(isPresented:$addLesson) { NavigationStack { LessonEditor(existing:nil) } }
    }
}

struct LessonRow: View {
    let lesson: Lesson
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(lesson.subject).font(.headline)
            Text([SchoolTime.clock(lesson.start) + "–" + SchoolTime.clock(lesson.end),lesson.teacher,lesson.room,lesson.notes]
                    .filter { !$0.isEmpty }.joined(separator:" · ")).font(.subheadline).foregroundStyle(.secondary)
        }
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
    let source: String
    @State var title = ""
    @State var due = Date()
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var db
    @State var problem = ""
    var onCreated: ((Assignment) -> Void)? = nil
    var body: some View {
        Form {
            TextField("Titolo",text:$title)
            DatePicker("Scadenza",selection:$due)
            Button("Crea attività") {
                let task = Assignment(title,due:due)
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
                ForEach(["Compito","Verifica","Interrogazione","Progetto","Ricerca","Esercizio","Ripasso","Sessione di studio"],id:\.self) { Text($0) }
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

