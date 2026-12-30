import SwiftUI
import SwiftData
import LocalAuthentication
import UserNotifications

struct SettingsLabel:View {
    let title:String, symbol:String
    init(_ title:String,_ symbol:String) { self.title = title; self.symbol = symbol }
    var body:some View {
        Label {
            Text(title).font(DeskStyle.action).foregroundStyle(FRBStyle.heading)
        } icon: {
            ServiceIcon(name:symbol,size:32)
        }
    }
}

struct SettingsView:View {
    @AppStorage("theme") var theme = "Automatico"
    var body:some View {
        List {
            HStack(spacing:16) {
                Image("Brand").resizable().scaledToFit().frame(width:52,height:52).padding(4).background(.white, in: Circle()).clipShape(Circle())
                VStack(alignment:.leading,spacing:4) {
                    Text("Francesco Redi").font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
                    Text("Versione " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "2.0"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section("Preferenze") {
                ProfileLink(showName: true)
                Picker(selection:$theme) {
                    ForEach(["Automatico","Chiaro","Scuro"],id:\.self) { Text($0) }
                } label: { SettingsLabel("Aspetto","circle.lefthalf.filled") }
                NavigationLink { DashboardSettings() } label: { SettingsLabel("Personalizza Oggi","house.fill") }
                NavigationLink { WidgetSettings() } label: { SettingsLabel("Widget e Siri","rectangle.grid.2x2.fill") }
                NavigationLink { NotificationSettings() } label: { SettingsLabel("Notifiche","bell.fill") }
            }
            Section("Dati e servizi") {
                NavigationLink { PrivacyNotice() } label: { SettingsLabel("Come usiamo i dati","info.circle.fill") }
                NavigationLink { PrivacySettings() } label: { SettingsLabel("Privacy e assistente","hand.raised.fill") }
                NavigationLink { DataTools() } label: { SettingsLabel("Archivio ed esportazione","externaldrive.fill") }
            }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas).navigationTitle("Impostazioni")
    }
}

private struct NotificationSettings:View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var gmail = Gmail.shared
    @AppStorage("push") var circulars = false
    @AppStorage("circularRemote") private var circularRemote = false
    @AppStorage("gmailLocal") private var gmailLocal = false
    @AppStorage("gmailRemote") var remote = false
    @AppStorage("pushStatus") var circularStatus = ""
    @AppStorage("mailPushStatus") var mailStatus = ""
    @AppStorage("pushServer") var savedServer = ""
    @AppStorage("studyAlerts") var studyAlerts = false
    @AppStorage("advance") var advance = 30
    @AppStorage("studyError") var studyError = ""
    @AppStorage("backgroundChecked") var lastCheck = 0.0
    @State private var server = ""
    @State private var secret = ""
    @State private var message = ""
    @State private var testing = false
    @State private var allowed = false
    @State private var background = false
    var body:some View {
        Form {
            Section("Avvisi ad app chiusa") {
                NavigationLink("Configura gli avvisi gratuiti") { SideloadNotificationSetup() }
            }
            Section("Su questo dispositivo") {
                LabeledContent("Permesso notifiche",value:allowed ? "Consentito" : "Da abilitare")
                LabeledContent("Aggiornamento in background",value:background ? "Disponibile" : "Disattivato")
                if lastCheck > 0 { LabeledContent("Ultimo controllo in background") { Text(Date(timeIntervalSince1970:lastCheck),format:.dateTime.day().month().hour().minute()) } }
                Link("Apri impostazioni iOS",destination:URL(string:UIApplication.openSettingsURLString)!)
            }
            Section("Circolari") {
                Toggle("Avvisi locali",isOn: notification($circulars))
                Toggle("Push dal servizio personale",isOn: notification($circularRemote, service: true))
                Text("Le push inviano al server il token Apple e la fascia silenziosa. Gli avvisi locali richiedono l’aggiornamento delle circolari.").font(.footnote)
                if !circularStatus.isEmpty { Text(circularStatus).font(.footnote) }
                else if circulars { Text("Controllo locale negli intervalli concessi da iOS.").font(.footnote) }
            }
            Section("Gmail") {
                if gmail.primary.isEmpty { Text("Per collegare Gmail, tocca la busta in alto su Oggi.").foregroundStyle(.secondary) }
                else {
                    LabeledContent("Casella per le push",value:gmail.primary)
                    Toggle("Avvisi locali per tutte le caselle",isOn: notification($gmailLocal))
                    Toggle("Push dal servizio personale",isOn: notification($remote, service: true))
                    Text("Invia al server il token Apple e l’indirizzo della prima casella. L’accesso del server a Google va autorizzato e revocato separatamente.").font(.footnote)
                }
                if !mailStatus.isEmpty { Text(mailStatus).font(.footnote) }
                if !gmail.accounts.isEmpty { Text("iOS controlla tutte le caselle negli intervalli consentiti. Il servizio personale segue solo la prima casella collegata.").font(.footnote) }
            }
            Section {
                TextField("Indirizzo HTTPS",text:$server).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Token del servizio personale",text:$secret).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Salva e verifica iscrizione") { save() }.schoolAction()
                Button("Invia notifica di prova") {
                    testing = true
                    Task {
                        defer { testing = false }
                        do {
                            try await Server.testPush()
                            message = "Apple ha accettato la notifica di prova."
                        } catch { message = error.localizedDescription }
                    }
                }.schoolAction(.secondary).disabled(testing || !Server.hasPushService)
                if !message.isEmpty { Text(message).font(.footnote) }
            } header: { Text("Servizio Apple Push") } footer: {
                Text("Solo per il tuo server personale. Serve un token anche per le circolari. Disattiva le push prima di cambiare server.")
            }
            Section("Studio e raccolte") {
                Text("L’avviso segnala una scadenza senza mostrarne il titolo.").font(.footnote)
                Toggle("Avvisa prima delle scadenze",isOn:Binding(get:{studyAlerts},set:{ value in
                    guard value else { studyAlerts = false; return }
                    Task {
                        do {
                            studyAlerts = try await UNUserNotificationCenter.current().requestAuthorization(options:[.sound,.alert])
                            studyError = studyAlerts ? "" : "Consenti le notifiche nelle Impostazioni di iOS."
                        } catch { studyError = error.localizedDescription }
                    }
                }))
                if studyAlerts { Stepper("Anticipo: \(advance) minuti",value:$advance,in:0...1440,step:5) }
                if !studyError.isEmpty { Text(studyError) }
            }
        }.navigationTitle("Notifiche")
        .onAppear { server = Server.pushURL?.absoluteString ?? "" }
        .task(id:phase) {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            allowed = [.authorized,.provisional,.ephemeral].contains(status)
            background = UIApplication.shared.backgroundRefreshStatus == .available
        }
    }

    private func notification(_ preference: Binding<Bool>, service: Bool = false) -> Binding<Bool> {
        Binding(get: { preference.wrappedValue }, set: { value in
            if !value {
                preference.wrappedValue = false
                if service { refresh() }
                return
            }
            if service {
                guard let url = Server.pushURL, Vault.read("push-service:" + url.absoluteString) != nil else {
                    message = "Salva prima indirizzo e token del servizio personale."
                    return
                }
            }
            Task {
                do {
                    allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.sound,.alert])
                    guard allowed else { message = "Consenti le notifiche nelle Impostazioni di iOS."; return }
                    preference.wrappedValue = true
                    if service { refresh() }
                } catch { message = error.localizedDescription }
            }
        })
    }

    private func refresh() {
        Task {
            await PushDelegate.enableNotifications()
        }
    }
    private func save() {
        let cleaned = server.trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        guard let endpoint = Server.validEndpoint(cleaned) else { message = "Inserisci un indirizzo HTTPS valido."; return }
        guard !Server.wantsRemote || endpoint == Server.pushURL else {
            message = "Disattiva prima le push sul server precedente."
            return
        }
        do {
            if !secret.isEmpty { try Vault.put(secret,"push-service:" + endpoint.absoluteString); secret = "" }
            savedServer = endpoint.absoluteString
            message = "Indirizzo salvato."
            refresh()
        } catch { message = error.localizedDescription }
    }
}

private struct SideloadNotificationSetup: View {
    @AppStorage("muteLocalSchoolNotifications") private var muteLocal = false
    @State private var copied = ""
    @State private var showBark = true

    var body: some View {
        Form {
            Section("Servizio esterno facoltativo") {
                Text("Lo script legge Gmail su Google anche ad app chiusa. Bark o ntfy ricevono il conteggio dei messaggi e i titoli delle circolari. Chi conosce il topic ntfy può leggere e pubblicare avvisi. Scollegare Gmail in FRB non ferma lo script.")
            }
            Section("Sul dispositivo") {
                Picker("Guida per", selection: $showBark) {
                    Text("Bark").tag(true)
                    Text("ntfy").tag(false)
                }.pickerStyle(.segmented)
                if showBark {
                    Link("Installa Bark dall’App Store", destination: URL(string: "https://apps.apple.com/it/app/bark-custom-notifications/id1403753865")!)
                    Text("Apri Bark, consenti le notifiche e copia il tuo URL personale che inizia con https://api.day.app/.")
                } else {
                    Link("Installa ntfy dall’App Store", destination: URL(string: "https://apps.apple.com/it/app/ntfy/id1625396347")!)
                    Text("Apri ntfy e consenti le notifiche.")
                }
            }
            Section("Sul tuo account Google") {
                Link("Crea un progetto Apps Script", destination: URL(string: "https://script.google.com/create")!)
                Text("Usa l’account Gmail da controllare. Incolla il codice in Code.gs. Nelle impostazioni del progetto rendi visibile appsscript.json, sostituiscine il contenuto e salva entrambi i file.")
                copyButton("Code", extension: "gs")
                copyButton("appsscript", extension: "json")
                if !copied.isEmpty { Text(copied).font(.footnote) }
                if showBark {
                    Text("Nelle impostazioni del progetto Google aggiungi una proprietà script chiamata BARK_DEVICE_KEY. Incolla il tuo URL Bark come valore e salva. Tienilo privato.")
                }
                Text("Esegui attivaFRB e autorizza il progetto.")
            }
            Section {
                if !showBark {
                    Text("Copia il valore di NTFY_TOPIC dalle proprietà del progetto personale. In ntfy tocca +, lascia ntfy.sh come server e incolla il topic. Tienilo privato.")
                }
                Text("Chiudi Francesco Redi, blocca il dispositivo ed esegui provaFRB da Google sul computer. Google controlla la posta ogni minuto circa e le circolari ogni cinque.")
                Toggle("Silenzia gli avvisi locali di Gmail e circolari", isOn: $muteLocal)
            } header: { Text("Collega e prova") } footer: {
                Text("Dopo la prova puoi silenziare i duplicati all’apertura di Francesco Redi. Per fermare i controlli su Google esegui disattivaFRB nello script.")
            }
        }.navigationTitle("Avvisi ad app chiusa")
    }

    private func copyButton(_ name: String, extension suffix: String) -> some View {
        let filename = name + "." + suffix
        return Button("Copia " + filename) {
            guard let url = Bundle.main.url(forResource: name, withExtension: suffix, subdirectory: "apps-script"),
                  let source = try? String(contentsOf: url, encoding: .utf8) else {
                copied = "File non disponibile. Lo trovi nella cartella notifications/apps-script del progetto."
                return
            }
            UIPasteboard.general.string = source
            copied = filename + " copiato."
        }
    }
}

struct WidgetSettings: View {
    @EnvironmentObject private var agenda: Agenda
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CircularSync
    @Environment(\.modelContext) private var db
    @AppStorage("widgetWriteFailed") private var failed = false
    @State private var refreshing = false
    @State private var requested = false
    @AppStorage("lock") private var locked = false
    @AppStorage("widgetBooks") private var books = false
    @AppStorage("widgetCirculars") private var circulars = false
    @AppStorage("widgetPersonal") private var personal = false
    @AppStorage("widgetAgenda") private var appointments = false
    @AppStorage("widgetTasks") private var tasks = false
    @AppStorage("shareWeek") private var week = false
    private static let hasExtension: Bool = {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let bundles = try? FileManager.default.contentsOfDirectory(at:plugins,includingPropertiesForKeys:nil) else { return false }
        return bundles.contains { url in
            let extensionInfo = Bundle(url:url)?.object(forInfoDictionaryKey:"NSExtension") as? [String:Any]
            return extensionInfo?["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension"
        }
    }()

    var body: some View {
        Form {
            Section {
                if !Self.hasExtension {
                    Label("Estensione widget assente. Durante la rifirma mantieni FRBWidget e aggiorna l’app.",systemImage:"exclamationmark.triangle")
                } else if locked {
                    Label("Il blocco di FRB sospende i widget e Siri. Puoi gestirlo in Privacy e assistente.",systemImage:"lock.fill")
                } else if WidgetData.groupID == nil {
                    Label("Gruppo condiviso assente. Per i dati personali conserva l’estensione e lo stesso App Group durante la firma. Puoi usare Circolari dal sito anche senza gruppo.",systemImage:"exclamationmark.triangle")
                } else {
                    syncStatus
                }
                Text("Attiva le sezioni che vuoi vedere. Sulla schermata Home tieni premuto uno spazio vuoto, scegli Aggiungi widget e cerca Francesco Redi.")
            } header: { Text("Sincronizzazione") }
            Section {
                Toggle(isOn:$books) { SettingsLabel("Raccolte di classe","person.2.fill") }
                Toggle(isOn:$circulars) { SettingsLabel("Ultime circolari","doc.text.fill") }
                if circulars, let student = account.student {
                    Toggle("Solo per il mio profilo",isOn:$personal)
                    if personal { Text(student.label).font(.footnote).foregroundStyle(.secondary) }
                }
            } header: { Text("Vita di classe") } footer: {
                Text("Per il widget Circolari e raccolte attiva entrambe le voci. Delle raccolte si vedono titolo, scadenza, tipo e conteggi, senza nominativi né importi.")
            }.disabled(locked)
            Section {
                Toggle(isOn:$appointments) { SettingsLabel("Agenda","calendar.badge.clock") }
                if appointments && !agenda.connected(.event) && !agenda.connected(.reminder) {
                    NavigationLink("Collega Calendario o Promemoria") { AgendaView() }
                }
                Toggle(isOn:$tasks) { SettingsLabel("Attività","checklist") }
                Toggle(isOn:$week) { SettingsLabel("Orario e Siri","clock.fill") }
            } header: { Text("La giornata") } footer: {
                Text("Agenda usa gli appuntamenti e i promemoria visibili in FRB. Siri legge solo giorno, ora e materia delle prossime lezioni.")
            }.disabled(locked)
            Section("Visibilità") {
                Text("Circolari dal sito è un widget indipendente. Quando lo aggiungi, legge gli avvisi pubblici dal sito della scuola anche con il blocco di FRB. Per interrompere la lettura rimuovilo dalla schermata.").font(.footnote)
                Text("Titoli, materie e orari delle sezioni attive possono apparire anche sulla schermata di blocco. Le note restano nell’app. Se disattivi una voce, FRB elimina la copia condivisa e chiede a iOS di aggiornare i widget.")
                    .font(.footnote)
            }
        }.scrollContentBackground(.hidden).background(FRBStyle.canvas).navigationTitle("Widget e Siri")
    }

    @ViewBuilder private var syncStatus: some View {
        if failed {
            Label("Scrittura non riuscita. Riprova con il dispositivo sbloccato.",systemImage:"exclamationmark.triangle")
        } else {
            TimelineView(.periodic(from:.now,by:5)) { _ in
                if let date = WidgetData.lastRead() {
                    Label("Ultima lettura del widget \(date.formatted(date:.abbreviated,time:.shortened))",
                          systemImage:"checkmark.circle.fill").foregroundStyle(FRBStyle.success)
                } else {
                    Label("In attesa di lettura. Aggiungi un widget di FRB alla Home.",systemImage:"clock")
                }
            }.font(.subheadline)
        }
        Button {
            refreshing = true
            Task {
                if appointments { await agenda.reload() }
                if circulars { await sync.refresh(db) }
                NotificationCenter.default.post(name:WidgetSharing.reload,object:nil)
                refreshing = false
                requested = true
            }
        } label: {
            Label(refreshing ? "Aggiornamento…" : "Sincronizza ora",systemImage:"arrow.triangle.2.circlepath")
        }.schoolAction().disabled(refreshing)
        if requested {
            Text("Aggiornamento richiesto a iOS. Se la lettura non arriva, verifica la firma dell’estensione e il gruppo condiviso.").font(.footnote)
        }
    }
}

struct PrivacySettings: View {
    @EnvironmentObject private var agenda: Agenda
    @AppStorage("lock") var lock = false
    @AppStorage("stefyLocalContext") var context = false
    @AppStorage("retain") var retain = 0
    @AppStorage("autoCirculars") private var autoCirculars = true
    @AppStorage("aiEnabled") private var aiEnabled = false
    @AppStorage("stefyRecall") var recall = false
    @State var profile = ""
    @State var erasing = false
    @State var message = ""
    @Environment(\.modelContext) var db
    var body: some View {
        Form {
            Section("Sul dispositivo") {
                Toggle("Aggiorna automaticamente le circolari", isOn: $autoCirculars)
                Text("Con classe, indirizzo o sede nel profilo, FRB controlla prima le ultime 20 circolari e poi recupera i testi dell’anno su Wi-Fi mentre usi l’app.").font(.footnote)
                NavigationLink("Widget e Siri") { WidgetSettings() }
                if agenda.connected(.event) || agenda.connected(.reminder) {
                    Button("Scollega Calendario e Promemoria") { agenda.disconnectAll() }
                }
                Link("Gestisci i permessi di iOS", destination: URL(string: UIApplication.openSettingsURLString)!)
            }
            Section("Intelligenza artificiale") {
                AIChoice()
                if aiEnabled {
                    Text("Se autorizzi la consultazione, la chat usa classe, indirizzo e sede del profilo per cercare nelle circolari. Può consultare documenti, orario, attività, raccolte e gli elementi già visibili in Agenda. Non legge Gmail. Puoi sempre scegliere una singola circolare o allegare un file.")
                        .font(.footnote)
                }
                Toggle("Consulta i dati scolastici sul dispositivo", isOn: $context).disabled(!aiEnabled)
                Picker("Conserva chat",selection:$retain) {
                    Text("Solo sessione").tag(0); Text("7 giorni").tag(7); Text("30 giorni").tag(30)
                }
                if retain > 0 {
                    Toggle("Cerca nelle mie domande passate su richiesta", isOn: $recall)
                    TextField("Preferenze di lettura, ad esempio “breve” o “dettagliata”", text: $profile, axis: .vertical)
                    Button("Salva preferenze locali") {
                        do { try Vault.put(String(profile.prefix(500)), "stefy-ai-profile"); message = "Preferenze salvate." }
                        catch { message = error.localizedDescription }
                    }.schoolAction()
                }
                Button("Cancella memoria e cronologia", role: .destructive) { erasing = true }
                Toggle("Blocco con identità del dispositivo",isOn:Binding(get:{lock},set:{ value in
                    Task {
                        do {
                            if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Modifica il blocco di Francesco Redi") { lock = value }
                        } catch { message = error.localizedDescription }
                    }
                }))
            }
            if !message.isEmpty { Text(message) }
        }.navigationTitle("Privacy e assistente").onAppear { profile = Vault.read("stefy-ai-profile") ?? "" }
        .confirmationDialog("Cancellare memoria e cronologia?", isPresented: $erasing) {
            Button("Cancella", role: .destructive) {
                do {
                    try Vault.remove("stefy-ai-profile")
                    profile = ""
                    try db.delete(model: ChatLine.self)
                    try db.save()
                    NotificationCenter.default.post(name: .stefyMemoryErased, object: nil)
                } catch { message = error.localizedDescription }
            }
        }
        .onChange(of:retain) { _,days in
            if days == 0 {
                recall = false
                do { try Vault.remove("stefy-ai-profile"); profile = "" } catch { message = error.localizedDescription }
            }
            do { try LocalData.pruneChats(db, days: days) }
            catch { message = error.localizedDescription }
        }
    }
}

struct PrivacyNotice: View {
    nonisolated static let version = 7
    var onContinue: (() -> Void)? = nil

    var body: some View {
        List {
            Section {
                Label("Progetto indipendente per uso personale", systemImage: "hand.raised.fill")
                    .font(.headline).foregroundStyle(FRBStyle.blue)
                Text("FRB è indipendente dalla scuola. La versione locale ammette un alias. La versione con account richiede la verifica della casella. Solo i ruoli speciali richiedono approvazione.")
                Text("FRB aggiorna le circolari dal sito della scuola anche in background. Il sito riceve l’indirizzo IP e le pagine richieste. Puoi disattivare gli aggiornamenti automatici in Privacy e assistente.")
                Text("Nel profilo locale classe, indirizzo e sede sono facoltativi. FRB li confronta sul dispositivo con i destinatari delle circolari. Con gli aggiornamenti automatici recupera anche i testi dell’anno su Wi-Fi mentre usi l’app, senza inviare il profilo.")
                Text("Gmail, agenda, IA, widget e notifiche sono facoltativi. Puoi cambiare idea nelle impostazioni. Il pulsante Continua non attiva nuovi accessi e mantiene le scelte già salvate.")
            }
            Section("Se usi un account FRB") {
                Text("Firebase Authentication gestisce email, password e sessioni. Dopo la verifica invii nome, cognome, ruolo richiesto, sede ed eventuali classe e indirizzo al servizio FRB su Firestore. Lo studente accede subito. L’amministratore verifica ruoli speciali e accessi alle bacheche di classe. Per un docente le classi si assegnano separatamente.")
                Text("Il proprietario gestisce profili, ruoli e comunicazioni anche dal portale web. Se invii una segnalazione, Firestore conserva identificativo, testo, categoria, risposte e stato. Le note amministrative sono separate. Evita dati sensibili. Note e registro richiedono verifica e rimozione manuale secondo i tempi stabiliti.")
                Text("La foto profilo è facoltativa. Quando la scegli e salvi, FRB invia a Firestore solo il ritaglio. Puoi vederlo sui tuoi dispositivi e l’amministratore può vederlo anche sul portale. Per cancellarlo dall’account scegli Rimuovi foto e salva. Le vecchie foto locali restano sul dispositivo finché non scegli di sincronizzarle.")
                Text("Le comunicazioni pubblicate sono visibili ai destinatari autorizzati. Non pubblicare informazioni private, soprattutto su minori. Gmail, documenti, chat, altre foto e dettagli delle raccolte locali non vengono importati nel servizio account.")
                Text("Le push facoltative usano un identificatore del dispositivo tramite Firebase Cloud Messaging e Apple. Con firma compatibile App Check può verificare l’app. Nessuna pubblicità o profilazione.")
                Text("Profilo e richiesta restano fino all’eliminazione. La rimozione conserva un segnaposto per bloccare il riuso della sessione e il registro delle decisioni. La revisione della conservazione è manuale. Da Gestisci account puoi esportare, modificare o eliminare i dati. Le copie locali sugli altri dispositivi vanno rimosse separatamente.")
            }
            Section("Cosa resta sul dispositivo") {
                Text("In Widget e Siri scegli quali sezioni condividere. Titoli, date, materie e avanzamento delle raccolte possono comparire anche sulla schermata di blocco. Siri può leggere solo le lezioni. Il blocco di FRB rimuove i dati condivisi. Il widget facoltativo Circolari dal sito legge solo il feed pubblico, anche con il blocco attivo. Il sito riceve la richiesta e l’indirizzo IP.")
                Text("Profilo, foto ritagliata, orario, attività, raccolte, documenti e circolari servono a organizzare la scuola. Restano fino alla cancellazione e possono rientrare nei backup di iOS. Le credenziali sono nel Portachiavi.")
                Text("Usa sigle o totali nelle raccolte. Evita dati sensibili o di compagni e docenti se non sei autorizzato. Elimina i dati quando non servono più.")
                Text("Il profilo locale non verifica la tua identità. Per proteggere i dati attiva il blocco con il codice del dispositivo o la biometria di iOS.")
            }
            Section("Se colleghi altri servizi") {
                Text("Google gestisce l’accesso a Gmail. FRB legge i messaggi e controlla i nuovi arrivi anche in background. L’invio è opzionale. Conserva indirizzo, riferimento alla cronologia e token fino allo scollegamento. La posta resta su Google.")
                Text("Calendario e Promemoria richiedono accesso completo per leggere e modificare gli elementi. Le modifiche possono sincronizzarsi con gli account Apple o altri account collegati.")
                Text("Se configuri le push, Apple e il tuo server gestiscono gli avvisi. Il server riceve il token del dispositivo e, per Gmail, anche indirizzo e posizione nella cronologia. Il server di questo progetto elimina le iscrizioni alla revoca o dopo 90 giorni senza rinnovo.")
                Text("Gli script personali su Google sono separati. Bark o ntfy ricevono gli avvisi e un identificativo di consegna. Per fermarli esegui disattivaFRB nello script.")
                Text("Quando contatti servizi esterni, anche tramite link, questi ricevono dati di connessione. Possono trattarli fuori dallo Spazio economico europeo secondo le proprie condizioni.")
            }
            Section("Intelligenza artificiale") {
                Text("L’assistente di FRB interpreta le domande ed estrae risposte sul dispositivo. Non invia domande o documenti a servizi IA. Le fonti possono essere incomplete o superate. Verifica gli originali. L’aggiornamento delle circolari dal sito della scuola è separato dalla chat.")
                Text("Le nuove installazioni tengono le chat in memoria durante la sessione. Puoi scegliere 7 o 30 giorni. Le chat scadute sono rimosse al riavvio o alla riapertura. Le istruzioni personali restano fino alla cancellazione o al ritorno a Solo sessione.")
            }
            Section("Come intervenire") {
                Text("Da Scuola → Impostazioni puoi correggere o eliminare il profilo, esportare o cancellare l’archivio e gestire le preferenze. La cancellazione non rimuove backup, file già condivisi o dati nelle altre app.")
                Text("Per scollegare Gmail usa il menu della casella. Revoca separatamente i permessi di iOS e le autorizzazioni Google. Per i dati gestiti da terzi rivolgiti al rispettivo gestore.")
                Text("Nei casi previsti puoi chiedere accesso, rettifica, cancellazione, limitazione e portabilità, opporti al trattamento, revocare il consenso e proporre reclamo al Garante.")
                Link("Connessioni Google", destination: URL(string: "https://myaccount.google.com/connections")!)
                Link("Garante per la protezione dei dati personali", destination: URL(string: "https://www.garanteprivacy.it/")!)
                Text("Versione 7 · 30 dicembre 2026").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("I tuoi dati in FRB")
        .safeAreaInset(edge: .bottom) {
            if let onContinue {
                Button("Continua", systemImage: "arrow.right", action: onContinue)
                    .schoolAction().frame(maxWidth: 520).frame(maxWidth: .infinity)
                    .padding().background(.bar).accessibilityIdentifier("privacyContinue")
            }
        }
    }
}

struct AIChoice: View {
    @AppStorage("aiEnabled") private var enabled = false

    var body: some View {
        Text("L’IA di FRB cerca risposte nei testi locali. Verifica le fonti e non inserire dati riservati. Dai 14 anni. Salviamo la scelta su questo dispositivo.")
            .font(.subheadline)
        if enabled {
            Button("Disattiva IA") {
                enabled = false
                for key in ["stefyLocalContext", "stefyWeb", "stefyRecall"] {
                    FRBSpace.defaults.set(false, forKey: key)
                }
            }
        } else {
            Button("Ho almeno 14 anni e attivo l’IA") { enabled = true }.schoolAction(.secondary)
        }
    }
}
