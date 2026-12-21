import SwiftUI
import SwiftData

enum CollectionKind:String, CaseIterable {
    case payment = "Solo quote", form = "Solo autorizzazioni", both = "Quote e autorizzazioni"
    var icon:String {
        switch self {
        case .payment: "eurosign.circle"
        case .form: "doc.text"
        case .both: "person.2"
        }
    }

    var requirements: [Requirement] {
        switch self {
        case .payment: [.payment]
        case .form: [.form]
        case .both: [.payment, .form]
        }
    }
}

enum Requirement: String, Sendable {
    case payment = "Quota", form = "Autorizzazione"
    var symbol: String { self == .payment ? "eurosign.circle" : "doc.text" }
    func status(of person: Participant) -> DeliveryStatus {
        DeliveryStatus(rawValue: self == .payment ? person.payment : person.form) ?? .unconfirmed
    }
}

// Storage values match previous releases. Labels depend on what was requested.
enum DeliveryStatus: String, CaseIterable, Sendable {
    case received = "Completato", missing = "Mancante", waiting = "In attesa"
    case unconfirmed = "Da confermare", exempt = "Non partecipa"

    var outstanding: Bool { self != .received && self != .exempt }
    var symbol: String {
        switch self {
        case .received: "checkmark.circle.fill"
        case .missing: "exclamationmark.circle.fill"
        case .waiting: "clock"
        case .unconfirmed: "questionmark.circle"
        case .exempt: "minus.circle"
        }
    }

    func label(for item: Requirement) -> String {
        switch self {
        case .received: item == .payment ? "Versata" : "Consegnata"
        case .missing: item == .payment ? "Non versata" : "Non consegnata"
        case .waiting: item == .payment ? "Da versare" : "Da consegnare"
        case .unconfirmed, .exempt: rawValue
        }
    }
}

extension CollectionBook {
    var kind:CollectionKind {
        get { tracksPayment ? (tracksForm ? .both : .payment) : .form }
        set { tracksPayment = newValue != .form; tracksForm = newValue != .payment }
    }
    func complete(_ person:Participant) -> Bool {
        (!tracksPayment || !Requirement.payment.status(of:person).outstanding)
            && (!tracksForm || !Requirement.form.status(of:person).outstanding)
    }
    var finishedCount:Int { people.lazy.filter(complete).count }
    var isFinished:Bool { closed || (!people.isEmpty && people.allSatisfy(complete)) }
    var collected:Int { unassignedCents + people.lazy.filter { $0.payment == DeliveryStatus.received.rawValue }.count * cents }
    var receivedForms:Int { unassignedForms + people.lazy.filter { $0.form == DeliveryStatus.received.rawValue }.count }
    var orderedPeople: [Participant] {
        people.sorted { $0.alias.localizedStandardCompare($1.alias) == .orderedAscending }
    }
}

func collectionMoney(_ cents:Int) -> String {
    (Double(cents)/100).formatted(.currency(code:"EUR").locale(Locale(identifier:"it_IT")))
}

struct BooksView: View {
    @Query(sort:\CollectionBook.title) var books:[CollectionBook]
    @State var new = false
    var body: some View {
        List {
            Section {
                Button { new = true } label: {
                    Label("Nuova raccolta", systemImage:"plus.circle").modifier(PrimaryAction())
                }.buttonStyle(SchoolPressStyle()).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if books.isEmpty {
                ContentUnavailableView("Nessuna raccolta",systemImage:"person.2",
                                       description:Text("Registra quote e autorizzazioni per nome o conserva soltanto i totali."))
            } else {
                Section("Raccolte di classe") {
                    ForEach(books) { book in
                        NavigationLink { BookDetail(book:book) } label: {
                            BookRow(book:book)
                        }.accessibilityLabel(book.title)
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas)
        .navigationTitle("Raccolte")
        .sheet(isPresented:$new) { NavigationStack { NewBook(source:"") } }
    }
}

private struct BookRow: View {
    let book: CollectionBook
    var body: some View {
        let missing = book.people.count - book.finishedCount
        HStack(alignment:.top,spacing:14) {
            ServiceIcon(name:book.kind.icon)
            VStack(alignment:.leading,spacing:6) {
                Text(book.title).font(.headline).foregroundStyle(FRBStyle.heading)
                Text([book.tracksPayment ? collectionMoney(book.collected) : "",
                      book.tracksForm ? "Moduli ricevuti \(book.receivedForms)" : ""]
                    .filter { !$0.isEmpty }.joined(separator:" · "))
                    .font(.subheadline).foregroundStyle(.secondary)
                if book.closed {
                    Label("Chiusa",systemImage:"lock.fill").foregroundStyle(.secondary)
                } else if missing > 0 {
                    Label(missing == 1 ? "1 persona in sospeso" : "\(missing) persone in sospeso",
                          systemImage:"exclamationmark.circle").foregroundStyle(FRBStyle.missing)
                } else if !book.people.isEmpty {
                    Label("Completata",systemImage:"checkmark.circle.fill").foregroundStyle(FRBStyle.success)
                } else if let due = book.due {
                    Text("Scadenza \(due,format:.dateTime.day().month().year())").foregroundStyle(FRBStyle.blue)
                }
            }.font(.caption.weight(.semibold))
        }.padding(.vertical,7)
    }
}

private struct AmountField:View {
    let title:String
    @Binding var cents:Int
    var body:some View {
        LabeledContent(title) {
            TextField("Euro",value:Binding(get:{Double(cents)/100},set:{ guard $0.isFinite else { return }; cents = Int((min(max($0,0),100000)*100).rounded()) }),format:.number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
}

struct NewBook: View {
    let source:String
    @Environment(\.modelContext) var db
    @Environment(\.dismiss) var dismiss
    @State var name = ""
    @State var kind = CollectionKind.payment
    @State var cents = 0
    @State var error = ""
    var onCreated: ((CollectionBook) -> Void)? = nil
    var body: some View {
        Form {
            Section("Raccolta") {
                TextField("Nome raccolta",text:$name)
                Picker("Cosa raccogli",selection:$kind) { ForEach(CollectionKind.allCases,id:\.self) { Label($0.rawValue,systemImage:$0.icon).tag($0) } }
                if kind != .form { AmountField(title:"Quota individuale (€)",cents:$cents) }
            }
            Section {
                Button("Crea raccolta") {
                    let book = CollectionBook(name.trimmingCharacters(in:.whitespacesAndNewlines),source:source)
                    book.kind = kind
                    book.cents = cents
                    db.insert(book)
                    do { try db.save(); onCreated?(book); dismiss() }
                    catch { db.delete(book); self.error = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            } footer: { Text("Puoi registrare un totale senza nomi oppure aggiungere i partecipanti quando serve.") }
            if !error.isEmpty { Text(error) }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas).navigationTitle("Nuova raccolta")
    }
}

struct BookDetail: View {
    @Bindable var book: CollectionBook
    @Environment(\.modelContext) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var exporting = false
    @State private var missingOnly = false

    var body: some View {
        let sorted = book.orderedPeople
        let missing = sorted.filter { !book.complete($0) }
        let visible = missingOnly ? missing : sorted
        Form {
            Section {
                BookOverview(book:book, outstanding:missing.count)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                ParticipantEntry(book:book)
                if !sorted.isEmpty {
                    Toggle(isOn:$missingOnly) {
                        Label("Solo mancanti (\(missing.count))",systemImage:"line.3.horizontal.decrease.circle")
                    }
                    if visible.isEmpty {
                        Label("Nessuna consegna in sospeso",systemImage:"checkmark.circle.fill")
                            .foregroundStyle(FRBStyle.success)
                    }
                    ForEach(visible) { person in
                        ParticipantRow(person:person,kind:book.kind)
                    }.onDelete { offsets in
                        for index in offsets { db.delete(visible[index]) }
                    }
                }
            } header: {
                Text("Partecipanti (\(sorted.count))")
            } footer: {
                if sorted.isEmpty {
                    Text("Puoi usare una sigla oppure registrare soltanto i totali senza nome.")
                } else {
                    Text("Tocca un nome per aggiornare le consegne. Scorri verso destra per registrare una consegna rapida.")
                }
            }
            Section {
                if book.tracksPayment { AmountField(title:"Totale senza nome (€)",cents:$book.unassignedCents) }
                if book.tracksForm { Stepper("Moduli senza nome · \(book.unassignedForms)",value:$book.unassignedForms,in:0...10000) }
            } header: { Text("Consegne senza nome") } footer: {
                Text("Inserisci solo le consegne non registrate tra i partecipanti. Questi totali non modificano i singoli stati.")
            }
            Section {
                Button { exporting = true } label: { Label("Esporta resoconto",systemImage:"square.and.arrow.up") }
                details
                Button(book.closed ? "Riapri raccolta" : "Chiudi raccolta",systemImage:book.closed ? "arrow.uturn.backward" : "checkmark.circle") {
                    book.closed.toggle()
                }
                Button("Elimina raccolta",systemImage:"trash",role:.destructive) { confirm = true }
            }
        }
        .scrollContentBackground(.hidden).background(FRBStyle.canvas)
        .navigationTitle(book.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Esporta",systemImage:"square.and.arrow.up") { exporting = true }
                .accessibilityIdentifier("exportCollection")
        }
        .sheet(isPresented:$exporting) { NavigationStack { CollectionExport(book:book) } }
        .confirmationDialog("Eliminare raccolta e partecipanti?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Elimina",role:.destructive) { db.delete(book); dismiss() }
        }
    }

    private var details: some View {
        DisclosureGroup {
            TextField("Nome",text:$book.title)
            Picker("Cosa raccogli",selection:Binding(get:{ book.kind },set:{ book.kind = $0 })) {
                ForEach(CollectionKind.allCases,id:\.self) { Label($0.rawValue,systemImage:$0.icon).tag($0) }
            }
            if book.tracksPayment { AmountField(title:"Quota individuale (€)",cents:$book.cents) }
            TextField("Note",text:$book.notes,axis:.vertical)
            Toggle("Imposta scadenza",isOn:Binding(get:{book.due != nil},set:{book.due = $0 ? Date():nil}))
            if let due = book.due { DatePicker("Scadenza",selection:Binding(get:{book.due ?? due},set:{book.due = $0})) }
            if let url = URL(string:book.source),url.scheme == "https" { Link("Circolare originale",destination:url) }
        } label: { Label("Dettagli raccolta",systemImage:"slider.horizontal.3") }
    }
}

private struct BookOverview: View {
    let book: CollectionBook
    let outstanding: Int

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label(book.kind.rawValue,systemImage:book.kind.icon).font(.subheadline.bold())
                Spacer()
                if book.closed { Label("Chiusa",systemImage:"lock.fill").font(.caption.bold()) }
            }
            Divider().overlay(.white.opacity(0.35))
            if book.tracksPayment {
                metric("Totale raccolto", value:collectionMoney(book.collected))
                if !book.people.isEmpty {
                    let count = book.people.lazy.filter { $0.payment != DeliveryStatus.exempt.rawValue }.count
                    Text("Quote previste per i nominativi · \(collectionMoney(book.cents * count))").font(.caption)
                }
            }
            if book.tracksForm { metric("Autorizzazioni ricevute",value:String(book.receivedForms)) }
            if !book.people.isEmpty {
                let total = book.people.count
                VStack(alignment:.leading,spacing:6) {
                    Text("\(total - outstanding) su \(total) senza pendenze").font(.subheadline.weight(.medium))
                    ProgressView(value:Double(total - outstanding),total:Double(total)).tint(.white)
                        .accessibilityLabel("Partecipanti senza pendenze")
                }
            }
            if let due = book.due {
                Label {
                    Text("Scadenza \(due,format:.dateTime.day().month().year().hour().minute())")
                } icon: { Image(systemName:"calendar") }.font(.subheadline)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
            .foregroundStyle(.white).background { BannerBackground() }
    }

    private func metric(_ label:String, value:String) -> some View {
        ViewThatFits(in:.horizontal) {
            HStack {
                Text(label).fixedSize()
                Spacer(minLength:12)
                Text(value).font(.title2.bold()).fixedSize()
            }
            VStack(alignment:.leading,spacing:2) {
                Text(label)
                Text(value).font(.title2.bold())
            }
        }.monospacedDigit()
    }
}

private struct ParticipantEntry: View {
    let book: CollectionBook
    @State private var alias = ""
    var body: some View {
        HStack {
            TextField("Nome o sigla",text:$alias)
                .textInputAutocapitalization(.words).submitLabel(.done).onSubmit(add)
            Button(action:add) {
                Label("Aggiungi",systemImage:"plus.circle.fill")
                    .labelStyle(.iconOnly).font(.title2).frame(minWidth:44,minHeight:44)
            }.buttonStyle(.borderless)
                .disabled(alias.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
    private func add() {
        let name = alias.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        book.people.append(Participant(name))
        alias = ""
    }
}

struct ParticipantRow: View {
    @Bindable var person:Participant
    let kind:CollectionKind
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let items = kind.requirements
        let missing = items.filter { $0.status(of:person).outstanding }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) : AnyLayout(HStackLayout(spacing:8))
        DisclosureGroup {
            ForEach(items,id:\.self) { item in
                statusPicker(item, value:item == .payment ? $person.payment : $person.form)
            }
            TextField("Note personali",text:$person.notes,axis:.vertical)
        } label: {
            VStack(alignment:.leading,spacing:8) {
                layout {
                    Text(person.alias).font(.headline)
                        .foregroundStyle(missing.isEmpty ? FRBStyle.heading : FRBStyle.missing)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    if !missing.isEmpty { MissingBadge() }
                }
                ForEach(items,id:\.self) { item in
                    let status = item.status(of:person)
                    Label(item.rawValue + " · " + status.label(for:item),systemImage:status.symbol)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(status.outstanding ? FRBStyle.missing : status == .received ? FRBStyle.success : Color.secondary)
                }
            }.padding(.vertical,6)
        }
        .swipeActions(edge:.leading,allowsFullSwipe:kind != .both) {
            if missing.contains(.payment) {
                Button("Quota versata",systemImage:"eurosign.circle") { person.payment = DeliveryStatus.received.rawValue }
                    .tint(FRBStyle.action)
            }
            if missing.contains(.form) {
                Button("Autorizzazione consegnata",systemImage:"signature") { person.form = DeliveryStatus.received.rawValue }
                    .tint(Color(red:0,green:0.43,blue:0.34))
            }
        }
    }

    private func statusPicker(_ item:Requirement,value:Binding<String>) -> some View {
        Picker(selection:value) {
            ForEach(DeliveryStatus.allCases,id:\.self) { state in
                Label(state.label(for:item),systemImage:state.symbol).tag(state.rawValue)
            }
        } label: { Label(item.rawValue,systemImage:item.symbol) }.pickerStyle(.menu)
    }
}

private struct MissingBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let badge = Label("Mancante",systemImage:"exclamationmark.circle.fill")
            .font(.caption.bold()).fixedSize(horizontal:false,vertical:true).layoutPriority(1)
            .foregroundStyle(FRBStyle.missing)
            .padding(.horizontal,8).padding(.vertical,5)
            .background(FRBStyle.missing.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
        Group {
            if reduceMotion || saving || phase != .active {
                badge
            } else {
                badge.phaseAnimator([false,true]) { content, pulse in
                    content.scaleEffect(pulse ? 1.035 : 1).opacity(pulse ? 0.88 : 1)
                } animation: { _ in .easeInOut(duration:1.05) }
            }
        }.onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)) { _ in
            saving = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}
