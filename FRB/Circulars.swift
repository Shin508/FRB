import SwiftUI
import SwiftData
import Foundation
import UserNotifications

// Public feed is sufficient for discovery on a phone without a paired monitor.
final class SchoolRSS: NSObject, XMLParserDelegate {
    var items: [Bulletin] = []
    private var fields: [String:String]?
    private var element = ""
    private let formatter:DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier:"en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"; return f
    }()
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String] = [:]) {
        if elementName == "item" { fields = [:] }
        element = elementName
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) { fields?[element,default:""] += string }
    func parser(_ parser:XMLParser,foundCDATA data:Data) { fields?[element,default:""] += String(decoding:data,as:UTF8.self) }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?) {
        element = ""
        guard elementName == "item",let f = fields else { return }
        fields = nil
        guard let u = URL(string:(f["link"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)),
              u.scheme == "https",u.host == "www.isfrancescoredi.edu.it",let title = f["title"],
              let date = formatter.date(from:(f["pubDate"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)) else { return }
        let day = DateFormatter(); day.locale = Locale(identifier:"en_US_POSIX"); day.timeZone = SchoolTime.calendar.timeZone; day.dateFormat = "yyyy-MM-dd"
        let desc = (f["description"] ?? "").replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
        items.append(Bulletin(url:u,title:title,published:day.string(from:date),description:desc,body:"",revision:"",attachments:[]))
    }
    static func fetch() async throws -> [Bulletin] {
        let req = URLRequest(url:URL(string:"https://www.isfrancescoredi.edu.it/circolare/feed/")!)
        let data = try await HTTP.send(req)
        let reader = SchoolRSS(), parser = XMLParser(data:data)
        parser.delegate = reader
        guard parser.parse(),!reader.items.isEmpty else { throw FRBError("Feed della scuola non leggibile.") }
        return reader.items
    }
}

@MainActor final class CircularSync: ObservableObject {
    static let shared = CircularSync()
    private var readingFeedOnly = false
    private var waiting:[CheckedContinuation<Void,Never>] = []
    private(set) var succeeded = false
    @Published var busy = false
    @Published var message = ""
    func refresh(_ db: ModelContext, background:Bool = false) async {
        if FRBApp.testing { return }
        if busy {
            let needsArchive = readingFeedOnly && !background
            await withCheckedContinuation { waiting.append($0) }
            if needsArchive && !Task.isCancelled { await refresh(db) }
            return
        }
        succeeded = false
        busy = true
        readingFeedOnly = background
        defer {
            busy = false
            let completed = waiting
            waiting.removeAll()
            completed.forEach { $0.resume() }
        }
        do {
            if background {
                // A refresh task has a short execution window. Index just the feed;
                // the full archive and its pagination resume in the foreground.
                let items = try await SchoolRSS.fetch()
                var fresh:[Bulletin] = []
                for item in items {
                    try Task.checkCancellation()
                    let source = item.id
                    let lookup = FetchDescriptor<SavedBulletin>(predicate:#Predicate { $0.source == source })
                    if try db.fetchCount(lookup) == 0 {
                        db.insert(try SavedBulletin(item))
                        fresh.append(item)
                    }
                }
                try db.save()
                await notify(fresh)
                succeeded = true
                return
            }
            var known = Dictionary(uniqueKeysWithValues:try db.fetch(FetchDescriptor<SavedBulletin>()).map { ($0.source,$0) })
            let defaults = UserDefaults.standard
            for row in known.values where row.indexedTitle.isEmpty {
                if let item = row.value { try row.update(item) }
            }
            if !UserDefaults.standard.bool(forKey:"seed20261206") || known.isEmpty {
                if let asset = NSDataAsset(name:"Archive") {
                    let bytes = asset.data
                    let seed = try await Task.detached { try JSONDecoder().decode([Bulletin].self,from:bytes) }.value
                    message = "Sto preparando l’archivio sul telefono…"
                    for (index,item) in seed.enumerated() where known[item.id] == nil {
                        if index.isMultiple(of:200) {
                            try Task.checkCancellation()
                            await Task.yield()
                        }
                        let row = try SavedBulletin(item); db.insert(row); known[item.id] = row
                    }
                    try db.save()
                    defaults.set(seed.prefix(20).map(\.id),forKey:"archiveFrontier")
                    defaults.set(true,forKey:"seed20261206")
                }
            }
            var page = 1
            var discovered:[Bulletin] = []
            let frontier = Set(defaults.stringArray(forKey:"archiveFrontier") ?? [])
            var nextFrontier:[String] = []
            var seen = Set<String>()
            while true {
                try Task.checkCancellation()
                let items:[Bulletin]
                do {
                    items = try await SchoolArticle.archive(page:page)
                    if page == 1 { nextFrontier = items.map(\.id) }
                }
                catch {
                    guard page == 1 else { throw error }
                    items = try await SchoolRSS.fetch()
                }
                let overlap = items.contains { frontier.contains($0.id) }
                let unseen = items.filter { seen.insert($0.id).inserted }
                if unseen.isEmpty { break }
                discovered += unseen
                if nextFrontier.isEmpty || overlap || items.count < 20 { break }
                page += 1
                try await Task.sleep(nanoseconds:2_000_000_000)
            }
            let fresh = discovered.filter { known[$0.id] == nil }
            for item in discovered {
                if let row = known[item.id] {
                    if let old = row.value,old.body.isEmpty,old != item { try row.update(item) }
                } else {
                    let row = try SavedBulletin(item); db.insert(row); known[item.id] = row
                }
            }
            try db.save()
            if !nextFrontier.isEmpty { defaults.set(nextFrontier,forKey:"archiveFrontier") }
            await notify(fresh)
            defaults.set(true,forKey:"circolariBaseline")
            succeeded = true
            message = "Archivio aggiornato alle " + Date.now.formatted(date:.omitted,time:.shortened)
        } catch { message = "Aggiornamento fallito. " + error.localizedDescription }
    }
    private func notify(_ fresh:[Bulletin]) async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey:"circolariBaseline"), defaults.bool(forKey:"push"),
              !defaults.bool(forKey:"muteLocalSchoolNotifications"), !Server.pushEnrolled else { return }
        for item in fresh {
            let notice = UNMutableNotificationContent()
            notice.title = "Nuova circolare"
            notice.body = item.title
            notice.userInfo = ["url":item.id]
            notice.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:item.id,content:notice,trigger:nil))
        }
    }
}

struct CircularsView: View {
    @Query(sort:[SortDescriptor(\SavedBulletin.indexedDate,order:.reverse),SortDescriptor(\SavedBulletin.indexedTitle,order:.reverse)]) var saved:[SavedBulletin]
    @Environment(\.modelContext) var db
    @EnvironmentObject var sync:CircularSync
    @AppStorage("openCircular") var deepLink = ""
    @State var selected:SavedBulletin?
    @State var search = ""
    @State var page = 1
    var body: some View {
        List {
            if !sync.message.isEmpty { Text(sync.message).font(.footnote).foregroundStyle(.secondary) }
            let matches = matchingBulletins(saved,search:search)
            let pages = max(1,(matches.count + 19)/20)
            let current = min(page,pages)
            ForEach(matches.dropFirst((current-1)*20).prefix(20)) { row in
                NavigationLink { BulletinDetail(row:row) } label: { BulletinRow(row:row) }
            }
            if matches.isEmpty && !saved.isEmpty { Text("Nessuna circolare trovata") }
            if pages > 1 {
                HStack {
                    Button("Indietro") { page = current-1 }.disabled(current == 1)
                    Spacer()
                    Picker("Pagina",selection:$page) {
                        ForEach(1...pages,id:\.self) { Text("Pagina \($0)").tag($0) }
                    }
                    Spacer()
                    Button("Avanti") { page = current+1 }.disabled(current == pages)
                }.buttonStyle(.borderless)
            }
            if saved.isEmpty {
                if sync.busy { ProgressView("Caricamento delle circolari") }
                else { ContentUnavailableView("Archivio vuoto",systemImage:"tray",description:Text("Aggiorna per leggere le circolari della scuola.")) }
            }
        }.navigationTitle("Circolari").searchable(text:$search,prompt:"Cerca per titolo o numero")
        .onChange(of:search) { _,_ in page = 1 }
        .refreshable { await sync.refresh(db) }
        .toolbar { Button("Aggiorna",systemImage:"arrow.clockwise") { Task { await sync.refresh(db) } }.disabled(sync.busy) }
        .task(id:deepLink) {
            if !deepLink.isEmpty {
                if !saved.contains(where:{$0.source == deepLink}) { await sync.refresh(db) }
                if let target = try? db.fetch(FetchDescriptor<SavedBulletin>()).first(where:{$0.source == deepLink}) {
                    selected = target; deepLink = ""
                }
            } else if saved.isEmpty { await sync.refresh(db) }
        }.sheet(item:$selected) { row in NavigationStack { BulletinDetail(row:row) } }
    }
}
func matchingBulletins(_ rows:[SavedBulletin],search:String) -> [SavedBulletin] {
    let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !query.isEmpty else { return rows }
    if query.allSatisfy(\.isNumber),let requested = Int(query) {
        return rows.filter {
            let number = $0.indexedTitle.drop(while:{ !$0.isNumber }).prefix(while:{ $0.isNumber })
            return Int(number) == requested
        }
    }
    return rows.filter { $0.indexedTitle.localizedStandardContains(query) }
}
struct BulletinRow: View {
    let row:SavedBulletin
    var body: some View {
        if let item = row.value {
            VStack(alignment:.leading,spacing:6) {
                Text(item.published).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(item.title).font(.headline).lineLimit(3)
            }.padding(.vertical,4)
        }
    }
}
struct BulletinDetail: View {
    @Bindable var row:SavedBulletin
    @Environment(\.modelContext) var db
    @Query var files:[SchoolFile]
    @State var busy = false
    @State var error = ""
    @State var draft = ""
    @State var style = "Informale"
    @State var selectedFile:SchoolFile?
    var body: some View {
        List {
            if let item = row.value {
                Section("Contenuto ufficiale") {
                    Text(item.title).font(.title2.bold())
                    Text(item.published).foregroundStyle(.secondary)
                    if item.body.isEmpty {
                        Text(item.description)
                        if !busy { Button("Scarica testo e allegati") { Task { await caricaOriginale(item) } } }
                    } else { Text(item.body).textSelection(.enabled) }
                    Link("Apri l’originale sul sito",destination:item.url)
                    ForEach(item.attachments,id:\.url) { file in
                        Button(file.name) { load(file,item) }.disabled(busy)
                    }
                }
                Section("Analisi AI") {
                    NavigationLink("Chiedi a Francesco Redi") { AssistantView(bulletin: item) }
                    if !row.summary.isEmpty { Text(row.summary).textSelection(.enabled) }
                    Button("Analizza testo e PDF salvati") { generate(item,message:false) }.disabled(busy || item.body.isEmpty)
                }
                Section("Messaggio per la classe") {
                    Picker("Tono",selection:$style) { ForEach(["Informale","Neutro","Formale"],id:\.self) { Text($0) } }
                    Button("Prepara bozza con AI") { generate(item,message:true) }.disabled(busy || item.body.isEmpty)
                    if !draft.isEmpty {
                        TextField("Bozza da condividere",text:$draft,axis:.vertical)
                        Button("Copia") { UIPasteboard.general.string = draft }
                        ShareLink(item:draft) { Label("Condividi",systemImage:"square.and.arrow.up") }
                    }
                }
                Section("Organizza") {
                    NavigationLink("Crea attività collegata") { NewTask(source:item.id) }
                    NavigationLink("Apri una raccolta") { NewBook(source:item.id) }
                }
            }
            if busy { ProgressView() }
            if !error.isEmpty { Text(error) }
        }.navigationTitle("Circolare").navigationBarTitleDisplayMode(.inline)
        .task(id:row.source) {
            if let item = row.value,item.body.isEmpty { await caricaOriginale(item) }
        }.sheet(item:$selectedFile) { f in NavigationStack { FileDetail(file:f) } }
    }
    func caricaOriginale(_ item:Bulletin) async {
            guard !busy else { return }
            busy = true
            error = ""
            defer { busy = false }
            do {
                let full = try await SchoolArticle.fetch(item)
                try row.update(full)
                try db.save()
            } catch { self.error = error.localizedDescription }
    }
    func load(_ file:Attachment,_ item:Bulletin) {
        Task {
            busy = true; defer { busy = false }
            do {
                let data = try await Documents.download(file.url)
                let ext = file.url.query == "pdf=true" ? "pdf":file.url.pathExtension
                let stored = try Documents.save(data,name:file.name,ext:ext,source:item.id,in:db)
                selectedFile = stored
            } catch { self.error = error.localizedDescription }
        }
    }
    func generate(_ item:Bulletin,message:Bool) {
        Task {
            busy = true; error = ""; defer { busy = false }
            do {
                let docs = files.filter { $0.source == item.id && $0.ext.lowercased() == "pdf" }
                let texts = try docs.map { "\nAllegato \($0.name)\n" + (try Documents.text($0)) }
                let source = item.title + "\n" + item.body + texts.joined()
                guard source.count < 120000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
                let instructions = message ? "Scrivi soltanto un messaggio \(style.lowercased()) per il gruppo classe, con destinatari, date e cosa fare." :
                    "Organizza la sintesi in comunicazione, destinatari, date, attività, documenti, costi e autorizzazioni. Includi una sezione «Cosa deve fare il rappresentante di classe?». Per ogni obbligo esplicito cita un breve passo della fonte, scadenza, studenti, materiali e passaggi consigliati. Se assente scrivi che nessuna azione è indicata nel testo esaminato. Segnala separatamente deduzioni e dubbi."
                let reply = try await FRBAI.summarize(source, instructions: instructions + "\nSono inclusi soltanto il testo e i PDF salvati. Segnala allegati non esaminati. Elenco pubblicato: " + item.attachments.map(\.name).joined(separator:", "))
                if message { draft = reply } else { row.summary = reply; try db.save() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

