import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UserNotifications
import BackgroundTasks
import WidgetKit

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
    @MainActor static func hasPrivateArchive(_ db: ModelContext) throws -> Bool {
        if !MailAccount.stored(in: .standard).isEmpty { return true }
        return try db.fetchCount(FetchDescriptor<Lesson>()) > 0
            || db.fetchCount(FetchDescriptor<Assignment>()) > 0
            || db.fetchCount(FetchDescriptor<SchoolFile>()) > 0
            || db.fetchCount(FetchDescriptor<CollectionBook>()) > 0
            || db.fetchCount(FetchDescriptor<ChatLine>()) > 0
    }

    @MainActor static func pruneChats(_ db: ModelContext, days: Int = UserDefaults.standard.integer(forKey: "retain"), now: Date = .now) throws {
        let duration = [7, 30].contains(days) ? days : 0
        let cutoff = now.addingTimeInterval(-Double(duration) * 86400)
        let expired = try db.fetch(FetchDescriptor<ChatLine>()).filter { duration == 0 || $0.date < cutoff }
        guard !expired.isEmpty else { return }
        for line in expired { db.delete(line) }
        try db.save()
    }

    @MainActor static func export(_ db:ModelContext, account: LocalAccount? = nil, includeDocuments: Bool = true) throws -> Data {
        try pruneChats(db)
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
        var files = [[String:Any]]()
        if includeDocuments {
            var bytes = 0
            for file in try db.fetch(FetchDescriptor<SchoolFile>()) {
                bytes += file.contents.count
                guard bytes <= 64 * 1024 * 1024 else {
                    throw FRBError("Oltre 64 MB di documenti. Esporta senza allegati e salva i file singolarmente da Documenti.")
                }
                files.append(["nome":file.name,"sha256":file.digest,"categoria":file.category,"fonte":file.source,
                              "estensione":file.ext,"base64":file.contents.base64EncodedString()])
            }
        }
        let chat = try db.fetch(FetchDescriptor<ChatLine>(sortBy:[SortDescriptor(\.date)])).map {
            ["data":date.string(from:$0.date),"ruolo":$0.role,"testo":$0.text,"conversazione":$0.conversationID ?? "precedente"]
        }
        var archive: [String:Any] = ["versione":3,"circolari":circulars,"lezioni":lessons,"attività":tasks,"raccolte":books,
                                     "documenti":files,"conversazione":chat]
        if let account {
            archive["profilo"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(account.details))
            archive["email"] = account.email
            archive["caselle"] = Gmail.shared.accounts.map(\.address)
            archive["istruzioniIA"] = Vault.read("stefy-ai-profile") ?? ""
        }
        return try JSONSerialization.data(withJSONObject:archive, options:[.sortedKeys])
    }
    @MainActor static func erase(_ db:ModelContext) throws {
        CircularSync.shared.invalidate()
        if db.hasChanges { try db.save() }
        try db.transaction {
            try db.delete(model:SavedBulletin.self)
            try db.delete(model:Lesson.self)
            try db.delete(model:Assignment.self)
            try db.delete(model:CollectionBook.self)
            try db.delete(model:Participant.self)
            try db.delete(model:SchoolFile.self)
            try db.delete(model:ChatLine.self)
        }
        WidgetData.defaults?.removeObject(forKey: "week")
        WidgetCenter.shared.reloadAllTimelines()
        try Vault.remove("stefy-ai-profile")
        NotificationCenter.default.post(name: .stefyMemoryErased, object: nil)
    }
}

extension AccountSession {
    @MainActor func deleteLocalData(_ db: ModelContext, agenda: Agenda, localOnly: Bool = false) async throws {
        guard case .active = state, let domain = Bundle.main.bundleIdentifier else { return }
        let prefs = UserDefaults.standard
        let gmail = Gmail.shared
        guard !gmail.changing else { throw FRBError("Attendi la conclusione dell’operazione Gmail.") }
        prefs.set(false, forKey: "gmailRemote")
        prefs.set(false, forKey: "circularRemote")
        if !FRBApp.testing {
            if !localOnly { await Server.updateSubscriptions() }
            if !localOnly && (prefs.string(forKey:"mailEndpoint") != nil || prefs.string(forKey:"pushEnrollment") != nil) {
                throw RemovalError.remotePending
            }
            UIApplication.shared.unregisterForRemoteNotifications()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: PushDelegate.refreshID)
        }
        // Keep the profile in place until the personal stores are cleared.
        try LocalData.erase(db)
        if !FRBApp.testing { try Vault.clearAppCredentials() }
        gmail.resetSessions()
        agenda.disconnectAll()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        let keys = Set(["push", "pushEnrollment", "pushServer", "pushStatus", "circularDeviceToken", "circularRemote",
                        "mailEndpoint", "mailDeviceToken", "mailAddress", "mailPushStatus", "gmailRemote", "gmailLocal",
                        "openMailbox", "openGmail", "openAssistant", "openCircular", "backend", "keySlots", "provider",
                        "ownedEvents", "hiddenEventCalendars", "stefyLocalContext", "stefyWeb", "stefyRecall", "retain",
                        "aiConsent", "aiEnabled", "aiServer", "studyAlerts", "studyError", "cards", "shareWeek", "advance",
                        "quietStart", "quietEnd", "muteLocalSchoolNotifications", "lastAttempt", "backgroundChecked",
                        "circolariBaseline", "archiveFrontier", "seed20261206", "autoCirculars"])
        let domainValues = prefs.persistentDomain(forName: domain) ?? [:]
        for key in domainValues.keys where keys.contains(key) || key.hasPrefix("gmail.") || key.hasPrefix("calendar.") || key.hasPrefix("status.") {
            prefs.removeObject(forKey: key)
        }
        try signOut()
        prefs.removeObject(forKey: "privacyNotice")
        prefs.removeObject(forKey: "lock")
    }
    enum RemovalError: Error { case remotePending }
}

private struct ModelStorageSection: View {
    @ObservedObject private var model = ModelDownload.shared

    private var description: String {
        if model.verifying { return "Verifica del modello in corso" }
        if model.downloading { return "Download in corso · \(model.received.formatted(.byteCount(style:.file)))" }
        if model.ready { return "Installato · \(ModelFiles.bytes.formatted(.byteCount(style:.file)))" }
        if model.previousVersion { return "Versione precedente installata" }
        if model.hasPartial { return "Download sospeso · \(model.received.formatted(.byteCount(style:.file)))" }
        return "Non installato"
    }

    var body: some View {
        Section {
            NavigationLink {
                LocalModelSettings()
            } label: {
                HStack(spacing:12) {
                    ServiceIcon(name:"cpu")
                    VStack(alignment:.leading,spacing:4) {
                        Text("Qwen 2.5").font(.headline).foregroundStyle(FRBStyle.heading)
                        Label(description,systemImage:model.ready ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.subheadline)
                            .foregroundStyle(model.ready ? FRBStyle.success : FRBStyle.blue)
                            .accessibilityIdentifier("modelStorageStatus")
                    }
                }.padding(.vertical,4)
            }.accessibilityIdentifier("openModelStorage")
            if model.ready || model.previousVersion || model.hasPartial {
                RemoveModelButton(model:model)
            }
            if model.activeRequests > 0 {
                Text("Attendi la fine della risposta prima di rimuovere Qwen.").font(.footnote)
            } else if !model.error.isEmpty {
                Label(model.error,systemImage:"exclamationmark.triangle").foregroundStyle(FRBStyle.missing)
            }
        } header: {
            Text("Modello IA sul dispositivo")
        } footer: {
            Text("Puoi rimuovere il modello separatamente dall’archivio. I dati scolastici e le chat restano disponibili.")
        }.onAppear { model.refresh() }
    }
}

struct DataTools: View {
    @EnvironmentObject private var session: AccountSession
    @State private var includeDocuments = false
    @State private var confirmExport = false
    @Environment(\.modelContext) var db
    @State var output:DataExport?
    @State var exporting = false
    @State var confirm = false
    @State var message = ""
    var body: some View {
        Form {
            ModelStorageSection()
            Section("Archivio personale") {
                Text("Il JSON include profilo e foto, indirizzi collegati, dati scolastici, partecipanti, istruzioni IA e chat salvate. Non include credenziali o messaggi Gmail.")
                Toggle("Includi documenti", isOn: $includeDocuments)
                Button("Esporta in File",systemImage:"square.and.arrow.up") { confirmExport = true }
                    .confirmationDialog("Salvare una copia non cifrata?", isPresented: $confirmExport, titleVisibility: .visible) {
                        Button("Scegli destinazione") {
                            guard case .active(let account) = session.state else { return }
                            do {
                                output = DataExport(try LocalData.export(db, account: account, includeDocuments: includeDocuments))
                                exporting = true
                            } catch { message = error.localizedDescription }
                        }
                    } message: { Text("Scegli una cartella privata. Il file può contenere dati di altre persone e rimarrà anche dopo aver eliminato il profilo.") }
            }
            Section("Cancella dal telefono") {
                Text("Elimina circolari salvate, lezioni, attività, raccolte, conversazione e documenti archiviati in Francesco Redi. Restano profilo e servizi collegati. Le circolari pubbliche possono essere scaricate di nuovo. Per rimuovere anche il profilo apri Il mio profilo.")
                Button("Cancella archivio locale",systemImage:"trash",role:.destructive) { confirm = true }
            }
            if !message.isEmpty { Text(message) }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas)
        .navigationTitle("Archivio ed esportazione").navigationBarTitleDisplayMode(.inline)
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

