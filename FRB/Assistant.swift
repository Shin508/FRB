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
            return .reply("Ciao! Posso cercare una circolare, controllare le scadenze o preparare una raccolta di classe.")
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
    let intent: SchoolIntent?
    init(_ text: String) {
        keys = SchoolRetrieval.terms(text)
        intent = CircularSearch.scheduleIntent(ItalianText.fold(text)) ?? SchoolIntent.predict(text)
    }
    var circulars: Bool {
        intent?.concernsSchedule == true || intent == .circulars ||
        !keys.isDisjoint(with:["circolare","circ","chiusura","sospensione","avviso","avvisi","uscita","ingresso","sciopero"])
    }
    var files: Bool { intent == .documents || !keys.isDisjoint(with:["pdf","file","documento","documenti","allegato","allegati"]) }
    var lessons: Bool { intent == .lessons || !keys.isDisjoint(with:["orario","lezione","materie","aula","professore"]) }
    var tasks: Bool { intent == .tasks || !keys.isDisjoint(with:["compito","attivita","verifica","scadenze","interrogazione","consegna"]) }
    var books: Bool { intent == .collections || !keys.isDisjoint(with:["raccolta","quote","scadenze"]) }
    var relevant: Bool { circulars || files || lessons || tasks || books || calendar }
    var calendar: Bool { intent == .agenda || !keys.isDisjoint(with:["agenda","calendario","evento","appuntamento","appuntamenti","promemoria","impegni"]) }
}

private struct ChatSource: View {
    @Query private var rows: [SavedBulletin]

    init(_ source: String) {
        _rows = Query(SavedBulletin.matchingSource(source))
    }

    var body: some View {
        if let row = rows.first {
            NavigationLink {
                ScrollView {
                    if let item = row.value {
                        VStack(alignment:.leading,spacing:16) {
                            Text(BulletinRow.publication(item.published)).font(.subheadline).foregroundStyle(.secondary)
                            Text(verbatim:item.title).font(.title2.bold())
                            Text(verbatim:item.body.isEmpty ? item.description : item.body).lineSpacing(5)
                            if item.body.isEmpty { Text("Apri la scheda Circolari per scaricare il testo.").foregroundStyle(.secondary) }
                        }.frame(maxWidth:720,alignment:.leading).padding()
                    }
                }.navigationTitle("Circolare salvata").navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("Apri in FRB · " + row.indexedTitle,systemImage:"doc.text").lineLimit(2)
            }.font(.subheadline).accessibilityIdentifier("chatCircularSource")
        }
    }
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
    @Environment(\.tourStep) private var tour
    let bulletin: Bulletin?
    init(bulletin: Bulletin? = nil) { self.bulletin = bulletin }
    private var activeBulletin: Bulletin? {
        guard let first = lines.first else { return bulletin }
        guard let source = first.bulletinSource else { return nil }
        return (try? SavedBulletin.lookup(source,in:db))?.value ?? (bulletin?.id == source ? bulletin : nil)
    }
    @Environment(\.modelContext) private var db
    @EnvironmentObject private var agenda: Agenda
    @EnvironmentObject private var session: AccountSession
    @Query(sort: \ChatLine.date) private var history: [ChatLine]
    @Query(sort: \Assignment.due) private var tasks: [Assignment]
    @Query(sort: \Lesson.start) private var lessons: [Lesson]
    @Query private var books: [CollectionBook]
    @Query private var files: [SchoolFile]
    @AppStorage("stefyLocalContext") private var includeContext = false
    @AppStorage("retain") private var retention = 0
    @AppStorage("aiEnabled") private var aiEnabled = false
    @AppStorage("stefyRecall") private var recall = false
    @State private var conversation = UUID().uuidString
    @State private var input = ""
    @State private var problem = ""
    @State private var transient: [ChatLine] = []
    @State private var attached: [SchoolPassage] = []
    @State private var showingHistory = false
    @State private var importing = false
    @State private var loadingAttachment = false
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
            .background(FRBStyle.canvas)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer.tourTarget(.assistant) }
            .frbNavigation("Francesco Redi")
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
            guard tour == nil else { return }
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
        .onChange(of: includeContext) { _, _ in work?.cancel() }
        .onChange(of: session.student) { _, _ in work?.cancel() }
        .onChange(of: aiEnabled) { _, enabled in if !enabled { work?.cancel(); attached = [] } }
        .onChange(of: phase) { _, value in if value == .background { work?.cancel() } }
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
                        ProgressView(loadingAttachment ? "Lettura del documento" : "Cerco in FRB…")
                            .progressViewStyle(.circular).frame(maxWidth: .infinity)
                    }
                    if !problem.isEmpty {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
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
            Notebook(symbol: "sparkles", size: 78)
            Text("Come posso aiutarti?").font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
            if !aiEnabled { AIChoice() }
            else {
                Label("Sul dispositivo · Senza scaricare modelli",systemImage:"lock.shield")
                    .font(.subheadline.weight(.medium)).foregroundStyle(FRBStyle.success)
                Text("Leggo i testi già salvati. Verifica le fonti e gli eventuali aggiornamenti in Circolari.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if bulletin == nil {
                Toggle("Consulta i dati scolastici", isOn: $includeContext).disabled(!aiEnabled).font(.subheadline).tint(FRBStyle.blue)
                if includeContext && aiEnabled {
                    if let student = session.student {
                        Label("Circolari · " + student.label,systemImage:"person.2")
                            .font(.footnote).foregroundStyle(FRBStyle.heading)
                    } else {
                        Text("Per attivare il filtro delle circolari, chiedi all’amministratore di completare il profilo scolastico.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            let target = includeContext && aiEnabled ? session.student?.filterTitle.lowercased() : nil
            let recipients = "Quali circolari riguardano " + (target ?? "la mia classe") + "?"
            let prompts = bulletin != nil ? [suggestion, "Cosa devo fare ed entro quando?"] :
                includeContext && aiEnabled ? ["Domani a che ora usciamo?", recipients, suggestion, "Quali sono le prossime scadenze?"] :
                ["Ricordami domani alle 8 di portare il modulo", "Aggiungi un compito di matematica"]
            if bulletin == nil {
                Button("Crea una raccolta di classe",systemImage:"person.2.fill") {
                    input = "Crea una raccolta di classe"
                    send()
                }.schoolAction(.secondary)
            }
            ForEach(prompts, id: \.self) { prompt in
                Button {
                    input = prompt
                    composing = true
                } label: {
                    HStack {
                        Text(prompt).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.subheadline.bold()).foregroundStyle(FRBStyle.blue)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(FRBStyle.heading)
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
                    .modifier(HomeSurface()).contentShape(Rectangle())
                }.buttonStyle(SchoolPressStyle())
            }
            let chats = ChatSummary.recent(allLines)
            if bulletin == nil && !chats.isEmpty {
                HStack {
                    Text("Chat recenti").font(.headline)
                    Spacer()
                    Button("Tutte") { showingHistory = true }.schoolAction(.compact, expanded: false)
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
            .foregroundStyle(.white).background(DeskStyle.iris, in: RoundedRectangle(cornerRadius: 20))
            .padding(.leading, 40).frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func message(_ line: ChatLine, latest: Bool) -> some View {
        Group {
            if line.role == "user" { bubble(line.text) }
            else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: line.text).lineSpacing(4).textSelection(.enabled)
                    if line.role.hasPrefix("book:"), let book = books.first(where:{ "book:" + $0.alertID == line.role }) {
                        NavigationLink("Apri raccolta") { BookDetail(book:book) }.schoolAction(.compact, expanded: false)
                    } else if line.role.hasPrefix("task:"), let task = tasks.first(where:{ "task:" + $0.alertID == line.role }) {
                        NavigationLink("Apri attività") { EditTask(item:task) }.schoolAction(.compact, expanded: false)
                    }
                    ForEach(line.sourceLinks ?? [], id: \.self) { raw in
                        ChatSource(raw)
                    }
                    HStack(spacing: 0) {
                        Button("Copia", systemImage: "doc.on.doc") { copyLocally(line.text) }
                            .frame(width: 44, height: 44)
                        if latest && line.role == "model" {
                            Button("Rigenera risposta", systemImage: "arrow.clockwise") { send(regenerate: true) }
                                .disabled(busy || !aiEnabled).frame(width: 44, height: 44)
                        }
                    }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            Button("Copia") { copyLocally(line.text) }
            Button("Modifica") { revised = line.text; editing = line }.disabled(busy)
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let first = attached.first {
                Button("Rimuovi allegato · " + first.title, systemImage: "xmark.circle") { attached = [] }
                    .font(.footnote).lineLimit(1).disabled(busy)
            }
            HStack(alignment: .bottom, spacing: 4) {
                Menu {
                    Button("Allega PDF o testo", systemImage: "paperclip") { importing = true }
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
            .padding(5).background(FRBStyle.surface, in: RoundedRectangle(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(FRBStyle.line).allowsHitTesting(false) }
        }.frame(maxWidth:720).tint(FRBStyle.blue).padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial)
    }

    private func switchChat(_ id: String) {
        following = true; composing = false
        conversation = id; input = ""; problem = ""; attached = []
    }
    private func copyLocally(_ text: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier:text]],options:[.localOnly:true,.expirationDate:Date.now.addingTimeInterval(300)])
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
    private func answer(_ question: String, previous: [ChatLine]) async throws -> SchoolAnswer {
        let q = ItalianText.fold(question)
        let preference = retention > 0 ? ItalianText.fold(Vault.read("stefy-ai-profile") ?? "") : ""
        let limit = preference.contains("breve") ? 1 : preference.contains("dettagliat") ? 5 : 3
        if !attached.isEmpty {
            return try await SchoolAssistant.documentAnswer(attached,query:question,limit:limit)
        }
        let pinned = activeBulletin
        if pinned == nil && !includeContext {
            return SchoolAnswer(text:"Per consultare l’archivio abilita «Consulta i dati scolastici» nel menu +. Puoi anche aprire una sola circolare e scegliere «Chiedi a Francesco Redi».")
        }
        if q.contains("ti ho chiesto") || q.contains("mie domande") {
            guard recall && retention > 0 && pinned == nil else {
                return SchoolAnswer(text:"La ricerca nelle domande passate è disattivata. Puoi gestirla in Privacy e assistente.")
            }
            let earlier = allLines.reversed().filter { ($0.conversationID ?? "precedente") != conversation && $0.role == "user" }
            let saved = earlier.prefix(limit).map { String($0.text.prefix(350)) }
            return SchoolAnswer(text:saved.isEmpty ? "Nessuna domanda precedente salvata." : "Dalle tue altre chat\n" + saved.joined(separator:"\n"))
        }

        let followOn = ItalianText.matches(q,#"^\s*e\s+(?:oggi|domani|dopodomani|ieri|lunedi|martedi|mercoledi|giovedi|venerdi|sabato|domenica|il |[0-9])"#)
        var lookup = question
        if followOn, let earlier = previous.first(where:{ $0.role == "user" }) {
            switch CircularSearch(earlier.text).intent {
            case .earlyExit: lookup += " uscita anticipata"
            case .lateStart: lookup += " ingresso posticipato"
            case .closure: lookup += " chiusura scuola"
            case .change: lookup += " variazione orario"
            default: break
            }
        }
        let scope = SchoolScope(lookup)
        let followUp = ItalianText.matches(q,#"\b(?:fonte|fonti|riferimento|riferimenti|che numero|qual e il numero|quale circolare|a che ora|entro quando|cosa devo fare|quali classi|riassumi|spiegamela)\b"#)
        let priorSource = previous.last?.sourceLinks?.first
        let profileClass = includeContext ? session.schoolClass : ""
        let site = includeContext ? session.site : nil
        #if DEBUG
        let reference = FRBApp.circularTestDate ?? Date.now
        #else
        let reference = Date.now
        #endif
        let search = CircularSearch(lookup,now:reference,pinned:pinned != nil,schoolClass:profileClass,site:site)
        var selected = pinned
        if selected == nil, followUp, search.number == nil, search.day == nil, let priorSource,
           search.topic.isSubset(of:["ora","entro","scadenze","classi","spiegamela","a","ha","aveva"]),
           !scope.files, let row = try SavedBulletin.lookup(priorSource,in:db) {
            selected = row.value
        }
        if scope.files, selected == nil, let number = search.number {
            let matching = try db.fetch(SavedBulletin.archive()).filter {
                search.includes($0.indexedDate) && CircularSearch.reference($0.indexedTitle) == number
            }
            guard matching.count == 1, let item = matching.first?.value else {
                return SchoolAnswer(text:"Non ho trovato una sola circolare con questo numero. Aprila da Circolari e seleziona «Chiedi a Francesco Redi».")
            }
            selected = item
        }
        if scope.files && (selected != nil || !scope.circulars) {
            var pool = [SchoolPassage]()
            for file in files where selected == nil || file.source == selected?.id {
                try Task.checkCancellation()
                guard Documents.canAnalyze(file.ext) else { continue }
                let result = await SchoolRetrieval.searchDocument(name:file.name,ext:file.ext,data:file.contents,
                    url:nil,priority:selected == nil ? 0 : 5,query:question)
                if !result.isEmpty { pool = SchoolRetrieval.select(pool + result,query:question) }
            }
            var result = try await SchoolAssistant.documentAnswer(pool,query:question,limit:limit)
            if let selected { result.sources = [selected.id] }
            return result
        }
        if let selected {
            let query = CircularSearch(question,now:reference,pinned:true,schoolClass:profileClass,site:site)
            return try await query.answer(records:[try JSONEncoder().encode(selected)],limit:limit)
        }
        if scope.circulars || search.number != nil || search.asksForClass || !scope.relevant {
            let rows = try db.fetch(SavedBulletin.archive())
            var records = [Data]()
            var sources = Set<String>()
            for (i,row) in rows.enumerated() {
                if i.isMultiple(of:128) { try Task.checkCancellation(); await Task.yield() }
                if search.includes(row.indexedDate) {
                    records.append(row.data)
                    sources.insert(row.source)
                }
            }
            var attachments = [String:String]()
            var regularEnd: Int?
            if let day = search.day, search.intent != nil, search.number == nil {
                let weekday = SchoolTime.calendar.component(.weekday,from:day.date)
                if search.student == StudentClass(profileClass,site:site) {
                    regularEnd = lessons.filter { $0.day == weekday }.map(\.end).max()
                }
                for file in files where sources.contains(file.source) && file.ext.lowercased() == "pdf" {
                    try Task.checkCancellation()
                    guard let text = try? await Documents.pdfText(file.contents), text.count <= 120_000 else { continue }
                    attachments[file.source,default:""] += "\n" + text
                }
            }
            return try await search.answer(records:records,limit:limit,regularEnd:regularEnd,attachments:attachments)
        }

        if search.invalidDate { return SchoolAnswer(text:"Indica un solo giorno valido per la ricerca.") }
        let calendar = SchoolTime.calendar
        let day = search.day?.date
        func matches(_ date: Date) -> Bool { day.map { calendar.isDate(date,inSameDayAs:$0) } ?? true }
        func stamp(_ date: Date) -> String {
            let minutes = calendar.component(.hour,from:date) * 60 + calendar.component(.minute,from:date)
            return SchoolDay(date:date).label + " · " + SchoolTime.clock(minutes)
        }
        var groups = [String]()
        if scope.lessons {
            let chosen = day ?? .now
            let weekday = calendar.component(.weekday,from:chosen)
            let timetable = lessons.filter { $0.day == weekday }.map {
                "\(SchoolTime.clock($0.start))–\(SchoolTime.clock($0.end)) · \($0.subject)" + ($0.room.isEmpty ? "" : " · " + $0.room)
            }
            groups.append("Orario settimanale · " + SchoolDay(date:chosen).label + "\n" +
                          (timetable.isEmpty ? "Nessuna lezione registrata. Questo non conferma una chiusura." : timetable.joined(separator:"\n")))
        }
        if scope.tasks {
            let pending = tasks.filter { !$0.done && matches($0.due) }
            let entries = pending.prefix(12).map { $0.kind + " · " + $0.title + " · " + $0.subject + "\n" + stamp($0.due) }
            groups.append("Attività aperte · \(pending.count)\n" + entries.joined(separator:"\n"))
        }
        if scope.books {
            let active = books.filter { !$0.isFinished && ($0.due.map(matches) ?? (day == nil)) }
            let entries = active.prefix(12).map { book -> String in
                var details = [book.title]
                if book.tracksPayment { details.append("Raccolti " + collectionMoney(book.collected)) }
                if book.tracksForm { details.append("\(book.receivedForms) moduli ricevuti") }
                if let due = book.due { details.append(stamp(due)) }
                return details.joined(separator:" · ")
            }
            groups.append("Raccolte aperte · \(active.count)\n" + entries.joined(separator:"\n"))
        }
        if scope.calendar {
            // Solo la copia già presente in Agenda. Nessuna richiesta di accesso o sincronizzazione dalla chat.
            var entries = [String]()
            if agenda.connected(.event) && !scope.keys.contains("promemoria") {
                for event in agenda.events where matches(event.startDate) {
                    entries.append((event.title ?? "Evento") + " · " + stamp(event.startDate))
                }
            }
            if agenda.connected(.reminder) && !scope.keys.contains("evento") {
                for reminder in agenda.reminders {
                    let date = SchoolTime.reminderDate(reminder.dueDateComponents)
                    if date.map(matches) ?? (day == nil) {
                        entries.append((reminder.title ?? "Promemoria") + " · " + (date.map(stamp) ?? "Senza data"))
                    }
                }
            }
            groups.append("Agenda in FRB\n" + (entries.isEmpty ? "Nessun elemento visibile per la richiesta." : entries.prefix(12).joined(separator:"\n")))
        }
        return SchoolAnswer(text:groups.joined(separator:"\n\n"))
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

    private func send(regenerate: Bool = false) {
        guard !busy else { return }
        if !regenerate, let command = LocalRequest.parse(input) {
            problem = ""; composing = false; following = true
            localQuestion = input
            if case let .reply(answer) = command { recordLocal("local",answer) }
            else { local = command }
            return
        }
        guard aiEnabled else {
            problem = "Attiva l’IA dalle preferenze per consultare i testi. I comandi per l’agenda e la classe restano disponibili."
            return
        }
        let prior = lines
        let question = regenerate ? prior.last(where: { $0.role == "user" })?.text ?? "" : input
        guard !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        guard question.count <= 2000 else { problem = "Scrivi una domanda di massimo 2.000 caratteri."; return }
        let activeID = conversation
        let access = includeContext
        composing = false; following = true
        if !regenerate { input = ""; pendingQuestion = question }
        problem = ""
        work = Task { @MainActor in
            defer { work = nil; pendingQuestion = "" }
            do {
                try Task.checkCancellation()
                let result = try await answer(question,previous:Array(prior.dropLast(regenerate ? 2 : 0).suffix(2)))
                try Task.checkCancellation()
                guard aiEnabled, access == includeContext, activeID == conversation else { return }
                if regenerate {
                    guard let last = lines.last, last.role == "model", last === prior.last else { return }
                    last.text = result.text
                    last.sourceLinks = result.sources
                } else {
                    append("user",question)
                    append("model",result.text,links:result.sources)
                }
            } catch {
                guard activeID == conversation else { return }
                problem = Task.isCancelled ? "Ricerca interrotta." : error.localizedDescription
                if !regenerate && input.isEmpty { input = question }
            }
        }
    }
}
