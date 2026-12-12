import SwiftUI
import SwiftData

enum CollectionKind:String, CaseIterable {
    case payment = "Solo quote", form = "Solo autorizzazioni", both = "Quote e autorizzazioni"
    var icon:String {
        switch self {
        case .payment: "eurosign.circle.fill"
        case .form: "signature"
        case .both: "person.2.fill"
        }
    }
}

extension CollectionBook {
    var kind:CollectionKind {
        get { tracksPayment ? (tracksForm ? .both : .payment) : .form }
        set { tracksPayment = newValue != .form; tracksForm = newValue != .payment }
    }
    func complete(_ person:Participant) -> Bool {
        let finished = ["Completato","Non partecipa"]
        return (!tracksPayment || finished.contains(person.payment)) && (!tracksForm || finished.contains(person.form))
    }
    var finishedCount:Int { people.filter { complete($0) }.count }
    var isFinished:Bool { closed || (!people.isEmpty && finishedCount == people.count) }
    var collected:Int { unassignedCents + people.filter { $0.payment == "Completato" }.count * cents }
    var receivedForms:Int { unassignedForms + people.filter { $0.form == "Completato" }.count }
}

private func money(_ cents:Int) -> String { (Double(cents)/100).formatted(.currency(code:"EUR")) }

struct BooksView: View {
    @Query(sort:\CollectionBook.title) var books:[CollectionBook]
    @State var new = false
    var body: some View {
        List {
            Button("Nuova raccolta",systemImage:"plus.circle.fill") { new = true }
            if books.isEmpty {
                ContentUnavailableView("Nessuna raccolta",systemImage:"person.2",description:Text("Raccogli quote o autorizzazioni, anche senza un elenco di nomi."))
            }
            ForEach(books) { book in
                NavigationLink { BookDetail(book:book) } label: {
                    HStack {
                        Image(systemName:book.kind.icon).foregroundStyle(.teal).frame(width:32)
                        VStack(alignment:.leading,spacing:4) {
                            Text(book.title).font(.headline)
                            Text(summary(book)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }.accessibilityLabel(book.title)
            }
        }.navigationTitle("Raccolte").sheet(isPresented:$new) { NavigationStack { NewBook(source:"") } }
    }
    private func summary(_ book:CollectionBook) -> String {
        [book.closed ? "Chiusa" : "",book.tracksPayment ? money(book.collected) : "",book.tracksForm ? "\(book.receivedForms) moduli" : ""]
            .filter { !$0.isEmpty }.joined(separator:" · ")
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
                Picker("Cosa raccogli",selection:$kind) { ForEach(CollectionKind.allCases,id:\.self) { Text($0.rawValue) } }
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
        }.navigationTitle("Nuova raccolta")
    }
}

struct BookDetail: View {
    @Bindable var book:CollectionBook
    @State var alias = ""
    @Environment(\.modelContext) var db
    @Environment(\.dismiss) var dismiss
    @State var confirm = false
    @State private var includePeople = false
    var report:String {
        var lines = [book.title]
        if book.tracksPayment { lines.append("Quota individuale \(money(book.cents)) · Raccolto \(money(book.collected)) (senza nome \(money(book.unassignedCents)))") }
        if book.tracksForm { lines.append("Autorizzazioni ricevute \(book.receivedForms) (senza nome \(book.unassignedForms))") }
        guard includePeople else { return lines.joined(separator:"\n") }
        for person in book.people.sorted(by:{ $0.alias < $1.alias }) {
            lines.append([person.alias,book.tracksPayment ? "Quota: " + person.payment : "",book.tracksForm ? "Modulo: " + person.form : ""].filter { !$0.isEmpty }.joined(separator:" · "))
        }
        return lines.joined(separator:"\n")
    }
    var body: some View {
        Form {
            Section("Riepilogo") {
                if book.tracksPayment {
                    LabeledContent("Totale raccolto",value:money(book.collected))
                    if !book.people.isEmpty {
                        LabeledContent("Quote previste per i nominativi",value:money(book.cents * book.people.filter { $0.payment != "Non partecipa" }.count))
                    }
                }
                if book.tracksForm { LabeledContent("Autorizzazioni ricevute",value:String(book.receivedForms)) }
                if !book.people.isEmpty {
                    ProgressView(value:Double(book.finishedCount),total:Double(book.people.count)) {
                        Text("\(book.finishedCount) di \(book.people.count) completati")
                    }
                }
            }
            Section {
                if book.tracksPayment { AmountField(title:"Totale senza nome (€)",cents:$book.unassignedCents) }
                if book.tracksForm { Stepper("Moduli senza nome: \(book.unassignedForms)",value:$book.unassignedForms,in:0...10000) }
            } header: { Text("Consegne senza nome") } footer: { Text("Inserisci solo le consegne che non hai già registrato tra i partecipanti.") }
            Section("Partecipanti") {
                ForEach(book.people.sorted { $0.alias < $1.alias }) { person in
                    ParticipantRow(person:person,kind:book.kind)
                }.onDelete { offsets in
                    let sorted = book.people.sorted { $0.alias < $1.alias }
                    for index in offsets { db.delete(sorted[index]) }
                }
                HStack {
                    TextField("Nome o sigla",text:$alias)
                    Button("Aggiungi") {
                        book.people.append(Participant(alias.trimmingCharacters(in:.whitespacesAndNewlines)))
                        alias = ""
                    }.disabled(alias.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            Section {
                DisclosureGroup("Dettagli raccolta") {
                    TextField("Nome",text:$book.title)
                    Picker("Cosa raccogli",selection:Binding(get:{ book.kind },set:{ book.kind = $0 })) {
                        ForEach(CollectionKind.allCases,id:\.self) { Text($0.rawValue) }
                    }
                    if book.tracksPayment { AmountField(title:"Quota individuale (€)",cents:$book.cents) }
                    TextField("Note",text:$book.notes,axis:.vertical)
                    Toggle("Imposta scadenza",isOn:Binding(get:{book.due != nil},set:{book.due = $0 ? Date():nil}))
                    if let due = book.due { DatePicker("Scadenza",selection:Binding(get:{book.due ?? due},set:{book.due = $0})) }
                    if let url = URL(string:book.source),url.scheme == "https" { Link("Circolare originale",destination:url) }
                }
                Button(book.closed ? "Riapri raccolta" : "Chiudi raccolta",systemImage:book.closed ? "arrow.uturn.backward" : "checkmark.circle") {
                    book.closed.toggle()
                }
                if !book.people.isEmpty {
                    Toggle("Includi partecipanti e stati nel resoconto", isOn: $includePeople)
                    if includePeople { Text("Condividi solo con chi è autorizzato a conoscere quote e consegne.").font(.footnote) }
                }
                ShareLink(item:report) { Label("Condividi resoconto",systemImage:"square.and.arrow.up") }
                Button("Elimina raccolta",role:.destructive) { confirm = true }
            }
        }.navigationTitle(book.title).confirmationDialog("Eliminare raccolta e partecipanti?",isPresented:$confirm) {
            Button("Elimina",role:.destructive) { db.delete(book); dismiss() }
        }
    }
}

struct ParticipantRow: View {
    @Bindable var person:Participant
    let kind:CollectionKind
    private let statuses = ["In attesa","Completato","Mancante","Non partecipa","Da confermare"]
    var body: some View {
        DisclosureGroup {
            if kind != .form { status("Quota",value:$person.payment) }
            if kind != .payment { status("Autorizzazione",value:$person.form) }
            TextField("Note",text:$person.notes,axis:.vertical)
        } label: {
            VStack(alignment:.leading,spacing:4) {
                Text(person.alias)
                let states = [kind != .form ? "Quota · " + person.payment : "",kind != .payment ? "Modulo · " + person.form : ""]
                Text(states.filter { !$0.isEmpty }.joined(separator:"   ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge:.leading,allowsFullSwipe:kind != .both) {
            if kind != .form && person.payment != "Completato" {
                Button("Quota ricevuta",systemImage:"eurosign.circle") { person.payment = "Completato" }.tint(.teal)
            }
            if kind != .payment && person.form != "Completato" {
                Button("Modulo ricevuto",systemImage:"signature") { person.form = "Completato" }.tint(.indigo)
            }
        }
    }
    private func status(_ title:String,value:Binding<String>) -> some View {
        Picker(title,selection:value) {
            ForEach(statuses,id:\.self) { Text($0 == "In attesa" ? "Da registrare" : $0).tag($0) }
        }
    }
}
