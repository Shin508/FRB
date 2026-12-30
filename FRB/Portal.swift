import SwiftUI
import FirebaseFirestore

// Nested in appConfig/settings. No scripts, arbitrary routes or downloaded views.
struct PortalOptions: Decodable {
    let name, welcome, banner, website, contacts, links, holidays, calendar: String
    let minimum, latest, updateText, updateURL, heading, message, restricted, year: String
    let registration, teacher, representative, news, support, readOnly: Bool
    let urgent: Bool?
    let start, end: Int64

    static func inWindow(_ milliseconds: Int64, start: Int64, end: Int64) -> Bool {
        milliseconds >= start && (end == 0 || milliseconds < end)
    }

    static func safeLink(_ value: String) -> URL? {
        guard let link = URL(string: value), link.scheme?.lowercased() == "https",
              link.host != nil, link.user == nil, link.password == nil else { return nil }
        return link
    }

    func allows(_ role: SchoolRole) -> Bool {
        registration && (role == .student || (role == .teacher && teacher) ||
            (role == .representative && representative))
    }
}

struct PortalMessage: Identifiable {
    let id, title, body, category, priority, url: String
    let pinned: Bool
    let end: Int64

    init?(_ snapshot: DocumentSnapshot) {
        guard let data = snapshot.data(), let title = data["title"] as? String,
              let text = data["body"] as? String, data["status"] as? String == "published" else { return nil }
        id = snapshot.documentID
        self.title = title
        body = text
        category = data["category"] as? String ?? ""
        priority = data["priority"] as? String ?? ""
        url = data["url"] as? String ?? ""
        pinned = data["pinned"] as? Bool == true
        end = data["end"] as? Int64 ?? 0
    }

    var rank: Int { (priority == "Urgente" ? 2 : 0) + (pinned ? 1 : 0) }
}

extension SchoolStore {
    static func portalMail(for user: SchoolUser, urgentOnly: Bool) async throws -> [PortalMessage] {
        let db = Firestore.firestore()
        var audiences = ["all", "uid:" + user.id, user.role.rawValue]
        if user.authorized == true || user.role == .representative || user.role == .teacher {
            audiences += [user.site, user.track].filter { !$0.isEmpty }
            if user.role == .teacher {
                let parts = user.groups.map { $0.components(separatedBy: "|") }.filter { $0.count == 3 }
                audiences += Set(parts.flatMap { [$0[0], $0[2]] }).subtracting(audiences).sorted()
            }
            audiences += user.groups
        }
        let now = Int64(Date.now.timeIntervalSince1970 * 1000)
        var messages: [PortalMessage] = []
        for offset in stride(from: 0, to: audiences.count, by: 30) {
            let keys = Array(audiences.dropFirst(offset).prefix(30))
            var request = db.collection("dispatch").whereField("status", isEqualTo: "published")
                .whereField("audience", in: keys)
                .whereField("start", isLessThanOrEqualTo: now).order(by: "start", descending: true)
            if urgentOnly { request = request.whereField("priority", isEqualTo: "Urgente") }
            let entries = try await request.limit(to: urgentOnly ? 5 : 50).getDocuments(source: .server)
            for entry in entries.documents {
                try Task.checkCancellation()
                let end = entry.data()["end"] as? Int64 ?? 0
                guard end == 0 || end > now else { continue }
                // A concurrent edit can remove the recipient or expire a message.
                do {
                    let doc = try await db.collection("bulletins").document(entry.documentID).getDocument(source: .server)
                    if let message = PortalMessage(doc), !urgentOnly || message.priority == "Urgente" {
                        messages.append(message)
                        if urgentOnly { return messages }
                    }
                } catch where (error as NSError).code == 7 { continue }
            }
        }
        return messages.sorted { $0.rank > $1.rank }
    }
}

private struct PortalMessageRow: View {
    let message: PortalMessage
    var body: some View {
        TimelineView(.everyMinute) { clock in
            if message.end == 0 || Int64(clock.date.timeIntervalSince1970 * 1000) < message.end {
                VStack(alignment: .leading, spacing: 8) {
                    Label(message.category + " · " + message.priority,
                          systemImage: message.pinned ? "pin.fill" : "megaphone.fill")
                        .font(.caption.bold()).foregroundStyle(FRBStyle.blue)
                    Text(message.title).font(.headline)
                    Text(message.body)
                    if let url = PortalOptions.safeLink(message.url) {
                        Link("Apri collegamento · " + (url.host ?? ""), destination: url)
                    }
                }
            }
        }
    }
}

struct PortalHome: View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var urgent: PortalMessage?
    @Environment(\.scenePhase) private var phase
    var body: some View {
        if let options = account.status?.portal {
            if account.status?.readOnly == true {
                ServiceBanner(symbol: "lock", title: options.heading,
                              detail: [options.message, options.restricted].joined(separator: " "))
            }
            if !options.banner.isEmpty || !options.welcome.isEmpty {
                ServiceBanner(symbol: "building.columns", title: options.name,
                              detail: [options.welcome, options.banner].filter { !$0.isEmpty }.joined(separator: "\n"))
            }
            if options.news && options.urgent == true && !account.offline {
                Group {
                    if let urgent {
                        PortalMessageRow(message: urgent).padding(16).modifier(HomeSurface())
                    } else { Color.clear.frame(height: 0).accessibilityHidden(true) }
                }.task(id: (account.status?.revision ?? "") + (phase == .active ? "active" : "")) {
                    urgent = nil
                    guard phase == .active, let user = account.user else { return }
                    let list = try? await SchoolStore.portalMail(for: user, urgentOnly: true)
                    guard !Task.isCancelled, account.user == user else { return }
                    urgent = list?.first
                }
            }
        }
    }
}

struct PortalLinks: View {
    @ObservedObject private var account = CloudAccount.shared
    var body: some View {
        if let options = account.status?.portal {
            if options.news && !account.offline {
                NavigationLink { PortalInbox() } label: { SettingsLabel("Comunicazioni FRB", "megaphone") }
            }
            NavigationLink { PortalInformation(options: options) } label: {
                SettingsLabel(options.name, "building.columns")
            }
            if !account.offline {
                NavigationLink { PortalSupport() } label: { SettingsLabel("Segnalazioni e assistenza", "lifepreserver") }
            }
        }
    }
}

private struct PortalInformation: View {
    let options: PortalOptions
    var body: some View {
        List {
            Section("Istituto") {
                if !options.contacts.isEmpty { Text(options.contacts) }
                ForEach(Array(([options.website] + options.links.components(separatedBy: "\n")).enumerated()),
                        id: \.offset) { entry in
                    if let url = PortalOptions.safeLink(entry.element) {
                        Link(url.absoluteString, destination: url)
                    }
                }
            }
            Section("Calendario " + options.year) {
                if !options.holidays.isEmpty { Text(options.holidays) }
                if !options.calendar.isEmpty { Text(options.calendar) }
            }
            Section("Versione dell’app") {
                let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                Text("Installata · " + current)
                if !options.minimum.isEmpty { Text("Minima consigliata · " + options.minimum) }
                if !options.latest.isEmpty { Text("Disponibile · " + options.latest) }
                if !options.updateText.isEmpty { Text(options.updateText) }
                if let url = PortalOptions.safeLink(options.updateURL) {
                    Link("Aggiornamento · " + (url.host ?? ""), destination: url)
                }
            }
        }.frbNavigation(options.name)
    }
}

private struct PortalInbox: View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var items: [PortalMessage] = []
    @State private var status = "Caricamento…"
    var body: some View {
        List {
            if !status.isEmpty { Text(status) }
            ForEach(items) { PortalMessageRow(message: $0) }
        }.frbNavigation("Comunicazioni FRB")
        .task(id: account.status?.revision) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        items = []
        guard let user = account.user, account.status?.portal?.news == true else { return }
        do {
            let next = try await SchoolStore.portalMail(for: user, urgentOnly: false)
            guard !Task.isCancelled, account.user == user else { return }
            items = next
            status = items.isEmpty ? "Nessuna comunicazione recente." : ""
        } catch { status = "Impossibile aggiornare. Trascina per riprovare." }
    }
}

private struct SupportEntry: Identifiable {
    let id, topic, text, state: String
    let date: Date
    init(_ doc: QueryDocumentSnapshot) {
        let data = doc.data()
        id = doc.documentID
        topic = data["topic"] as? String ?? ""
        text = data["body"] as? String ?? ""
        state = data["status"] as? String ?? ""
        date = (data["created"] as? Timestamp)?.dateValue() ?? .distantPast
    }
}

private struct PortalSupport: View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var requests: [SupportEntry] = []
    @State private var responses: [String: [SupportEntry]] = [:]
    @State private var topic = "Bug"
    @State private var text = ""
    @State private var error = ""
    private let topics = ["Bug","Accesso","Circolari","Dati personali","Classe","Suggerimento","Assistenza","Cancellazione"]

    var body: some View {
        List {
            if !error.isEmpty { Text(error) }
            if account.status?.portal?.support == true && account.status?.readOnly != true && !account.offline {
                Section("Nuova segnalazione") {
                    Picker("Argomento", selection: $topic) {
                        ForEach(topics, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Descrivi il problema", text: $text, axis: .vertical)
                    Text("Invii il messaggio al proprietario FRB con il tuo identificativo. Ometti password, dati sensibili o di altre persone. Una richiesta di cancellazione non elimina l’account.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Invia segnalazione") {
                        guard let user = account.user else { return }
                        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        let category = topic
                        account.run {
                            let id = UUID().uuidString
                            let now = FieldValue.serverTimestamp()
                            try await Firestore.firestore().collection("tickets").document(id).setData([
                                "uid":user.id, "topic":category, "body":message, "priority":"Ordinaria",
                                "status":"Nuova", "created":now, "updated":now, "revision":id
                            ])
                            guard account.user?.id == user.id else { return }
                            text = ""
                            await load()
                        }
                    }.schoolAction().disabled(account.busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 2000)
                }
            }
            Section("Le mie segnalazioni") {
                ForEach(requests) { item in
                    DisclosureGroup(item.topic + " · " + item.state) {
                        Text(item.date, format: .dateTime)
                        Text(item.text)
                        ForEach(responses[item.id] ?? []) { reply in
                            Text(reply.date, format: .dateTime).font(.caption)
                            Text(reply.state).bold()
                            if !reply.text.isEmpty { Text(reply.text) }
                        }
                    }
                }
            }
        }.frbNavigation("Assistenza")
        .task(id: account.status?.revision) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let uid = account.user?.id else { return }
        do {
            let db = Firestore.firestore()
            let mine = try await db.collection("tickets").whereField("uid", isEqualTo: uid)
                .order(by: "created", descending: true).limit(to: 50).getDocuments(source: .server)
            let replies = try await db.collection("replies").whereField("uid", isEqualTo: uid)
                .order(by: "created", descending: true).limit(to: 100).getDocuments(source: .server)
            guard !Task.isCancelled, uid == account.user?.id else { return }
            requests = mine.documents.map(SupportEntry.init)
            responses = Dictionary(grouping: replies.documents, by: { $0.data()["ticket"] as? String ?? "" })
                .mapValues { $0.map(SupportEntry.init) }
            error = ""
        } catch { self.error = "Impossibile aggiornare le segnalazioni. Riprova." }
    }
}
