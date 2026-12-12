import SwiftUI
import SwiftData
import LocalAuthentication
import UserNotifications

struct SettingsLabel:View {
    let title:String, symbol:String, color:Color
    init(_ title:String,_ symbol:String,_ color:Color) { self.title = title; self.symbol = symbol; self.color = color }
    var body:some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName:symbol).font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
                .frame(width:30,height:30).background(color.gradient,in:RoundedRectangle(cornerRadius:8))
        }
    }
}

struct SettingsView:View {
    @AppStorage("theme") var theme = "Automatico"
    var body:some View {
        List {
            HStack(spacing:16) {
                Image("Brand").resizable().frame(width:62,height:62).clipShape(RoundedRectangle(cornerRadius:16))
                VStack(alignment:.leading,spacing:4) {
                    Text("Francesco Redi").font(.title2.bold())
                    Text("Versione " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "2.0"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section("Preferenze") {
                ProfileLink(showName: true)
                Picker(selection:$theme) {
                    ForEach(["Automatico","Chiaro","Scuro"],id:\.self) { Text($0) }
                } label: { SettingsLabel("Aspetto","circle.lefthalf.filled",.indigo) }
                NavigationLink { DashboardSettings() } label: { SettingsLabel("Personalizza Oggi","house.fill",.teal) }
                NavigationLink { NotificationSettings() } label: { SettingsLabel("Notifiche","bell.fill",.red) }
            }
            Section("Dati e servizi") {
                NavigationLink { PrivacySettings() } label: { SettingsLabel("Privacy e assistente","hand.raised.fill",.blue) }
                NavigationLink { DataTools() } label: { SettingsLabel("Archivio ed esportazione","externaldrive.fill",.gray) }
            }
        }.navigationTitle("Impostazioni")
    }
}

private struct NotificationSettings:View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var gmail = Gmail.shared
    @AppStorage("push") var circulars = false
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
                Toggle("Nuove pubblicazioni",isOn:$circulars)
                if !circularStatus.isEmpty { Text(circularStatus).font(.footnote) }
                else if circulars { Text("Controllo locale negli intervalli concessi da iOS.").font(.footnote) }
            }
            Section("Gmail") {
                if gmail.primary.isEmpty { Text("Collega il tuo account dalla scheda Gmail.").foregroundStyle(.secondary) }
                else {
                    LabeledContent("Casella per le push",value:gmail.primary)
                    Toggle("Push dal servizio personale",isOn:$remote)
                }
                if !mailStatus.isEmpty { Text(mailStatus).font(.footnote) }
                if !gmail.accounts.isEmpty { Text("iOS controlla tutte le caselle negli intervalli consentiti. Il servizio personale segue solo la prima casella collegata.").font(.footnote) }
            }
            Section {
                TextField("Indirizzo HTTPS",text:$server).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Token del servizio personale",text:$secret).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Salva e verifica iscrizione") { save() }
                Button("Invia notifica di prova") {
                    testing = true
                    Task {
                        defer { testing = false }
                        do {
                            try await Server.testPush()
                            message = "Apple ha accettato la notifica di prova."
                        } catch { message = error.localizedDescription }
                    }
                }.disabled(testing || !Server.hasPushService)
                if !message.isEmpty { Text(message).font(.footnote) }
            } header: { Text("Servizio Apple Push") } footer: {
                Text("Questo servizio richiede una firma abilitata ad Apple Push. Per Gmail il server deve avere accesso alla stessa casella.")
            }
            Section("Studio e raccolte") {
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
        .onChange(of:circulars) { _,_ in refresh() }
        .onChange(of:remote) { _,enabled in
            if enabled && !Server.hasPushService { message = "Inserisci e salva l’indirizzo del servizio push." }
            refresh()
        }
    }

    private func refresh() {
        Task {
            await Server.updateSubscriptions()
            await PushDelegate.enableNotifications()
        }
    }
    private func save() {
        let cleaned = server.trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        guard let endpoint = Server.validEndpoint(cleaned) else { message = "Inserisci un indirizzo HTTPS valido."; return }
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
                    Text("Copia il topic stefy- dal log di esecuzione. In ntfy tocca +, lascia ntfy.sh come server e incolla il topic. Tienilo privato.")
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

struct PrivacySettings: View {
    @AppStorage("lock") var lock = false
    @AppStorage("stefyLocalContext") var context = false
    @AppStorage("retain") var retain = 7
    @AppStorage("stefyWeb") var web = false
    @AppStorage("stefyRecall") var recall = false
    @State var profile = ""
    @State var erasing = false
    @State var message = ""
    @Environment(\.modelContext) var db
    @Query var lines:[ChatLine]
    var body: some View {
        Form {
            Section("Privacy e intelligenza artificiale") {
                NavigationLink("Modello locale Qwen 2.5") { LocalModelSettings() }
                Toggle("Consulta i dati scolastici sul dispositivo", isOn: $context)
                Toggle("Consenti la ricerca web su conferma", isOn: $web)
                Picker("Conserva chat",selection:$retain) {
                    Text("Solo sessione").tag(0); Text("7 giorni").tag(7); Text("30 giorni").tag(30)
                }
                if retain > 0 {
                    Toggle("Ricorda i miei messaggi delle altre chat", isOn: $recall)
                    TextField("Classe, approfondimento e istruzioni personali", text: $profile, axis: .vertical)
                    Button("Salva preferenze locali") {
                        do { try Vault.put(String(profile.prefix(500)), "stefy-ai-profile"); message = "Preferenze salvate." }
                        catch { message = error.localizedDescription }
                    }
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
            let cutoff = Date.now.addingTimeInterval(-Double(days)*86400)
            lines.filter { days == 0 || $0.date < cutoff }.forEach { db.delete($0) }
        }
    }
}
