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
    private let day:DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier:"en_US_POSIX")
        value.timeZone = SchoolTime.calendar.timeZone
        value.dateFormat = "yyyy-MM-dd"
        return value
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
    static var automatic: Bool { UserDefaults.standard.object(forKey: "autoCirculars") as? Bool ?? true }
    private(set) var generation = UUID()
    func invalidate() { stopPreparing(); generation = UUID(); message = ""; preparation = "" }
    private var readingFeedOnly = false
    private var waiting:[CheckedContinuation<Void,Never>] = []
    private(set) var succeeded = false
    @Published var busy = false
    @Published var message = ""
    func refresh(_ db: ModelContext, background:Bool = false) async {
        if FRBApp.testing { return }
        let current = generation
        if busy {
            let needsArchive = readingFeedOnly && !background
            await withCheckedContinuation { waiting.append($0) }
            if current == generation && needsArchive && !Task.isCancelled { await refresh(db) }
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
                guard generation == current else { return }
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
                    guard generation == current else { return }
                    message = "Sto preparando l’archivio sul dispositivo…"
                    for (index,item) in seed.enumerated() where known[item.id] == nil {
                        if index.isMultiple(of:200) {
                            try Task.checkCancellation()
                            await Task.yield()
                            guard generation == current else { return }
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
                guard generation == current else { return }
                let overlap = items.contains { frontier.contains($0.id) }
                let unseen = items.filter { seen.insert($0.id).inserted }
                if unseen.isEmpty { break }
                discovered += unseen
                if nextFrontier.isEmpty || overlap || items.count < 20 { break }
                page += 1
                try await Task.sleep(nanoseconds:2_000_000_000)
            }
            guard generation == current else { return }
            let fresh = discovered.filter { known[$0.id] == nil }
            for item in discovered {
                if let row = known[item.id] {
                    if let old = row.value, old != item,
                       old.body.isEmpty || old.title != item.title || (!item.description.isEmpty && old.description != item.description) {
                        try row.update(item)
                        row.summary = ""
                    }
                } else {
                    let row = try SavedBulletin(item); db.insert(row); known[item.id] = row
                }
            }
            try db.save()
            if !nextFrontier.isEmpty { defaults.set(nextFrontier,forKey:"archiveFrontier") }
            await notify(fresh)
            guard generation == current else { return }
            defaults.set(true,forKey:"circolariBaseline")
            succeeded = true
            if Self.automatic && defaults.bool(forKey:"aiEnabled") && defaults.bool(forKey:"stefyLocalContext") {
                prepareTexts(db,all:false)
            }
            message = "Archivio aggiornato alle " + Date.now.formatted(date:.omitted,time:.shortened)
        } catch { message = "Aggiornamento fallito. " + error.localizedDescription }
    }
    @Published private(set) var preparing = false
    @Published private(set) var preparation = ""
    private var preparationTask: Task<Void,Never>?

    func stopPreparing() { preparationTask?.cancel() }

    // Il contenuto si aggiorna solo nel flusso Circolari. Nessuna domanda,
    // classe o parola cercata influisce sulle richieste verso la scuola.
    func prepareTexts(_ db: ModelContext, all: Bool) {
        guard !FRBApp.testing, !preparing else { return }
        let current = generation
        let process = ProcessInfo.processInfo
        let canPrepareAutomatically = { @MainActor in
            Self.automatic && UserDefaults.standard.bool(forKey:"aiEnabled")
                && UserDefaults.standard.bool(forKey:"stefyLocalContext") && !process.isLowPowerModeEnabled
                && process.thermalState != .serious && process.thermalState != .critical
                && UIApplication.shared.applicationState == .active
        }
        guard all || canPrepareAutomatically() else { return }
        preparing = true
        preparation = ""
        preparationTask = Task { @MainActor in
            defer { preparing = false; preparationTask = nil }
            do {
                let query = CircularSearch("")
                let archive = try db.fetch(SavedBulletin.archive())
                var pending = [Bulletin]()
                for row in archive where query.includes(row.indexedDate) {
                    if let item = row.value, item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        pending.append(item)
                    }
                }
                // Le comunicazioni sulle variazioni hanno precedenza nel recupero iniziale.
                let urgent = pending.filter { CircularSearch.scheduleIntent(ItalianText.fold($0.title)) != nil }
                let ids = Set(urgent.map(\.id))
                var ordered = Array(pending.prefix(2))
                ordered.append(contentsOf:urgent.filter { !pending.prefix(2).contains($0) })
                ordered.append(contentsOf:pending.dropFirst(2).filter { !ids.contains($0.id) })
                let requests = ordered.prefix(all ? ordered.count : 3)
                var completed = 0
                var failures = 0
                for item in requests {
                    try Task.checkCancellation()
                    guard current == generation else { return }
                    if !all && !canPrepareAutomatically() { break }
                    preparation = "Salvataggio testi · \(completed + failures + 1) di \(requests.count)"
                    try await Task.sleep(for:.seconds(2))
                    if !all && !canPrepareAutomatically() { break }
                    do {
                        let full = try await SchoolArticle.fetch(item,unmeteredOnly:!all)
                        try Task.checkCancellation()
                        guard current == generation else { return }
                        guard !full.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                            failures += 1
                            continue
                        }
                        if let row = try SavedBulletin.lookup(item.id,in:db), row.value == item {
                            try row.update(full)
                            try db.save()
                            completed += 1
                        }
                    } catch {
                        try Task.checkCancellation()
                        failures += 1
                        if error is URLError || failures >= 3 { break }
                    }
                }
                guard current == generation else { return }
                let remaining = pending.count - completed
                preparation = remaining == 0 ? (!archive.contains(where:{ query.includes($0.indexedDate) }) ? "Aggiorna prima l’archivio." : "Testi dell’anno salvati per la lettura offline.") :
                    "\(remaining) testi ancora da salvare." + (failures > 0 ? " Verifica la connessione o riprova più tardi." : "")
            } catch {
                if current == generation { preparation = Task.isCancelled ? "Download interrotto. Puoi riprendere dai testi mancanti." : error.localizedDescription }
            }
        }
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

extension SavedBulletin {
    static func archive(limit: Int? = nil) -> FetchDescriptor<SavedBulletin> {
        var request = FetchDescriptor<SavedBulletin>(sortBy:[
            SortDescriptor(\.indexedDate,order:.reverse), SortDescriptor(\.indexedTitle,order:.reverse)
        ])
        request.fetchLimit = limit
        return request
    }

    static func matchingSource(_ source: String) -> FetchDescriptor<SavedBulletin> {
        var request = FetchDescriptor<SavedBulletin>(predicate:#Predicate { $0.source == source })
        request.fetchLimit = 1
        return request
    }

    static func lookup(_ source: String, in db: ModelContext) throws -> SavedBulletin? {
        try db.fetch(matchingSource(source)).first
    }
}

struct CircularsView: View {
    @State private var search = ""
    @State private var term = ""

    var body: some View {
        CircularArchive(search:term)
            .frbNavigation("Circolari", target: .circulars)
            .searchable(text:$search,prompt:"Cerca per titolo o numero")
            .task(id:search) {
                let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
                guard query != term else { return }
                if !query.isEmpty {
                    do { try await Task.sleep(for:.milliseconds(180)) } catch { return }
                }
                if !Task.isCancelled { term = query }
            }
    }
}

private struct CircularArchive: View {
    @Environment(\.tourStep) private var tour
    @Query(SavedBulletin.archive()) var saved:[SavedBulletin]
    @Environment(\.modelContext) var db
    @EnvironmentObject var sync:CircularSync
    @AppStorage("openCircular") var deepLink = ""
    @State var selected:SavedBulletin?
    let search: String
    @State var page = 1
    @State private var linkError = ""
    @State private var confirmDownload = false
    var body: some View {
        let matches = matchingBulletins(saved,search:search)
        let pages = max(1,(matches.count + 19)/20)
        let current = min(page,pages)
        ScrollViewReader { reader in
            List {
                VStack(alignment:.leading,spacing:6) {
                    if !saved.isEmpty {
                        Label(search.isEmpty ? "\(saved.count) circolari in archivio" : (matches.count == 1 ? "1 risultato" : "\(matches.count) risultati"),
                              systemImage:search.isEmpty ? "archivebox" : "magnifyingglass")
                            .font(.headline).foregroundStyle(FRBStyle.heading).monospacedDigit()
                        if pages > 1 {
                            Text("Pagina \(current) di \(pages)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !sync.message.isEmpty { Text(sync.message).font(.footnote).foregroundStyle(.secondary) }
                    if search.isEmpty && !saved.isEmpty {
                        if !sync.preparation.isEmpty { Text(sync.preparation).font(.footnote).foregroundStyle(.secondary) }
                        if sync.preparing {
                            Button("Interrompi download testi",role:.cancel) { sync.stopPreparing() }
                        } else {
                            Button("Scarica testi dell’anno",systemImage:"arrow.down.circle") { confirmDownload = true }
                                .disabled(sync.busy)
                        }
                    }
                    if !linkError.isEmpty { Text(linkError).font(.footnote).foregroundStyle(.secondary) }
                }.id("archiveTop").listRowBackground(FRBStyle.blue.opacity(0.08))
                ForEach(matches.dropFirst((current-1)*20).prefix(20)) { row in
                    SchoolLink { BulletinDetail(row:row) } label: { BulletinRow(row:row) }
                }
                if matches.isEmpty && !saved.isEmpty {
                    ContentUnavailableView("Nessuna circolare trovata",systemImage:"doc.text.magnifyingglass",
                                           description:Text("Prova il numero esatto o una parola del titolo."))
                }
                if pages > 1 {
                    HStack {
                        Button("Indietro",systemImage:"chevron.left") { page = current-1 }
                            .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44).disabled(current == 1)
                        Spacer()
                        Picker("Pagina",selection:Binding(get:{ current },set:{ page = $0 })) {
                            ForEach(1...pages,id:\.self) { Text("Pagina \($0)").tag($0) }
                        }.labelsHidden().pickerStyle(.menu)
                        Spacer()
                        Button("Avanti",systemImage:"chevron.right") { page = current+1 }
                            .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44).disabled(current == pages)
                    }.buttonStyle(.borderless)
                }
                if saved.isEmpty {
                    if sync.busy { ProgressView("Caricamento delle circolari") }
                    else { ContentUnavailableView("Archivio vuoto",systemImage:"tray",description:Text("Tocca Aggiorna per leggere le circolari della scuola.")) }
                }
            }
            .scrollContentBackground(.hidden).background(FRBStyle.canvas)
            .onChange(of:search) { _,_ in page = 1; reader.scrollTo("archiveTop",anchor:.top) }
            .onChange(of:current) { _,_ in reader.scrollTo("archiveTop",anchor:.top) }
        }
        .confirmationDialog("Scaricare i testi dell’anno scolastico?",isPresented:$confirmDownload,titleVisibility:.visible) {
            Button("Scarica testi mancanti") { sync.prepareTexts(db,all:true) }
        } message: {
            Text("FRB leggerà una alla volta le circolari mancanti dal sito della scuola, senza allegati. L’operazione può richiedere diversi minuti e usare dati mobili. Puoi interromperla e riprenderla.")
        }
        .refreshable { await sync.refresh(db) }
        .toolbar { Button("Aggiorna",systemImage:"arrow.clockwise") { Task { await sync.refresh(db) } }.disabled(sync.busy) }
        .task(id:deepLink) {
            if tour == nil && !deepLink.isEmpty {
                let source = deepLink
                linkError = ""
                do {
                    var target = try SavedBulletin.lookup(source,in:db)
                    if target == nil {
                        await sync.refresh(db)
                        guard !Task.isCancelled, source == deepLink else { return }
                        target = try SavedBulletin.lookup(source,in:db)
                    }
                    if let target { selected = target }
                    else { linkError = "Circolare non disponibile. Aggiorna l’archivio e cerca il numero." }
                } catch {
                    linkError = "Non riesco ad aprire la circolare. Riprova dall’archivio."
                }
                deepLink = ""
            } else if tour == nil && saved.isEmpty && CircularSync.automatic { await sync.refresh(db) }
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
    let row: SavedBulletin
    static func publication(_ raw: String) -> String { SchoolDay.publication(raw) }
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Label(Self.publication(row.indexedDate),systemImage:"calendar")
                .font(.caption.weight(.medium)).foregroundStyle(FRBStyle.blue)
            Text(row.indexedTitle).font(.headline).foregroundStyle(FRBStyle.heading).lineLimit(3)
            if !row.summary.isEmpty {
                Label("Sintesi disponibile",systemImage:"text.alignleft").font(.caption.bold()).foregroundStyle(FRBStyle.blue)
                    .padding(.horizontal,8).padding(.vertical,4).background(FRBStyle.blue.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
            }
        }.multilineTextAlignment(.leading).padding(.vertical,9)
    }
}

struct BulletinDetail: View {
    private enum Destination: Hashable { case assistant, task, book }
    @Bindable var row: SavedBulletin
    @Environment(\.modelContext) private var db
    @Environment(\.scenePhase) private var phase
    @Query private var files:[SchoolFile]
    @State private var loading = false
    @State private var analysis: Task<Void,Never>?
    @State private var error = ""
    @State private var draft = ""
    @State private var style = "Informale"
    @State private var writing = false
    @State private var expanded = false
    @State private var selectedFile: SchoolFile?
    @State private var destination: Destination?
    private var busy: Bool { loading || analysis != nil }

    var body: some View {
        Group {
            if let item = row.value {
                article(item)
                    .toolbar {
                        ToolbarItem(placement:.topBarTrailing) {
                            Menu("Altre azioni", systemImage:"ellipsis.circle") {
                                Button("Chiedi a Francesco Redi",systemImage:"sparkles") { destination = .assistant }
                                if !row.summary.isEmpty {
                                    Button("Aggiorna sintesi e PDF salvati",systemImage:"arrow.clockwise") {
                                        summarize(item)
                                    }.disabled(busy || item.body.isEmpty)
                                }
                                Button("Crea attività",systemImage:"checklist") { destination = .task }
                                Button("Crea raccolta",systemImage:"person.2") { destination = .book }
                                Link(destination:item.url) { Label("Apri l’originale",systemImage:"safari") }
                                ShareLink(item:item.url)
                            }
                        }
                    }
                    .navigationDestination(item:$destination) { page in
                        switch page {
                        case .assistant: AssistantView(bulletin:item)
                        case .task: NewTask(source:item.id)
                        case .book: NewBook(source:item.id)
                        }
                    }
                    .sheet(isPresented:$writing) {
                        ClassMessageView(item:item, style:$style, draft:$draft)
                    }
            } else {
                ContentUnavailableView("Circolare non disponibile",systemImage:"doc")
            }
        }
        .navigationTitle("Circolare").navigationBarTitleDisplayMode(.inline)
        .task(id:row.source) {
            if let item = row.value,item.body.isEmpty { await caricaOriginale(item) }
        }
        .sheet(item:$selectedFile) { f in NavigationStack { FileDetail(file:f) } }
        .onDisappear { analysis?.cancel() }
        .onChange(of:phase) { _, value in if value == .background { analysis?.cancel() } }
    }

    private func article(_ item:Bulletin) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    Label(BulletinRow.publication(item.published),systemImage:"calendar").font(.subheadline).foregroundStyle(FRBStyle.blue)
                    Text(item.title).font(.system(.title2,weight:.bold))
                    if !row.summary.isEmpty {
                        DisclosureGroup("Sintesi",isExpanded:$expanded) {
                            Text(row.summary).textSelection(.enabled).padding(.top,10)
                        }.padding().background(FRBStyle.blue.opacity(0.08),in:RoundedRectangle(cornerRadius:18))
                    }
                    Divider()
                    Text(item.body.isEmpty ? item.description : item.body).lineSpacing(5).textSelection(.enabled)
                    if item.body.isEmpty && !busy {
                        Button("Scarica testo e allegati") { Task { await caricaOriginale(item) } }
                    }
                    if !item.attachments.isEmpty {
                        DisclosureGroup("Allegati (\(item.attachments.count))") {
                            ForEach(item.attachments,id:\.url) { file in
                                Button(file.name,systemImage:"paperclip") { load(file,item) }
                                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).disabled(busy)
                            }
                        }.padding().background(Color(.secondarySystemBackground),in:RoundedRectangle(cornerRadius:18))
                    }
                }.frame(maxWidth:720,alignment:.leading).padding(20).id("start")
            }
            .onChange(of:expanded) { _, show in if show { reader.scrollTo("start",anchor:.top) } }
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:8) {
                    if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
                    if loading { ProgressView() }
                    else if analysis != nil {
                        HStack {
                            ProgressView("Preparo la sintesi…")
                            Button("Interrompi") { analysis?.cancel() }
                        }
                    } else {
                        Text("L’IA seleziona frasi originali. Verifica contesto e allegati.").font(.caption)
                        ViewThatFits(in:.horizontal) {
                            HStack { actions(item) }
                            VStack { actions(item) }
                        }.controlSize(.large).disabled(item.body.isEmpty)
                    }
                }.padding(12).frame(maxWidth:.infinity).background(.bar)
            }
        }
    }

    @ViewBuilder private func actions(_ item: Bulletin) -> some View {
        Button("Sintesi",systemImage:"sparkles") {
            if row.summary.isEmpty { summarize(item) } else { expanded.toggle() }
        }.buttonStyle(.bordered)
        Button("Messaggio",systemImage:"bubble.left.fill") { writing = true }.buttonStyle(.borderedProminent)
    }

    private func caricaOriginale(_ item:Bulletin) async {
        guard !busy else { return }
        loading = true
        error = ""
        defer { loading = false }
        do {
            let full = try await SchoolArticle.fetch(item)
            try Task.checkCancellation()
            guard row.modelContext != nil else { return }
            try row.update(full)
            try db.save()
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func load(_ file:Attachment,_ item:Bulletin) {
        loading = true
        error = ""
        let generation = CircularSync.shared.generation
        Task {
            defer { loading = false }
            do {
                let data = try await Documents.download(file.url)
                guard generation == CircularSync.shared.generation else { return }
                let ext = file.url.query == "pdf=true" ? "pdf":file.url.pathExtension
                selectedFile = try Documents.save(data,name:file.name,ext:ext,source:item.id,in:db)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func summarize(_ item:Bulletin) {
        error = ""
        analysis = Task {
            defer { analysis = nil }
            do {
                try SchoolAssistant.requireAccess()
                var source = item.title + "\n" + item.body
                for file in files where file.source == item.id && file.ext.lowercased() == "pdf" {
                    try Task.checkCancellation()
                    let text = try await Documents.pdfText(file.contents)
                    guard source.count + text.count < 120000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
                    source += "\nAllegato \(file.name)\n" + text
                }
                guard source.count < 120000 else { throw FRBError("Testo troppo lungo per una sola analisi.") }
                let reply = try await SchoolAssistant.summarize(source)
                try Task.checkCancellation()
                row.summary = reply
                try db.save()
                expanded = true
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

enum ClassMessage {
    static func source(_ text: String) -> String {
        let clean = text.replacingOccurrences(of:#"(?im)^\s*(?:(?:il|la)\s+)?(?:dirigente scolastic[oa]|preside|firma(?:to)? digitalmente|f\.to)\b[\s\S]*$"#,with:"",options:.regularExpression)
        if clean.count <= 4800 { return clean }
        return String(clean.prefix(3200)) + "\n[…]\n" + String(clean.suffix(1600))
    }

    static func clean(_ response: String, tone: String) throws -> String {
        var result = source(response)
            .replacingOccurrences(of:#"(?im)[ \t]*\bfont[ei]\s*[:\-–].*$"#,with:"",options:.regularExpression)
            .components(separatedBy:.newlines)
            .filter { $0.range(of:#"(?i)\b(?:preside|dirigente|font[ei]|firmato|protocollo)\b|https?://"#,options:.regularExpression) == nil }
            .joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\"«»")))
        if tone == "Informale" {
            result = result.replacingOccurrences(of:#"(?i)\b(?:bro|zio)\b[!, ]*|\bfra\b[!,]\s*"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"(?i)^(?:ciao |ehi )?(?:raga(?:zzi|zze)?|gentili studenti|cari compagni|ciao)[,!: ]*"#,with:"",options:.regularExpression)
            if !result.isEmpty { result = "Raga, " + result.prefix(1).lowercased() + String(result.dropFirst()) }
        }
        guard !result.isEmpty else { throw FRBError("La bozza non contiene informazioni utili. Prova a cambiare tono.") }
        return result
    }
}

private struct ClassMessageView: View {
    let item: Bulletin
    @Binding var style: String
    @Binding var draft: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var work: Task<Void,Never>?
    @State private var problem = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tono",selection:$style) {
                        ForEach(["Informale","Neutro","Formale"],id:\.self) { Text($0) }
                    }.pickerStyle(.segmented).disabled(work != nil)
                    if work != nil {
                        Button("Interrompi") { work?.cancel() }
                    } else {
                        Button(draft.isEmpty ? "Prepara bozza" : "Riscrivi bozza",systemImage:"sparkles") { generate() }
                    }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                } footer: { Text("La bozza usa il testo della circolare. Controlla date, nomi e allegati prima di condividerla.") }
                Section("Messaggio modificabile") {
                    TextEditor(text:$draft).frame(minHeight:150).disabled(work != nil)
                    if !draft.isEmpty {
                        Button(copied ? "Copiato" : "Copia",systemImage:copied ? "checkmark" : "doc.on.doc") {
                            UIPasteboard.general.string = draft
                            copied = true
                        }
                        ShareLink(item:draft) { Label("Condividi",systemImage:"square.and.arrow.up") }
                    }
                }
            }
            .navigationTitle("Messaggio alla classe").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fine") { dismiss() } }
            .onChange(of:draft) { _,_ in copied = false }
            .onDisappear { work?.cancel() }
            .onChange(of:phase) { _,value in if value == .background { work?.cancel() } }
        }
    }

    private func generate() {
        problem = ""
        let tone = style
        work = Task {
            defer { work = nil }
            do {
                let excerpt = ClassMessage.source(item.body)
                let reply = try await SchoolAssistant.summarize(excerpt,limit:2)
                try Task.checkCancellation()
                let text = try ClassMessage.clean(reply,tone:tone)
                draft = tone == "Formale" ? "Gentili compagni,\n" + text : text
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}
