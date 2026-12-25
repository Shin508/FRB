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
    func invalidate() {
        stopPreparing()
        paused = false
        indexingTask?.cancel()
        indexingTask = nil
        included.removeAll()
        indexed = false
        indexing = false
        generation = UUID()
        message = ""
        preparation = ""
    }

    // Solo gli URL riconosciuti, in memoria. Cambiando profilo si riusano i testi pubblici.
    private(set) var student: StudentClass?
    @Published private(set) var included = Set<String>()
    @Published private(set) var indexing = false
    private var indexed = false
    private var indexingTask: Task<Void,Never>?
    private var paused = false

    func activate(_ db: ModelContext, for target: StudentClass?) {
        let changed = student != target
        if changed {
            if !manual { stopPreparing() }
            student = target
            indexingTask?.cancel()
            indexing = false
            included.removeAll()
            indexed = false
            paused = false
        }
        if target != nil && !indexed && !indexing { rebuildIndex(db) }
        guard !FRBApp.testing else { return }
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey:"lastAttempt")
        if Self.automatic && (changed || Date.now.timeIntervalSince1970 - last > 900) {
            defaults.set(Date.now.timeIntervalSince1970,forKey:"lastAttempt")
            let current = generation
            Task {
                guard current == generation, Self.automatic else { return }
                await refresh(db)
            }
        } else if target != nil && !busy {
            prepareTexts(db,all:false)
        }
    }

    func suspend() {
        indexingTask?.cancel()
        indexing = false
        stopPreparing()
    }

    func rebuildIndex(_ db: ModelContext) {
        guard let student else { return }
        indexingTask?.cancel()
        indexed = false
        indexing = true
        indexingTask = Task(priority:.utility) { @MainActor in
            defer { if !Task.isCancelled { indexing = false; indexingTask = nil } }
            do {
                let rows = try db.fetch(SavedBulletin.archive())
                try Task.checkCancellation()
                var start = 0
                while start < rows.count {
                    try Task.checkCancellation()
                    let end = min(start + (start == 0 ? 20 : 100), rows.count)
                    let batch = rows[start..<end]
                    let data = batch.map(\.data)
                    let flags = try await Self.classify(data,for:student)
                    try Task.checkCancellation()
                    var matches = included
                    for (i,row) in batch.enumerated() where row.modelContext != nil && row.data == data[i] {
                        if flags[i] { matches.insert(row.source) } else { matches.remove(row.source) }
                    }
                    if matches != included { included = matches }
                    start = end
                    await Task.yield()
                }
                indexed = true
            } catch {
                if !Task.isCancelled { message = "Non riesco a controllare le circolari. Riprova con Aggiorna." }
            }
        }
    }

    nonisolated static func classify(_ data: [Data], for student: StudentClass) async throws -> [Bool] {
        let decoder = JSONDecoder()
        return try data.map { record in
            try Task.checkCancellation()
            guard let item = try? decoder.decode(Bulletin.self,from:record) else { return false }
            return student.audience(of:item) == .included
        }
    }

    func recheck(_ item: Bulletin) {
        guard let student else { return }
        if student.audience(of:item) == .included { included.insert(item.id) }
        else { included.remove(item.id) }
    }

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
                if !fresh.isEmpty { WidgetSharing.refreshCirculars(db) }
                await notify(fresh)
                guard current == generation else { return }
                if UIApplication.shared.applicationState == .active {
                    for item in fresh { recheck(item) }
                    if !fresh.isEmpty || student != nil { prepareTexts(db,all:false,restart:!fresh.isEmpty) }
                } else if !fresh.isEmpty { indexed = false }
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
                    rebuildIndex(db)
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
            if !indexed && !indexing && UIApplication.shared.applicationState == .active {
                rebuildIndex(db)
            } else if student != nil {
                for item in discovered {
                    if let saved = known[item.id]?.value { recheck(saved) }
                }
            }
            if !nextFrontier.isEmpty { defaults.set(nextFrontier,forKey:"archiveFrontier") }
            await notify(fresh)
            guard generation == current else { return }
            defaults.set(true,forKey:"circolariBaseline")
            succeeded = true
            prepareTexts(db,all:false,restart:!fresh.isEmpty)
            message = "Archivio aggiornato alle " + Date.now.formatted(date:.omitted,time:.shortened)
        } catch {
            guard current == generation && !Task.isCancelled else { return }
            message = "Aggiornamento fallito. " + error.localizedDescription
            if !background && student != nil { prepareTexts(db,all:false) }
        }
    }
    @Published private(set) var preparing = false
    @Published private(set) var preparation = ""
    private var preparationTask: Task<Void,Never>?
    private var manual = false

    // Prime venti anche a settembre, poi il resto dell'anno. Non si scelgono URL in base ai destinatari.
    nonisolated static func textPlan(_ records: [Data], year: CircularSearch, personalized: Bool) async throws -> [Bulletin] {
        let decoder = JSONDecoder()
        var candidates = [(item: Bulletin, number: Int)]()
        for data in records {
            try Task.checkCancellation()
            guard let item = try? decoder.decode(Bulletin.self,from:data),
                  !item.published.isEmpty, item.published <= year.todayISO else { continue }
            candidates.append((item,CircularSearch.reference(item.title) ?? 0))
        }
        candidates.sort { lhs,rhs in
            lhs.item.published == rhs.item.published ? lhs.number > rhs.number : lhs.item.published > rhs.item.published
        }
        let pending = candidates.enumerated().compactMap { offset, entry -> Bulletin? in
            guard (personalized && offset < 20) || year.includes(entry.item.published),
                  entry.item.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
            return entry.item
        }
        if personalized { return pending }
        let tail = pending.dropFirst(2)
        let urgent = tail.filter {
            let text = ItalianText.fold($0.title + " " + $0.description)
            return CircularSearch.scheduleIntent(text) != nil || text.contains("assemblea sindacale")
        }
        let ids = Set(urgent.map(\.id))
        return Array(pending.prefix(2)) + urgent + tail.filter { !ids.contains($0.id) }
    }

    func stopPreparing(pause: Bool = false) {
        if pause { paused = true }
        preparationTask?.cancel()
    }

    // L'ordine delle pagine resta uguale per tutte le classi e sedi.
    func prepareTexts(_ db: ModelContext, all: Bool, restart: Bool = false) {
        guard !FRBApp.testing else { return }
        if all { paused = false }
        guard !paused else { return }
        let current = generation
        let process = ProcessInfo.processInfo
        let canPrepareAutomatically = { @MainActor in
            Self.automatic && (self.student != nil || (UserDefaults.standard.bool(forKey:"aiEnabled")
                && UserDefaults.standard.bool(forKey:"stefyLocalContext"))) && !process.isLowPowerModeEnabled
                && process.thermalState != .serious && process.thermalState != .critical
                && UIApplication.shared.applicationState == .active
        }
        guard all || canPrepareAutomatically() else { return }
        if preparing {
            guard let task = preparationTask, task.isCancelled || (restart && !manual) else { return }
            task.cancel()
            Task {
                await task.value
                if current == generation { prepareTexts(db,all:all) }
            }
            return
        }
        manual = all
        preparing = true
        preparation = ""
        preparationTask = Task { @MainActor in
            defer { preparing = false; preparationTask = nil }
            do {
                let query = CircularSearch("")
                let archive = try db.fetch(SavedBulletin.archive())
                let personalized = student != nil && !all
                let recent = archive.lazy.filter { $0.indexedDate <= query.todayISO }.prefix(20)
                let cutoff = personalized ? min(recent.last?.indexedDate ?? query.firstDay,query.firstDay) : query.firstDay
                let records = archive.prefix { $0.indexedDate >= cutoff }.map(\.data)
                let pending = try await Self.textPlan(records,year:query,personalized:personalized)
                try Task.checkCancellation()
                let requests = pending.prefix(all || personalized ? pending.count : 8)
                var completed = 0
                var failures = 0
                var consecutiveErrors = 0
                for item in requests {
                    try Task.checkCancellation()
                    guard current == generation else { return }
                    if !all && !canPrepareAutomatically() { break }
                    let operation = personalized ? "Controllo circolari" : "Salvataggio testi"
                    preparation = "\(operation) · \(completed + failures + 1) di \(requests.count)"
                    try await Task.sleep(for:.seconds(2))
                    if !all && !canPrepareAutomatically() { break }
                    do {
                        guard let row = try SavedBulletin.lookup(item.id,in:db), row.value == item else {
                            completed += 1
                            continue
                        }
                        let full = try await SchoolArticle.fetch(item,unmeteredOnly:!all)
                        try Task.checkCancellation()
                        guard current == generation else { return }
                        consecutiveErrors = 0
                        guard !full.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                            failures += 1
                            continue
                        }
                        if row.modelContext != nil && row.value == item {
                            try row.update(full)
                            try db.save()
                            recheck(full)
                        }
                        completed += 1
                    } catch {
                        try Task.checkCancellation()
                        failures += 1
                        consecutiveErrors += 1
                        if error is URLError || (error as? HTTP.Status)?.code == 429 || consecutiveErrors >= 3 { break }
                    }
                }
                guard current == generation else { return }
                let remaining = pending.count - completed
                preparation = remaining == 0 ? (!archive.contains(where:{ query.includes($0.indexedDate) }) ? "Aggiorna prima l’archivio." : "Testi dell’anno salvati per la lettura offline.") :
                    "\(remaining) testi ancora da salvare." + (failures > 0 ? " Verifica il Wi-Fi o riprova più tardi." : "")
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
    @State private var personal = true
    @EnvironmentObject private var session: AccountSession
    var body: some View {
        let student = session.student
        let filtered = personal && student != nil
        let included = sync.student == student ? sync.included : []
        let archive = filtered ? saved.filter { included.contains($0.source) } : saved
        let matches = matchingBulletins(archive,search:search)
        let pages = max(1,(matches.count + 19)/20)
        let current = min(page,pages)
        ScrollViewReader { reader in
            List {
                if let student {
                    Picker("Destinatari",selection:$personal) {
                        Text("Tutte").tag(false)
                        Text(student.filterTitle).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top:4,leading:0,bottom:4,trailing:0))
                }
                VStack(alignment:.leading,spacing:6) {
                    if filtered, let student {
                        Label(student.label,systemImage:"person.2.fill").font(.headline).foregroundStyle(FRBStyle.blue)
                        Text("Solo destinatari riconosciuti. In Tutte trovi anche gli avvisi da verificare.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if sync.indexing { ProgressView("Controllo dell’archivio…").font(.caption) }
                    }
                    if !saved.isEmpty {
                        Label(search.isEmpty && !filtered ? "\(saved.count) circolari in archivio" : (matches.count == 1 ? "1 risultato" : "\(matches.count) risultati"),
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
                            Button("Interrompi download testi",role:.cancel) { sync.stopPreparing(pause:true) }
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
                if matches.isEmpty && !saved.isEmpty && !(filtered && sync.indexing) {
                    ContentUnavailableView("Nessuna circolare trovata",systemImage:"doc.text.magnifyingglass",
                                           description:Text(filtered ? "Controlla classe, indirizzo e sede nel profilo o passa a Tutte." : "Prova il numero esatto o una parola del titolo."))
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
            .onChange(of:personal) { _,_ in page = 1 }
            .onChange(of:student) { _,_ in page = 1; personal = true }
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
private struct AudienceLabel: View {
    @EnvironmentObject private var session: AccountSession
    let row: SavedBulletin

    var body: some View {
        if let student = session.student, let item = row.value {
            let audience = student.audience(of:item)
            if audience != .unspecified {
                Label(student.label(for:audience),systemImage:audience == .included ? "person.2.fill" : "person.2")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(audience == .included ? FRBStyle.success : Color.secondary)
            }
        }
    }
}

struct BulletinRow: View {
    let row: SavedBulletin
    static func publication(_ raw: String) -> String { SchoolDay.publication(raw) }
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Label(Self.publication(row.indexedDate),systemImage:"calendar")
                .font(.caption.weight(.medium)).foregroundStyle(FRBStyle.blue)
            Text(row.indexedTitle).font(.headline).foregroundStyle(FRBStyle.heading).lineLimit(3)
            AudienceLabel(row:row)
            if !row.brief.isEmpty {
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
                                if !row.brief.isEmpty {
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
                        ClassMessageView(item:item, pdfs:savedPDFs(item), style:$style, draft:$draft)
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
                    AudienceLabel(row:row)
                    if !row.brief.isEmpty {
                        DisclosureGroup("Sintesi",isExpanded:$expanded) {
                            Text(row.brief).textSelection(.enabled).padding(.top,10)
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
                        Text("Solo i dettagli pratici. Controlla date e allegati.").font(.caption)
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
            if row.brief.isEmpty { summarize(item) } else { expanded.toggle() }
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
            CircularSync.shared.recheck(full)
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

    private func savedPDFs(_ item: Bulletin) -> [Data] {
        files.filter { $0.source == item.id && $0.ext.lowercased() == "pdf" }.map(\.contents)
    }

    private func summarize(_ item:Bulletin) {
        error = ""
        analysis = Task {
            defer { analysis = nil }
            do {
                let reply = try await CircularBrief.prepare(item,pdfs:savedPDFs(item))
                try Task.checkCancellation()
                guard row.modelContext != nil, row.value == item else { return }
                row.brief = reply
                try db.save()
                expanded = true
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

private struct ClassMessageView: View {
    let item: Bulletin
    let pdfs: [Data]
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
                } footer: { Text("Uso la circolare e i PDF salvati. Verifica orari, quote e scadenze prima di condividere.") }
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
                let reply = try await CircularBrief.prepare(item,pdfs:pdfs,tone:tone)
                try Task.checkCancellation()
                draft = reply
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}
