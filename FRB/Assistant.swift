import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct AgendaDraft: Equatable {
    let kind: NativeKind
    let title: String
    let date: Date

    static func parse(_ text: String, now: Date) -> Self? {
        let pattern = #"^(?:(?:ciao|per favore|mi|puoi|potresti|vorrei|voglio)[ ,]+)*(?:ricordami\b|ricordarmi\b|(?:crea(?:mi|re|rmi)?|crei|fai|fammi|fare|farmi|aggiungi(?:mi)?|aggiungere|inserisci|imposta(?:mi|re|rmi)?|metti(?:mi)?|programma|fissa|nuovo)?\s*(?:(?:un|il|nuovo)\s+)*(?:promemoria|evento|appuntamento)\b)"#
        guard let start = text.range(of:pattern,options:[.regularExpression,.caseInsensitive]) else { return nil }
        let prefix = text[start].lowercased()
        let kind: NativeKind = prefix.hasSuffix("evento") || prefix.hasSuffix("appuntamento") ? .event : .reminder
        var title = String(text[start.upperBound...])
        let calendar = SchoolTime.calendar
        var day = now
        var explicitDay = false
        if let match = title.range(of:#"\b(?:per\s+)?(dopodomani|domani|oggi)\b"#,options:[.regularExpression,.caseInsensitive]) {
            let value = title[match].lowercased()
            let offset = value.contains("dopodomani") ? 2 : value.contains("domani") ? 1 : 0
            day = calendar.date(byAdding:.day,value:offset,to:now) ?? now
            explicitDay = true
            title.removeSubrange(match)
        }
        var date = explicitDay ? calendar.date(bySettingHour:9,minute:0,second:0,of:day) ?? day : now.addingTimeInterval(3600)
        if let match = title.range(of:#"\b(?:alle|all’|all'|ore)\s*(?:[01]?\d|2[0-3])(?:[:.][0-5]\d)?\b(?![:.]\d)"#,options:[.regularExpression,.caseInsensitive]) {
            let numbers = title[match].split(whereSeparator:{ !$0.isNumber }).compactMap { Int($0) }
            if let hour = numbers.first, let time = calendar.date(bySettingHour:hour,minute:numbers.dropFirst().first ?? 0,second:0,of:day) {
                date = time
                if !explicitDay && time <= now { date = calendar.date(byAdding:.day,value:1,to:time) ?? time }
                title.removeSubrange(match)
            }
        }
        let cleaned = title.replacingOccurrences(of:#"^[\s,:-]*(?:(?:per|di|che)\s+)?"#,with:"",options:[.regularExpression,.caseInsensitive])
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
        return Self(kind:kind,title:cleaned,date:date)
    }
}

struct ChatSummary: Identifiable {
    let id: String
    let title: String
    let date: Date

    // Input is sorted by date. A follow-up moves its chat back to the top.
    static func recent(_ lines: [ChatLine], matching query: String = "") -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = Dictionary(grouping: lines) { $0.conversationID ?? "precedente" }
        return groups.compactMap { id, messages -> Self? in
            guard let first = messages.first(where: { $0.role == "user" }),
                  let last = messages.last,
                  term.isEmpty || messages.contains(where: { $0.text.localizedCaseInsensitiveContains(term) })
            else { return nil }
            return Self(id: id, title: String(first.text.prefix(100)), date: last.date)
        }.sorted { $0.date > $1.date }
    }
}

enum LocalRequest: Equatable, Identifiable {
    case reply(String)
    case collection(String, CollectionKind, Int)
    case assignment(String)
    case agenda(AgendaDraft)
    var id: String { String(describing: self) }

    static func parse(_ raw: String, now: Date = .now) -> Self? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let q = text.lowercased()
        switch q {
        case "ciao", "ciao redi", "buongiorno", "buonasera", "hey", "ehi", "salve":
            return .reply("Ciao! Posso creare una raccolta di classe o aggiungere un’attività. Cosa ti serve?")
        case "grazie", "grazie mille", "ti ringrazio": return .reply("Di niente!")
        case "ok", "va bene", "perfetto": return .reply("Va bene!")
        case "come stai": return .reply("Tutto bene, grazie! Come posso aiutarti?")
        default: break
        }
        if let draft = AgendaDraft.parse(text,now:now) { return .agenda(draft) }
        let command = #"^(?:(?:ciao|per favore|mi|puoi|potresti|vorrei|voglio)[ ,]+)*(?:crea(?:mi|re|rmi)?|crei|fai|fammi|fare|farmi|aggiungi(?:mi)?|aggiungere|inserisci|apri(?:mi)?|avvia|prepara(?:mi)?|nuova)\s+(?:tu\s+(?:stess[oa]\s+)?)?(?:(?:una|un|la|il|nuova|nuovo)[ ’']+)*(raccolta|colletta|attività|attivita|compito)\b"#
        guard let range = text.range(of: command, options: [.regularExpression,.caseInsensitive]) else { return nil }
        let prefix = text[range].lowercased()
        var name = String(text[range.upperBound...])
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:" :–-«»\"“”"))
        if !prefix.hasSuffix("raccolta") && !prefix.hasSuffix("colletta") {
            return .assignment(name.trimmingCharacters(in: edges))
        }
        let amount = #"(?:\b(?:da|di)\s+)?(\d{1,6}(?:[,.]\d{1,2})?)\s*(?:€|euro\b)(?:\s+(?:a testa|ciascuno|a persona))?"#
        var cents = 0
        if let match = name.range(of: amount,options:[.regularExpression,.caseInsensitive]) {
            let part = String(name[match])
            if let digits = part.range(of:#"\d+(?:[,.]\d+)?"#,options:.regularExpression),
               let price = Double(part[digits].replacingOccurrences(of:",",with:".")), price <= 100000 {
                cents = Int((price * 100).rounded())
                name.removeSubrange(match)
            }
        }
        let forms = q.contains("autorizzaz") || q.contains("modul") || q.contains("firme")
        let payment = cents > 0 || q.contains("quot") || q.contains("soldi") || q.contains("pagament")
        let kind: CollectionKind = forms ? (payment ? .both : .form) : .payment
        name = name.replacingOccurrences(of: #"^(?:\s*(?:di classe|per la classe|chiamata|dal nome|intitolata|per la|per il|per|di|delle|quote|e autorizzazioni|autorizzazioni|moduli|firme)\b)+"#,
                                         with:"",options:[.regularExpression,.caseInsensitive]).trimmingCharacters(in:edges)
        return .collection(name.isEmpty ? "Raccolta di classe" : name, kind, cents)
    }
}

struct SchoolScope {
    let keys: Set<String>
    init(_ text: String) { keys = SchoolRetrieval.terms(text) }
    var circulars: Bool { !keys.isDisjoint(with:["circolare","chiusura","sospensione","avviso","avvisi"]) }
    var files: Bool { !keys.isDisjoint(with:["pdf","file","documento","documenti","allegato","allegati"]) }
    var lessons: Bool { !keys.isDisjoint(with:["orario","lezione","materie","aula","professore"]) }
    var tasks: Bool { !keys.isDisjoint(with:["compiti","compito","attivita","verifica","verifiche","scadenze","interrogazione","consegna"]) }
    var books: Bool { !keys.isDisjoint(with:["raccolta","raccolte","quote","scadenze"]) }
    var relevant: Bool { circulars || files || lessons || tasks || books || calendar }
    var calendar: Bool { !keys.isDisjoint(with:["agenda","calendario","evento","appuntamento","appuntamenti","promemoria","impegni"]) }
}

private struct ChatBulletinTitle: View {
    @Query private var rows: [SavedBulletin]
    let fallback: String?

    init(source: String, fallback: String?) {
        _rows = Query(SavedBulletin.matchingSource(source))
        self.fallback = fallback
    }

    var body: some View {
        if let title = rows.first?.indexedTitle ?? fallback {
            Label(title, systemImage:"doc.text").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct AssistantView: View {
    let bulletin: Bulletin?
    init(bulletin: Bulletin? = nil) { self.bulletin = bulletin }
    private var activeBulletin: Bulletin? {
        guard let first = lines.first else { return bulletin }
        guard let source = first.bulletinSource else { return nil }
        return (try? SavedBulletin.lookup(source,in:db))?.value ?? (bulletin?.id == source ? bulletin : nil)
    }
    @Environment(\.modelContext) private var db
    @EnvironmentObject private var agenda: Agenda
    @Query(sort: \ChatLine.date) private var history: [ChatLine]
    @Query(sort: \Assignment.due) private var tasks: [Assignment]
    @Query(sort: \Lesson.start) private var lessons: [Lesson]
    @Query private var books: [CollectionBook]
    @Query private var files: [SchoolFile]
    @AppStorage("stefyLocalContext") private var includeContext = false
    @AppStorage("retain") private var retention = 0
    @AppStorage("aiEnabled") private var aiEnabled = false
    @AppStorage("stefyRecall") private var recall = false
    @AppStorage("stefyWeb") private var webAllowed = false
    @ObservedObject private var model = ModelDownload.shared
    @State private var conversation = UUID().uuidString
    @State private var input = ""
    @State private var problem = ""
    @State private var partial = ""
    @State private var webQuery = ""
    @State private var transient: [ChatLine] = []
    @State private var attached: [SchoolPassage] = []
    @State private var showingHistory = false
    @State private var importing = false
    @State private var loadingAttachment = false
    @State private var webSheet = false
    @State private var searching = false
    @State private var offerWeb = false
    @State private var retryWeb = false
    @State private var local: LocalRequest?
    @State private var localQuestion = ""
    @Environment(\.scenePhase) private var phase
    @State private var work: Task<Void, Never>?
    @State private var editing: ChatLine?
    @State private var revised = ""
    @State private var pendingQuestion = ""
    private var allLines: [ChatLine] {
        guard retention > 0 else { return transient }
        let cutoff = Date.now.addingTimeInterval(-Double(retention) * 86400)
        return history.filter { $0.date >= cutoff }
    }
    private var lines: [ChatLine] { allLines.filter { ($0.conversationID ?? "precedente") == conversation } }
    private var busy: Bool { work != nil }
    private var suggestion: String { bulletin == nil ? "Cosa dice l’ultima circolare?" : "Spiegami questa circolare in modo semplice." }

    @State private var historySearch = ""
    @State private var following = true
    @FocusState private var composing: Bool

    var body: some View {
        transcript
            .safeAreaInset(edge: .bottom, spacing: 0) { composer.tourTarget(.assistant) }
            .navigationTitle("Francesco Redi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cronologia", systemImage: "clock.arrow.circlepath") { showingHistory = true }
                        .disabled(busy)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { PrivacySettings() } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Preferenze IA")
                    Button("Nuova chat", systemImage: "square.and.pencil") {
                        switchChat(UUID().uuidString)
                        composing = true
                    }.disabled(busy)
                }
            }
            .sheet(isPresented: $showingHistory, onDismiss: { historySearch = "" }) {
                NavigationStack {
                    let results = ChatSummary.recent(allLines, matching: historySearch)
                    List(results) { chat in
                        chatButton(chat)
                            .swipeActions { Button("Elimina", role: .destructive) { erase(chat.id) } }
                    }
                    .overlay {
                        if results.isEmpty {
                            if historySearch.isEmpty {
                                ContentUnavailableView("Nessuna chat", systemImage: "bubble.left.and.bubble.right",
                                                       description: Text("Qui troverai le conversazioni su questo dispositivo."))
                            } else { ContentUnavailableView.search(text: historySearch) }
                        }
                    }
                    .searchable(text: $historySearch, prompt: "Cerca nei messaggi")
                    .navigationTitle("Cronologia")
                    .toolbar { Button("Fine") { showingHistory = false } }
                }
            }
        .sheet(item: $editing) { line in
            NavigationStack { Form { TextEditor(text: $revised); Button("Salva") { line.text = revised; editing = nil } }.navigationTitle("Modifica messaggio") }
        }.sheet(isPresented: $webSheet) {
            NavigationStack {
                Form {
                    Text("Solo le parole che confermi qui verranno inviate a Bing. Puoi modificare la ricerca prima di confermare. Allegati e cronologia restano sul dispositivo.")
                    TextField("Parole da cercare", text: $webQuery)
                    Button("Cerca e rispondi") { webSheet = false; send(regenerate: retryWeb, search: webQuery) }
                        .disabled(!webAllowed || webQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.navigationTitle("Ricerca web")
            }
        }.sheet(item: $local) { command in
            NavigationStack {
                switch command {
                case let .collection(name, kind, cents):
                    NewBook(source: activeBulletin?.id ?? "", name:name, kind:kind, cents:cents) { book in
                        recordLocal("book:" + book.alertID, "Ho creato la raccolta «\(book.title)».")
                    }
                case let .assignment(title):
                    NewTask(source: activeBulletin?.id ?? "", title:title) { task in
                        recordLocal("task:" + task.alertID, "Ho aggiunto «\(task.title)» alle attività.")
                    }
                case let .agenda(draft):
                    NativeEditor(kind:draft.kind,title:draft.title,date:draft.date,notes:"", onCreated: { title in
                        recordLocal("local", "\(draft.kind.rawValue) salvato in Apple \(draft.kind == .event ? "Calendario" : "Promemoria") · \(title)")
                    })
                case .reply: EmptyView()
                }
            }
        }.fileImporter(isPresented: $importing, allowedContentTypes: [.pdf,.plainText,.commaSeparatedText]) { result in
            let id = conversation
            work = Task {
                defer { work = nil; loadingAttachment = false }
                loadingAttachment = true
                do {
                    let pages = try await SchoolRetrieval.importFile(result.get())
                    try Task.checkCancellation()
                    if conversation == id { attached = pages; problem = "" }
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }.task(id: retention) {
            do { try LocalData.pruneChats(db, days: retention) }
            catch { problem = error.localizedDescription }
        }.onReceive(NotificationCenter.default.publisher(for: .stefyMemoryErased)) { _ in
            work?.cancel(); transient = []; switchChat(UUID().uuidString)
        }.onDisappear { work?.cancel() }
        .onChange(of: retention) { before, after in
            guard before == 0 || after == 0 else { return }
            work?.cancel()
            transient.removeAll()
            switchChat(UUID().uuidString)
        }
        .onChange(of: includeContext) { _, enabled in if !enabled { work?.cancel() } }
        .onChange(of: aiEnabled) { _, enabled in if !enabled { work?.cancel() } }
        .onChange(of: webAllowed) { _, allowed in if !allowed && searching { work?.cancel() } }
        .onChange(of: phase) { _, value in if value == .background { work?.cancel() } }
        .onAppear { model.refresh() }
    }

    private var modelPercent: Int {
        guard ModelFiles.bytes > 0 else { return 0 }
        return min(100, max(0, Int((Double(model.received) / Double(ModelFiles.bytes)) * 100)))
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            let current = lines
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if current.isEmpty && pendingQuestion.isEmpty { welcome }
                    if let source = current.first?.bulletinSource {
                        ChatBulletinTitle(source:source, fallback:bulletin?.id == source ? bulletin?.title : nil)
                    } else if current.isEmpty, let bulletin {
                        Label(bulletin.title, systemImage: "doc.text").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(current) { line in message(line, latest: line === current.last) }
                    if busy {
                        if !pendingQuestion.isEmpty { bubble(pendingQuestion) }
                        if partial.isEmpty {
                            ProgressView(loadingAttachment ? "Lettura del documento" : searching ? "Ricerca sul web" : "Sto preparando la risposta…")
                                .progressViewStyle(.circular).frame(maxWidth: .infinity)
                        } else {
                            Text(verbatim: partial).lineSpacing(4)
                        }
                    }
                    if offerWeb && webAllowed && !busy {
                        Button("Integra con una ricerca web", systemImage: "globe") {
                            retryWeb = true
                            webQuery = String((lines.last { $0.role == "user" }?.text ?? "").prefix(180))
                            webSheet = true
                        }
                    }
                    if !problem.isEmpty {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                        if problem.contains("riattiva Qwen") {
                            NavigationLink("Apri modello locale") { LocalModelSettings() }
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 18).padding(.top, 16)
                .frame(maxWidth: 720)
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in following = false })
            .overlay(alignment: .bottom) {
                if !following && (!current.isEmpty || busy) {
                    Button("Vai in fondo", systemImage: "arrow.down") {
                        following = true
                        reader.scrollTo("end", anchor: .bottom)
                    }.labelStyle(.iconOnly).frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }
            }
            .onChange(of: pendingQuestion) { _, value in
                if !value.isEmpty { following = true; reader.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: partial) { _, _ in
                if following { reader.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: current.last?.date) { _, date in
                if following && date != nil { reader.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func chatButton(_ chat: ChatSummary) -> some View {
        Button {
            switchChat(chat.id)
            showingHistory = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left").foregroundStyle(.secondary)
                Text(chat.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(chat.date, style: .relative).font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(.indigo.gradient)
                .padding(16).background(.indigo.opacity(0.1), in: Circle()).accessibilityHidden(true)
            Text("Come posso aiutarti?").font(.title2.bold())
            if !aiEnabled { AIChoice() }
            else { Text("Assistente IA locale. Verifica le risposte prima di usarle.").font(.caption) }
            NavigationLink { LocalModelSettings() } label: {
                if model.ready {
                    Label("Qwen 2.5 · Sul dispositivo", systemImage: "checkmark.circle.fill")
                } else if model.downloading {
                    Label("Download Qwen 2.5 · \(modelPercent)%", systemImage: "arrow.down.circle")
                } else if model.verifying {
                    Label("Verifica del modello…", systemImage: "checkmark.shield")
                } else {
                    Label(model.hasPartial ? "Riprendi download · \(modelPercent)%" : "Scarica Qwen 2.5 · 1,12 GB", systemImage: "arrow.down.circle")
                }
            }.font(.subheadline).tint(.indigo)
            if !model.ready && !model.error.isEmpty { Text(model.error).font(.footnote).foregroundStyle(.red) }
            if bulletin == nil {
                Toggle("Consulta i dati scolastici", isOn: $includeContext).disabled(!aiEnabled).font(.subheadline).tint(.indigo)
            }
            let prompts = bulletin != nil ? [suggestion, "Cosa devo fare ed entro quando?"] :
                includeContext ? [suggestion, "Quali sono le prossime scadenze?"] :
                model.ready && aiEnabled ? ["Aiutami a preparare un’interrogazione", "Fammi un quiz di cultura generale"] :
                ["Ricordami domani alle 8 di portare il modulo", "Aggiungi un compito di matematica"]
            if bulletin == nil {
                Button("Crea una raccolta di classe",systemImage:"person.2.fill") {
                    input = "Crea una raccolta di classe"
                    send()
                }.buttonStyle(.bordered).tint(.teal)
            }
            ForEach(prompts, id: \.self) { prompt in
                Button {
                    input = prompt
                    composing = true
                } label: {
                    HStack {
                        Text(prompt).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").foregroundStyle(.indigo)
                    }.font(.subheadline).padding(14).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
            let chats = ChatSummary.recent(allLines)
            if bulletin == nil && !chats.isEmpty {
                HStack {
                    Text("Chat recenti").font(.headline)
                    Spacer()
                    Button("Tutte") { showingHistory = true }.font(.subheadline)
                }.padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(chats.prefix(3)) { chat in
                        chatButton(chat)
                        Divider()
                    }
                }
            }
            NavigationLink { PrivacySettings() } label: {
                Label(retention == 0 ? "Solo per questa sessione" : "Chat su questo dispositivo per \(retention) giorni", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).disabled(busy)
    }

    private func bubble(_ text: String) -> some View {
        Text(verbatim: text).padding(.horizontal, 15).padding(.vertical, 11)
            .background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
            .padding(.leading, 40).frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func message(_ line: ChatLine, latest: Bool) -> some View {
        Group {
            if line.role == "user" { bubble(line.text) }
            else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: line.text).lineSpacing(4).textSelection(.enabled)
                    if line.role.hasPrefix("book:"), let book = books.first(where:{ "book:" + $0.alertID == line.role }) {
                        NavigationLink("Apri raccolta") { BookDetail(book:book) }.buttonStyle(.bordered)
                    } else if line.role.hasPrefix("task:"), let task = tasks.first(where:{ "task:" + $0.alertID == line.role }) {
                        NavigationLink("Apri attività") { EditTask(item:task) }.buttonStyle(.bordered)
                    }
                    ForEach(line.sourceLinks ?? [], id: \.self) { raw in
                        if let url = URL(string: raw), url.scheme == "https" {
                            Link("Apri fonte · " + (url.host ?? raw), destination: url).font(.subheadline)
                        }
                    }
                    HStack(spacing: 0) {
                        Button("Copia", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
                            .frame(width: 44, height: 44)
                        ShareLink(item: line.text).frame(width: 44, height: 44)
                        if latest && line.role == "model" {
                            Button("Rigenera risposta", systemImage: "arrow.clockwise") { send(regenerate: true) }
                                .disabled(busy || !model.ready).frame(width: 44, height: 44)
                        }
                    }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            Button("Copia") { UIPasteboard.general.string = line.text }
            Button("Modifica") { revised = line.text; editing = line }.disabled(busy)
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !model.ready && !lines.isEmpty {
                NavigationLink("Configura il modello locale") { LocalModelSettings() }.font(.footnote)
            }
            if let first = attached.first {
                Button("Rimuovi allegato · " + first.title, systemImage: "xmark.circle") { attached = [] }
                    .font(.footnote).lineLimit(1).disabled(busy)
            }
            HStack(alignment: .bottom, spacing: 4) {
                Menu {
                    Button("Allega PDF o testo", systemImage: "paperclip") { importing = true }
                    if aiEnabled && webAllowed {
                        Button("Cerca sul web…", systemImage: "globe") {
                            retryWeb = false
                            webQuery = String(input.prefix(180))
                            webSheet = true
                        }.disabled(input.isEmpty || !model.ready)
                    }
                    Toggle("Consulta i dati scolastici", isOn: $includeContext).disabled(!aiEnabled)
                    Button("Nuovo promemoria", systemImage:"checklist") { prepareAgenda(.reminder) }
                    Button("Nuovo evento", systemImage:"calendar") { prepareAgenda(.event) }
                } label: { Image(systemName: "plus").font(.title3).frame(width: 44, height: 44) }
                    .disabled(busy).accessibilityLabel("Opzioni del messaggio")
                TextField("Scrivi a Francesco Redi", text: $input, axis: .vertical)
                    .accessibilityIdentifier("chatInput")
                    .focused($composing).lineLimit(1...5).padding(.vertical, 11)
                Group {
                    if busy {
                        Button("Interrompi", systemImage: "stop.circle.fill") { work?.cancel() }
                    } else {
                        Button("Invia", systemImage: "arrow.up.circle.fill") { send() }
                            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.labelStyle(.iconOnly).font(.largeTitle).frame(width: 44, height: 44)
            }
            .padding(4).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26))
        }.frame(maxWidth:720).tint(.indigo).padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial)
    }

    private func switchChat(_ id: String) {
        following = true; composing = false
        offerWeb = false; conversation = id; input = ""; partial = ""; problem = ""; attached = []
    }
    private func erase(_ id: String) {
        transient.removeAll { $0.conversationID == id }
        history.filter { ($0.conversationID ?? "precedente") == id }.forEach { db.delete($0) }
        if conversation == id { switchChat(UUID().uuidString) }
    }
    private func append(_ role: String, _ text: String, links: [String] = []) {
        let line = ChatLine(role, text)
        line.sourceLinks = links
        line.bulletinSource = activeBulletin?.id
        line.conversationID = conversation
        if retention == 0 { transient.append(line) } else { db.insert(line) }
    }
    private func passages(for query: String) async -> [SchoolPassage] {
        var pool = attached
        let q = query.lowercased()
        let bulletin = activeBulletin
        let scope = SchoolScope(query)
        let useSchool = includeContext && bulletin == nil && attached.isEmpty
        guard bulletin != nil || !attached.isEmpty || (useSchool && scope.relevant) else { return [] }
        var selected = bulletin.map { [$0] } ?? []
        if useSchool && scope.circulars {
            let number = query.split(whereSeparator:{ !$0.isNumber }).first.map(String.init)
            let terms = scope.keys.subtracting(["circolare","ultima","ultime","numero","delle","sulla","nella","quella"])
            let recent = q.contains("ultim") || (terms.isEmpty && number == nil)
            let limit: Int? = recent && number == nil ? (q.contains("ultime") ? 3 : 1) : nil
            let circulars = (try? db.fetch(SavedBulletin.archive(limit:limit))) ?? []
            let rows = number.map { matchingBulletins(circulars, search:$0) } ?? circulars
            if recent {
                selected = rows.prefix(q.contains("ultime") ? 3 : 1).compactMap(\.value)
            } else {
                selected = rows.lazy.filter { number != nil || !terms.isDisjoint(with:SchoolRetrieval.terms($0.indexedTitle)) }
                    .prefix(4).compactMap(\.value)
            }
        }
        for (i, item) in selected.enumerated() {
            let priority = bulletin != nil ? 10 : i == 0 && q.contains("ultim") ? 8 : 0
            let content = item.body.isEmpty ? "Testo integrale non salvato. Descrizione disponibile: " + item.description : item.body
            pool += SchoolRetrieval.sections(title: item.title, text: item.published + "\n" + content, url: item.url, priority: priority)
        }
        for file in (scope.files ? files : []) where useSchool || file.source == bulletin?.id {
            let linked = bulletin != nil && file.source == bulletin?.id
            guard !Task.isCancelled else { return [] }
            pool += await SchoolRetrieval.searchDocument(name: file.name, ext: file.ext, data: file.contents, url: file.source.isEmpty ? nil : URL(string: file.source), priority: linked ? 9 : 0, query: query)
        }
        if useSchool {
            let date = ISO8601DateFormatter()
            date.timeZone = SchoolTime.calendar.timeZone
            if scope.calendar { await agenda.reload() }
            let tomorrow = SchoolTime.calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
            let day = SchoolTime.calendar.component(.weekday, from: tomorrow)
            for lesson in (scope.lessons ? lessons : []) where (1...7).contains(lesson.day) {
                pool.append(SchoolPassage(title: "Orario lezioni · " + SchoolTime.weekdays[lesson.day-1], body: "\(lesson.subject) \(SchoolTime.clock(lesson.start))–\(SchoolTime.clock(lesson.end)) \(lesson.room)", priority: q.contains("domani") && day == lesson.day ? 5 : 0))
            }
            for task in (scope.tasks ? tasks : []) where !task.done && task.due >= SchoolTime.calendar.startOfDay(for: .now) {
                pool.append(SchoolPassage(title: "Scadenze · Attività · " + task.kind + " · " + task.title, body: "\(date.string(from: task.due)) \(task.subject) \(task.notes)"))
            }
            for book in (scope.books ? books : []) where !book.closed {
                pool.append(SchoolPassage(title: "Raccolta di classe · " + book.title, body: book.kind.rawValue + " " + book.notes + " Scadenza: " + (book.due.map(date.string(from:)) ?? "non indicata")))
            }
            for event in (scope.calendar ? agenda.events : []) {
                pool.append(SchoolPassage(title: "Calendario · " + (event.title ?? ""), body: date.string(from: event.startDate),
                                          priority: q.contains("domani") && SchoolTime.calendar.isDate(event.startDate, inSameDayAs: tomorrow) ? 6 : 0))
            }
            for reminder in (scope.calendar ? agenda.reminders : []) {
                pool.append(SchoolPassage(title: "Promemoria · " + (reminder.title ?? ""), body: SchoolTime.reminderDate(reminder.dueDateComponents).map(date.string(from:)) ?? "Senza data"))
            }
        }
        return SchoolRetrieval.select(pool, query: query)
    }

    private func prepareAgenda(_ kind: NativeKind) {
        let command = "Crea " + (kind == .event ? "un evento" : "un promemoria")
        let requested = AgendaDraft.parse(input,now:.now)
        if requested?.kind != kind { input = command + " " + input }
        send()
    }

    private func recordLocal(_ role: String, _ response: String) {
        append("user",localQuestion)
        append(role,response)
        input = ""
        localQuestion = ""
    }

    private func send(regenerate: Bool = false, search: String? = nil) {
        guard !busy else { return }
        if !regenerate, search == nil, let command = LocalRequest.parse(input) {
            problem = ""; offerWeb = false; composing = false; following = true
            localQuestion = input
            if case let .reply(answer) = command { recordLocal("local",answer) }
            else { local = command }
            return
        }
        guard aiEnabled else {
            problem = "Per le risposte generate attiva l’IA dalle preferenze. I comandi per l’agenda e la classe restano disponibili."
            return
        }
        guard model.ready else {
            problem = "Scarica Qwen per le risposte libere. Puoi già creare raccolte e attività."
            return
        }
        composing = false; following = true
        let prior = lines
        let previous = prior.dropLast(regenerate ? 2 : 0).suffix(4).map {
            (role: $0.role, text: String($0.text.prefix(300)))
        }
        let target = regenerate ? prior.last?.date : nil
        let question = regenerate ? prior.last(where: { $0.role == "user" })?.text ?? "" : input
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let memory = retention > 0 ? Vault.read("stefy-ai-profile") ?? "" : ""
        input = ""; problem = ""; partial = ""; offerWeb = false
        let activeID = conversation
        pendingQuestion = regenerate ? "" : question
        work = Task { @MainActor in
            defer { work = nil; partial = ""; pendingQuestion = ""; searching = false }
            do {
                let asksForSources = question.range(of: #"\b(fonti|fonte|link|riferimenti|citazioni)\b"#, options:[.regularExpression,.caseInsensitive]) != nil
                let lookup = asksForSources && !SchoolScope(question).relevant ? previous.last(where: { $0.role == "user" })?.text ?? question : question
                var sources = await passages(for: lookup)
                if let search, webAllowed, aiEnabled {
                    try Task.checkCancellation()
                    searching = true
                    sources += try await SchoolWebSearch.find(search)
                    searching = false
                }
                try Task.checkCancellation()
                let context = sources.enumerated().map { index, source in
                    "[\(index + 1)] \(source.online ? "Web" : "Locale") · \(source.title)\n\(source.body)"
                }.joined(separator: "\n")
                let older: [SchoolPassage]
                if retention > 0 && recall {
                    let cutoff = Date.now.addingTimeInterval(-Double(retention) * 86400)
                    let saved = history.reversed().filter { ($0.conversationID ?? "precedente") != conversation && $0.date >= cutoff && $0.role == "user" }
                    older = SchoolRetrieval.select(saved.map { SchoolPassage(title: "Messaggio precedente", body: String($0.text.prefix(350))) }, query: question)
                } else { older = [] }
                let recalled = older.prefix(2).map(\.body).joined(separator: "\n")
                let recentMessages = previous.map { "\($0.role): \($0.text)" }.joined(separator: "\n")
                let clock = ISO8601DateFormatter()
                clock.timeZone = SchoolTime.calendar.timeZone
                var prompt = ""
                if !context.isEmpty { prompt += "Ora a Roma: \(clock.string(from: .now))\n" }
                if !memory.isEmpty { prompt += "Preferenze: \(memory.prefix(500))\n" }
                if !recalled.isEmpty { prompt += "Ricordi autorizzati:\n\(recalled)\n" }
                if !recentMessages.isEmpty { prompt += "Conversazione:\n\(recentMessages)\n" }
                if !context.isEmpty { prompt += "Fonti:\n\(context)\n" }
                prompt += "Domanda:\n\(question)"
                var answer = try await FRBAI.generate(prompt) { chunk in
                    if !Task.isCancelled && activeID == conversation { partial = chunk }
                }
                try Task.checkCancellation()
                let wantsSources = search != nil || asksForSources
                let links = wantsSources ? Array(Set(sources.compactMap { $0.link?.absoluteString })).sorted() : []
                if wantsSources && !sources.isEmpty {
                    var seen = Set<String>()
                    answer += "\n\nFonti consultate\n" + sources.map(\.title).filter { seen.insert($0).inserted }.joined(separator:"\n")
                }
                guard activeID == conversation else { return }
                if regenerate {
                    guard let last = lines.last, last.role == "model", last.date == target else { return }
                    last.text = answer
                    last.sourceLinks = links
                }
                else { append("user", question); append("model", answer, links: links) }
                offerWeb = search == nil && (sources.isEmpty || answer.localizedCaseInsensitiveContains("non è indicat") || answer.localizedCaseInsensitiveContains("non ho informazioni"))
            } catch {
                guard activeID == conversation else { return }
                problem = Task.isCancelled ? "Generazione interrotta." : error.localizedDescription
                if !regenerate && input.isEmpty { input = question }
            }
        }
    }
}
