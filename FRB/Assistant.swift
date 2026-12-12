import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ActionDraft: Decodable, Identifiable {
    var id: String { title + when }
    let kind: String, title: String, when: String, notes: String
}

struct AssistantView: View {
    let bulletin: Bulletin?
    init(bulletin: Bulletin? = nil) { self.bulletin = bulletin }
    private var activeBulletin: Bulletin? {
        if let source = lines.first?.bulletinSource { return circulars.first { $0.source == source }?.value ?? bulletin }
        return lines.isEmpty ? bulletin : nil
    }
    @Environment(\.modelContext) private var db
    @EnvironmentObject private var agenda: Agenda
    @Query(sort: \ChatLine.date) private var history: [ChatLine]
    @Query(sort: [SortDescriptor(\SavedBulletin.indexedDate, order: .reverse), SortDescriptor(\SavedBulletin.indexedTitle, order: .reverse)]) private var circulars: [SavedBulletin]
    @Query(sort: \Assignment.due) private var tasks: [Assignment]
    @Query(sort: \Lesson.start) private var lessons: [Lesson]
    @Query private var books: [CollectionBook]
    @Query private var files: [SchoolFile]
    @AppStorage("stefyLocalContext") private var includeContext = false
    @AppStorage("retain") private var retention = 0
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
    @State private var propose = false
    @State private var action: ActionDraft?
    @State private var work: Task<Void, Never>?
    @State private var editing: ChatLine?
    @State private var revised = ""
    @State private var pendingQuestion = ""
    private var allLines: [ChatLine] { retention == 0 ? transient : history }
    private var lines: [ChatLine] { allLines.filter { ($0.conversationID ?? "precedente") == conversation } }
    private var busy: Bool { work != nil }
    private var suggestion: String { bulletin == nil ? "Cosa dice l’ultima circolare?" : "Spiegami questa circolare in modo semplice." }

    var body: some View {
        ScrollViewReader { reader in
            messages
                .onChange(of: pendingQuestion) { _, value in if !value.isEmpty { reader.scrollTo("currentReply", anchor: .bottom) } }
                .onChange(of: lines.last?.date) { _, _ in if let last = lines.last { reader.scrollTo(last.persistentModelID, anchor: .bottom) } }
        }.safeAreaInset(edge: .bottom) { composer }
        .navigationTitle("FRB AI")
        .toolbar {
            NavigationLink { PrivacySettings() } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Preferenze FRB AI")
            Button("Cronologia", systemImage: "clock") { showingHistory = true }.disabled(busy)
            Button("Nuova chat", systemImage: "square.and.pencil") { switchChat(UUID().uuidString) }.disabled(busy)
        }.sheet(isPresented: $showingHistory) {
            NavigationStack {
                List {
                    let starts = allLines.filter { $0.role == "user" }
                    let ids = starts.reversed().map { $0.conversationID ?? "precedente" }
                    ForEach(ids.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { id in
                        Button(starts.first { ($0.conversationID ?? "precedente") == id }?.text ?? "Conversazione") {
                            switchChat(id); showingHistory = false
                        }.swipeActions { Button("Elimina", role: .destructive) { erase(id) } }
                    }
                }.navigationTitle("Conversazioni")
            }
        }.sheet(item: $editing) { line in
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
        }.sheet(item: $action) { draft in
            if let date = ISO8601DateFormatter().date(from: draft.when) {
                NavigationStack { NativeEditor(kind: draft.kind == "evento" ? .event : .reminder, title: draft.title, date: date, notes: draft.notes) }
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
            let since = Date.now.addingTimeInterval(-Double(retention)*86400)
            history.filter { retention == 0 || $0.date < since }.forEach { db.delete($0) }
        }.onReceive(NotificationCenter.default.publisher(for: .stefyMemoryErased)) { _ in
            work?.cancel(); transient = []; switchChat(UUID().uuidString)
        }.onDisappear { work?.cancel() }
        .onChange(of: webAllowed) { _, allowed in if !allowed && searching { work?.cancel() } }
        .onAppear { model.refresh() }
    }

    private var modelPercent: Int {
        guard ModelFiles.bytes > 0 else { return 0 }
        return min(100, max(0, Int((Double(model.received) / Double(ModelFiles.bytes)) * 100)))
    }

    private var messages: some View {
        List {
            Section {
                NavigationLink { LocalModelSettings() } label: {
                    if model.ready && !model.busy {
                        Label("Qwen 2.5 · pronto sul dispositivo", systemImage: "checkmark.circle.fill")
                    } else if model.downloading {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Download Qwen 2.5 · \(modelPercent)%", systemImage: "arrow.down.circle")
                            if model.received > 0 {
                                ProgressView(value: Double(model.received), total: Double(ModelFiles.bytes))
                            }
                        }
                    } else if model.verifying {
                        Label(model.status.isEmpty ? "Verifica modello in corso…" : model.status, systemImage: "checkmark.shield")
                    } else {
                        Label(model.hasPartial ? "Riprendi download Qwen 2.5 · \(modelPercent)%" : "Scarica Qwen 2.5 · 1,12 GB", systemImage: "arrow.down.circle")
                    }
                }
                if !model.ready && !model.error.isEmpty {
                    Label(model.error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if lines.isEmpty && bulletin == nil { Toggle("Consulta i dati scolastici", isOn: $includeContext) }
                if let bulletin = activeBulletin { Text(bulletin.title).font(.subheadline) }
                if let first = attached.first { Button("Rimuovi allegato · " + first.title) { attached = [] }.disabled(busy) }
            }
            if lines.isEmpty {
                Section("Chiedi a Stefano Reale") {
                    ForEach([suggestion, bulletin == nil ? "Quali sono le prossime scadenze?" : "Cosa devo fare e entro quando?"], id: \.self) { q in
                        Button(q) { input = q }
                    }
                }
            }
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 5) {
                    Text(line.role == "user" ? "Tu" : "Stefano Reale · FRB AI").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(line.text).textSelection(.enabled)
                    if let urls = line.sourceLinks {
                        ForEach(urls, id: \.self) { raw in
                            if let url = URL(string: raw), url.scheme == "https" {
                                Link("Apri fonte · " + (url.host ?? raw), destination: url)
                            }
                        }
                    }
                }.id(line.persistentModelID).contextMenu {
                    Button("Copia") { UIPasteboard.general.string = line.text }
                    Button("Modifica") { revised = line.text; editing = line }.disabled(busy)
                }
            }
            if lines.last?.role == "model" { Button("Rigenera risposta") { send(regenerate: true) }.disabled(busy || !model.ready) }
            if offerWeb && webAllowed && !busy {
                Button("Integra la risposta con una ricerca web…") { retryWeb = true; webQuery = String((lines.last { $0.role == "user" }?.text ?? "").prefix(180)); webSheet = true }
            }
            if busy {
                if !pendingQuestion.isEmpty { Text(pendingQuestion) }
                ProgressView(loadingAttachment ? "Lettura del documento" : searching ? "Ricerca sul web" : "Stefano sta scrivendo")
                Text(partial).textSelection(.enabled).id("currentReply")
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.secondary) }
        }
    }

    private var composer: some View {
        VStack {
            if !model.ready && !model.busy {
                Text("Scarica prima Qwen 2.5 qui sopra per chattare con Stefano.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Menu {
                    Button("Allega PDF o testo") { importing = true }
                    if webAllowed { Button("Cerca sul web…") { retryWeb = false; webQuery = String(input.prefix(180)); webSheet = true }.disabled(input.isEmpty || !model.ready) }
                    Toggle("Prepara evento o promemoria", isOn: $propose)
                } label: { Image(systemName: "plus.circle") }.disabled(busy).accessibilityLabel("Opzioni del messaggio")
                TextField("Scrivi a Stefano", text: $input, axis: .vertical).lineLimit(1...4)
                if busy { Button("Interrompi", systemImage: "stop.circle.fill") { work?.cancel() }.labelStyle(.iconOnly) }
                else { Button("Invia", systemImage: "arrow.up.circle.fill") { send() }.labelStyle(.iconOnly)
                    .disabled(!model.ready || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
            if propose { Text("Proposta per l’agenda").font(.caption) }
        }.padding().background(.regularMaterial)
    }

    private func switchChat(_ id: String) {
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
        let date = ISO8601DateFormatter()
        date.timeZone = SchoolTime.calendar.timeZone
        let q = query.lowercased()
        let bulletin = activeBulletin
        let selected = bulletin.map { [$0] } ?? (includeContext ? circulars.compactMap(\.value) : [])
        for (i, item) in selected.enumerated() {
            let priority = bulletin != nil ? 10 : i == 0 && q.contains("ultim") ? 8 : 0
            let content = item.body.isEmpty ? "Testo integrale non salvato. Descrizione disponibile: " + item.description : item.body
            pool += SchoolRetrieval.sections(title: item.title, text: item.published + "\n" + content, url: item.url, priority: priority)
        }
        for file in files where includeContext || file.source == bulletin?.id {
            let linked = bulletin != nil && file.source == bulletin?.id
            guard !Task.isCancelled else { return [] }
            pool += await SchoolRetrieval.searchDocument(name: file.name, ext: file.ext, data: file.contents, url: file.source.isEmpty ? nil : URL(string: file.source), priority: linked ? 9 : 0, query: query)
        }
        if includeContext {
            await agenda.reload()
            let tomorrow = SchoolTime.calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
            let day = SchoolTime.calendar.component(.weekday, from: tomorrow)
            for lesson in lessons where (1...7).contains(lesson.day) {
                pool.append(SchoolPassage(title: "Orario · " + SchoolTime.weekdays[lesson.day-1], body: "\(lesson.subject) \(SchoolTime.clock(lesson.start))–\(SchoolTime.clock(lesson.end)) \(lesson.room)", priority: q.contains("domani") && day == lesson.day ? 5 : 0))
            }
            for task in tasks where !task.done && task.due >= SchoolTime.calendar.startOfDay(for: .now) {
                pool.append(SchoolPassage(title: "Scadenze · " + task.title, body: "\(date.string(from: task.due)) \(task.subject) \(task.notes)"))
            }
            for book in books where !book.closed {
                pool.append(SchoolPassage(title: "Raccolta di classe · " + book.title, body: book.notes + " Scadenza: " + (book.due.map(date.string(from:)) ?? "non indicata")))
            }
            for event in agenda.events {
                pool.append(SchoolPassage(title: "Calendario · " + (event.title ?? ""), body: date.string(from: event.startDate),
                                          priority: q.contains("domani") && SchoolTime.calendar.isDate(event.startDate, inSameDayAs: tomorrow) ? 6 : 0))
            }
            for reminder in agenda.reminders {
                pool.append(SchoolPassage(title: "Promemoria · " + (reminder.title ?? ""), body: reminder.dueDateComponents?.date.map(date.string(from:)) ?? "Senza data"))
            }
        }
        return SchoolRetrieval.select(pool, query: query)
    }

    private func send(regenerate: Bool = false, search: String? = nil) {
        guard !busy, model.ready else { return }
        let prior = lines
        let previous = regenerate ? Array(prior.dropLast(2)) : prior
        let question = regenerate ? prior.last(where: { $0.role == "user" })?.text ?? "" : input
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let memory = retention > 0 ? Vault.read("stefy-ai-profile") ?? "" : ""
        input = ""; problem = ""; partial = ""; offerWeb = false
        let activeID = conversation
        pendingQuestion = regenerate ? "" : question
        work = Task { @MainActor in
            defer { work = nil; partial = ""; pendingQuestion = ""; searching = false }
            do {
                var sources = await passages(for: question + " " + String(memory.prefix(240)) + " " + String(previous.last(where: { $0.role == "user" })?.text.prefix(160) ?? ""))
                if let search, webAllowed {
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
                let recentMessages = previous.suffix(6).map { "\($0.role): \($0.text.prefix(300))" }.joined(separator: "\n")
                let clock = ISO8601DateFormatter()
                clock.timeZone = SchoolTime.calendar.timeZone
                var prompt = "Ora a Roma: \(clock.string(from: .now)). Preferenze: \(memory.prefix(500))\nRicordi autorizzati:\n\(recalled)\nConversazione:\n\(recentMessages)\nFonti:\n\(context)\nDomanda:\n\(question)"
                if propose { prompt += "\nRestituisci solo JSON con kind (evento o promemoria), title, when (ISO 8601 con offset), notes. Se mancano dati restituisci {\"question\":\"domanda\"}." }
                var answer = try await FRBAI.generate(prompt) { partial = $0 }
                try Task.checkCancellation()
                if propose {
                    let data = Data(answer.utf8)
                    if let clarification = (try? JSONDecoder().decode([String:String].self, from: data))?["question"] { answer = clarification }
                    else {
                        let draft = try JSONDecoder().decode(ActionDraft.self, from: data)
                        guard ["evento","promemoria"].contains(draft.kind), !draft.title.isEmpty,
                              ISO8601DateFormatter().date(from: draft.when) != nil else { throw FRBError("Proposta incompleta. Specifica giorno e ora.") }
                        action = draft; answer = "Proposta: \(draft.title) · \(draft.when)"
                    }
                }
                var seen = Set<String>()
                let citations = sources.map(\.citation).filter { seen.insert($0).inserted }
                if !citations.isEmpty { answer += "\n\nFonti consultate\n" + citations.joined(separator: "\n") }
                let links = Array(Set(sources.compactMap { $0.link?.absoluteString })).sorted()
                if regenerate, let last = prior.last { last.text = answer; last.sourceLinks = links }
                else { append("user", question); append("model", answer, links: links) }
                offerWeb = search == nil && (sources.isEmpty || answer.localizedCaseInsensitiveContains("non è indicat") || answer.localizedCaseInsensitiveContains("non ho informazioni"))
            } catch {
                problem = Task.isCancelled ? "Generazione interrotta." : error.localizedDescription
                if !regenerate && activeID == conversation && input.isEmpty { input = question }
            }
        }
    }
}
