import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct DataExport: FileDocument {
    static var readableContentTypes:[UTType] { [.json] }
    var data:Data
    init(_ data:Data) { self.data = data }
    init(configuration:ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw FRBError("File vuoto.") }
        self.data = data
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

extension Notification.Name {
    static let stefyMemoryErased = Notification.Name("FRBMemoryErased")
}

enum LocalData {
    @MainActor static func export(_ db:ModelContext) throws -> Data {
        let fetched = try db.fetch(FetchDescriptor<SavedBulletin>())
        let circulars:[[String:Any]] = try fetched.compactMap { row in
            ["fonte":row.source,"contenuto":try JSONSerialization.jsonObject(with:row.data),"sintesi":row.summary]
        }
        let lessons:[[String:Any]] = try db.fetch(FetchDescriptor<Lesson>()).map {
            ["materia":$0.subject,"giorno":$0.day,"inizio":$0.start,"fine":$0.end,"docente":$0.teacher,"aula":$0.room,"note":$0.notes]
        }
        let date = ISO8601DateFormatter()
        let tasks:[[String:Any]] = try db.fetch(FetchDescriptor<Assignment>()).map {
            ["titolo":$0.title,"materia":$0.subject,"scadenza":date.string(from:$0.due),"tipo":$0.kind,"priorità":$0.priority,
             "completata":$0.done,"fonte":$0.source,"note":$0.notes,"documenti":$0.documentIDs]
        }
        let books:[[String:Any]] = try db.fetch(FetchDescriptor<CollectionBook>()).map { book in
            let people = book.people.map { ["sigla":$0.alias,"quota":$0.payment,"modulo":$0.form,"note":$0.notes] }
            return ["titolo":book.title,"fonte":book.source,"chiusa":book.closed,"quote":book.tracksPayment,"autorizzazioni":book.tracksForm,"centesimiSenzaNome":book.unassignedCents,"moduliSenzaNome":book.unassignedForms,"centesimi":book.cents,"note":book.notes,"scadenza":book.due.map(date.string(from:)) ?? "",
                    "partecipanti":people]
        }
        let files:[[String:Any]] = try db.fetch(FetchDescriptor<SchoolFile>()).map {
            ["nome":$0.name,"sha256":$0.digest,"categoria":$0.category,"fonte":$0.source,"estensione":$0.ext,"base64":$0.contents.base64EncodedString()]
        }
        let chat = try db.fetch(FetchDescriptor<ChatLine>(sortBy:[SortDescriptor(\.date)])).map {
            ["data":date.string(from:$0.date),"ruolo":$0.role,"testo":$0.text,"conversazione":$0.conversationID ?? "precedente"]
        }
        return try JSONSerialization.data(withJSONObject:["versione":2,"circolari":circulars,"lezioni":lessons,"attività":tasks,"raccolte":books,
                              "documenti":files,"conversazione":chat],options:[.sortedKeys])
    }
    @MainActor static func erase(_ db:ModelContext) throws {
        try db.transaction {
            try db.delete(model:SavedBulletin.self)
            try db.delete(model:Lesson.self)
            try db.delete(model:Assignment.self)
            try db.delete(model:CollectionBook.self)
            try db.delete(model:Participant.self)
            try db.delete(model:SchoolFile.self)
            try db.delete(model:ChatLine.self)
        }
        try Vault.remove("stefy-ai-profile")
        NotificationCenter.default.post(name: .stefyMemoryErased, object: nil)
    }
}

struct DataTools: View {
    @Environment(\.modelContext) var db
    @State var output:DataExport?
    @State var exporting = false
    @State var confirm = false
    @State var message = ""
    var body: some View {
        Form {
            Section("Archivio personale") {
                Text("L’esportazione include documenti, conversazione e sigle dei partecipanti alle raccolte. Scegli una destinazione privata.")
                Button("Esporta in File") {
                    do { output = DataExport(try LocalData.export(db)); exporting = true }
                    catch { message = error.localizedDescription }
                }
            }
            Section("Cancella dal telefono") {
                Text("Elimina circolari salvate, lezioni, attività, raccolte, conversazione e documenti archiviati in Francesco Redi.")
                Button("Cancella archivio locale",role:.destructive) { confirm = true }
            }
            if !message.isEmpty { Text(message) }
        }.navigationTitle("I tuoi dati")
        .confirmationDialog("Eliminare definitivamente l’archivio locale?",isPresented:$confirm) {
            Button("Elimina dati locali",role:.destructive) {
                do { try LocalData.erase(db); message = "Archivio locale cancellato." }
                catch { message = error.localizedDescription }
            }
        }.fileExporter(isPresented:$exporting,document:output,contentType:.json,defaultFilename:"Archivio-Francesco-Redi") { result in
            output = nil
            switch result { case .success: message = "Esportazione completata."; case .failure(let error): message = error.localizedDescription }
        }
    }
}

