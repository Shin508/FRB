import SwiftUI
import FirebaseAuth
import FirebaseMessaging
import UserNotifications
import UniformTypeIdentifiers

struct RegistrationData {
    var first = ""
    var last = ""
    var role = SchoolRole.student
    var site = ""
    var section = ""
    var track = ""
    var accepted = false

    mutating func load(_ user:SchoolUser) {
        first = user.first
        last = user.last
        role = user.requested
        site = user.site
        section = user.section
        track = user.track
    }
    var payload:[String:Any] {
        ["first":first,"last":last,"requested":role.rawValue,"site":site,
         "section":role == .teacher ? "" : section.trimmingCharacters(in:.whitespaces).uppercased(),
         "track":role == .teacher ? "" : track,"privacy":accepted ? PrivacyNotice.version : 0]
    }
    var valid:Bool {
        !first.trimmingCharacters(in:.whitespaces).isEmpty && !last.trimmingCharacters(in:.whitespaces).isEmpty &&
        first.count <= 80 && last.count <= 80 && accepted && SchoolRole.publicChoices.contains(role) &&
        (role == .teacher || (!site.isEmpty && !track.isEmpty &&
         section.uppercased().range(of:"^[1-5][A-Z]{1,2}$",options:.regularExpression) != nil))
    }
}

struct CloudRoot:View {
    @ObservedObject private var account = CloudAccount.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("frb.cloudNotice") private var notice = 0

    var body:some View {
        Group {
            if notice != PrivacyNotice.version && !CloudSettings.formTest {
                NavigationStack { PrivacyNotice(onContinue:{notice = PrivacyNotice.version}) }
            } else {
                Group {
                    if account.loading { ProgressView("Verifica della sessione…") }
                    else if let school = account.school {
                        AuthenticatedSpace(school:school)
                            .modelContainer(school.store)
                            .environmentObject(school.session)
                            .environmentObject(school.agenda)
                            .defaultAppStorage(FRBSpace.defaults)
                            .id(school.key)
                    } else { NavigationStack { CloudAccess() } }
                }
                .task { if !account.ready { await account.start() } }
                .task(id: (account.status?.revision ?? "") + (phase == .active ? "active" : "")) {
                    if phase == .active { await account.observeMaintenance() }
                }
                .onChange(of:phase) { _, value in
                    if value == .background { account.setBackground(true) }
                    if value == .active, account.verified {
                        account.setBackground(false)
                    }
                }
            }
        }
        .overlay {
            if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() }
        }
        .alert("Account FRB",isPresented:Binding(get:{ !account.error.isEmpty },set:{ if !$0 {account.error=""} })) {
            Button("OK") { account.error="" }
        } message: { Text(account.error) }
    }
}

private struct AuthenticatedSpace:View {
    let school:PrivateSchool
    @AppStorage("theme") private var theme = "Automatico"
    var body:some View {
        AppGate()
            .preferredColorScheme(theme == "Automatico" ? nil : theme == "Scuro" ? .dark : .light)
    }
}

private struct PasswordField:View {
    let label:String
    @Binding var text:String
    var new = false
    @State private var visible = false
    var body:some View {
        HStack {
            Group {
                if visible { TextField(label,text:$text) }
                else { SecureField(label,text:$text) }
            }
            .textContentType(new ? .newPassword : .password)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            Button { visible.toggle() } label: {
                Image(systemName:visible ? "eye.slash" : "eye").frame(minWidth:44,minHeight:44)
            }.buttonStyle(.borderless).accessibilityLabel(visible ? "Nascondi password" : "Mostra password")
        }
    }
}

struct CloudAccess:View {
    private enum Page { case login, create, school, forgot, reset }
    @ObservedObject private var account = CloudAccount.shared
    @State private var page = Page.login
    @State private var email = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var resetLink = ""
    @State private var information = ""
    @State private var editing = false
    @State private var resendAfter = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var address:String { email.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var matches:Bool { CloudAccount.strong(password) && password == repeated }
    private var newPassword:some View {
        Group {
            PasswordField(label:"Nuova password",text:$password,new:true)
            PasswordField(label:"Conferma password",text:$repeated,new:true)
            Label("Almeno 12 caratteri, una maiuscola, una minuscola e un numero.",
                  systemImage:CloudAccount.strong(password) ? "checkmark.circle.fill":"lock.shield")
                .font(.footnote).foregroundStyle(.secondary)
            if !repeated.isEmpty && password != repeated { Text("Le password non coincidono.").foregroundStyle(.red) }
        }
    }
    private var emailField:some View {
        TextField("Indirizzo email",text:$email).accessibilityIdentifier("frb.email")
            .keyboardType(.emailAddress).textContentType(.username).autocorrectionDisabled().textInputAutocapitalization(.never)
    }
    private func action(_ title:String, disabled:Bool = false, perform:@escaping ()->Void) -> some View {
        Button(action:perform) { Text(title).modifier(PrimaryAction()) }
            .buttonStyle(SchoolPressStyle()).disabled(disabled).opacity(disabled ? 0.55:1)
    }
    private func changePage(_ next:Page) {
        information = ""
        if next != .school && !(page == .school && next == .create) { password=""; repeated="" }
        withAnimation(reduce ? nil : FRBStyle.arrival) { page=next }
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                SchoolTitle(title:"Francesco Redi")
                SchoolTricolor().frame(width:86,height:4).accessibilityHidden(true)
                if !account.ready {
                    ContentUnavailableView("Servizio non configurato",systemImage:"network.slash")
                    Button("Riprova") { Task { await account.start() } }
                } else if account.signedIn {
                    authenticated
                    Button("Disconnetti",systemImage:"rectangle.portrait.and.arrow.right") {
                        account.run { await account.logout(); editing=false; changePage(.login) }
                    }
                } else { entry }
                if !information.isEmpty { Text(information).font(.callout).accessibilityAddTraits(.isStaticText) }
                if account.busy { ProgressView().frame(maxWidth:.infinity) }
            }
            .textFieldStyle(.roundedBorder)
            .padding(22).frame(maxWidth:560).frame(maxWidth:.infinity)
        }
        .background(FRBStyle.canvas).disabled(account.busy)
        .onChange(of:account.signedIn) { _,_ in password=""; repeated=""; page = .login; information=""
            email=""; resetLink=""; editing=false
        }
    }
    @ViewBuilder private var entry:some View {
        switch page {
        case .login:
            ServiceBanner(symbol:"person.badge.key.fill",title:"Accedi a FRB",detail:"Usa il tuo account scolastico FRB. Gmail resta separato.")
            emailField
            PasswordField(label:"Password",text:$password)
            action("Accedi",disabled:address.isEmpty || password.isEmpty) {
                account.run { try await account.login(address,password,create:false) }
            }
            Button("Password dimenticata?") { changePage(.forgot) }
            Divider()
            Button("Crea account",systemImage:"person.badge.plus") { changePage(.create) }.accessibilityIdentifier("frb.create")
        case .create:
            ServiceBanner(symbol:"person.text.rectangle",title:"I tuoi dati",detail:"Passaggio 1 di 2 · Identità e accesso")
            names
            emailField
            newPassword
            action("Continua",disabled:!matches || !LocalAccount.validEmail(address) || account.draft.first.isEmpty || account.draft.last.isEmpty) {
                changePage(.school)
            }
            Button("Torna ad Accedi") { account.draft=RegistrationData(); changePage(.login) }
        case .school:
            ServiceBanner(symbol:"building.columns",title:"La tua scuola",detail:"Passaggio 2 di 2 · Scegli il ruolo e completa i dati.")
            schoolFields
            action("Crea account",disabled:!account.draft.valid || !matches) {
                account.run { try await account.login(address,password,create:true) }
            }
            Button("Indietro") { changePage(.create) }
        case .forgot:
            ServiceBanner(symbol:"envelope",title:"Password dimenticata",detail:"Ricevi il link personale per scegliere una nuova password.")
            emailField
            action("Invia link",disabled:!LocalAccount.validEmail(address)) {
                account.run {
                    guard !CloudSettings.formTest else { return }
                    try await Auth.auth().sendPasswordReset(withEmail:address)
                    changePage(.reset)
                    information="Se l’account esiste, controlla la posta e lo spam."
                }
            }
            Button("Ho già il link") { changePage(.reset) }
            Button("Torna ad Accedi") { changePage(.login) }
        case .reset:
            ServiceBanner(symbol:"key.fill",title:"Reimposta password",detail:"Incolla il link di Firebase oppure aprilo nel browser.")
            TextField("Link ricevuto per email",text:$resetLink).autocorrectionDisabled().textInputAutocapitalization(.never)
            newPassword
            action("Salva la nuova password",disabled:!matches || resetLink.isEmpty) {
                account.run {
                    guard !CloudSettings.formTest, let items=URLComponents(string:resetLink)?.queryItems,
                          items.contains(where:{$0.name=="mode" && $0.value=="resetPassword"}),
                          let code=items.first(where:{$0.name=="oobCode"})?.value else { throw FRBError("Link non valido.") }
                    _ = try await Auth.auth().verifyPasswordResetCode(code)
                    try await Auth.auth().confirmPasswordReset(withCode:code,newPassword:password)
                    resetLink=""
                    changePage(.login)
                    information="Password aggiornata. Accedi con le nuove credenziali."
                }
            }
            Button("Torna ad Accedi") { resetLink=""; changePage(.login) }
        }
    }
    @ViewBuilder private var authenticated:some View {
        if !account.verified {
            ServiceBanner(symbol:"envelope.badge",title:"Verifica la tua email",detail:account.address)
            Text("Apri il link ricevuto e torna qui per completare la registrazione.")
            action("Ho verificato l’email") { account.run { try await account.verify() } }
            Button("Invia un altro link") {
                account.run {
                    guard Date.now >= resendAfter else { throw FRBError("Attendi un minuto prima di chiedere un altro link.") }
                    try await Auth.auth().currentUser?.sendEmailVerification()
                    resendAfter = .now.addingTimeInterval(60)
                    information="Nuovo link inviato."
                }
            }
        } else if account.migration {
            ServiceBanner(symbol:"externaldrive.badge.person.crop",title:"Archivio su questo dispositivo",detail:account.address)
            Text("Collega il vecchio profilo e i suoi dati solo se sono tuoi. Non verranno caricati su Firebase. L’associazione è esclusiva e richiede lo sblocco del dispositivo.")
            action("Collega il mio archivio") { account.run { try await account.chooseArchive(true) } }
            Button("Inizia con un archivio separato") { account.run { try await account.chooseArchive(false) } }
        } else if account.status?.paused == true {
            ServiceBanner(symbol:"wrench.and.screwdriver",title:account.status?.portal?.heading ?? "Manutenzione",
                          detail:account.status?.portal?.message ?? "Il servizio è temporaneamente sospeso.")
            if let options = account.status?.portal {
                if !options.restricted.isEmpty { Text(options.restricted) }
                if options.end > 0 { Text(Date(timeIntervalSince1970:Double(options.end)/1000),format:.dateTime) }
            }
            refresh
        } else if account.status == nil || account.user?.state == "active" {
            ServiceBanner(symbol:"network",title:"Controllo dell’account",detail:"Serve una connessione per verificare l’accesso.")
            refresh
        } else if account.user == nil || editing {
            ServiceBanner(symbol:"doc.text",title:"Completa la registrazione",detail:account.address)
            names
            schoolFields
            let unavailable = account.status?.portal?.allows(account.draft.role) == false || account.status?.readOnly == true
            if unavailable { Text("Registrazioni temporaneamente sospese per questo ruolo.") }
            action(account.draft.role == .student ? "Attiva account" : "Invia richiesta",disabled:!account.draft.valid || unavailable) {
                account.run { try await account.change("apply",account.draft.payload); editing=false }
            }
        } else if let user = account.user {
            ServiceBanner(symbol:"person.badge.clock",title:user.label,detail:user.name + " · " + user.displayRole.label)
            Text(user.email)
            if CloudSettings.emulator {
                Text("UID di prova").font(.caption).foregroundStyle(.secondary)
                Text(user.id).font(.footnote.monospaced()).textSelection(.enabled)
            }
            if !user.section.isEmpty { Text([user.site,user.section,user.track].joined(separator:" · ")) }
            if !user.reason.isEmpty { Text(user.reason) }
            if ["correction","rejected"].contains(user.state) {
                action("Correggi e reinvia") { account.draft.load(user); editing=true }
            }
            if user.state == "deleted" || user.state == "suspended" {
                NavigationLink("Gestisci account") { AccountControls() }
            } else {
                NavigationLink("Notifiche (\(account.unread))") { SchoolInbox() }
                NavigationLink("Gestisci account") { AccountControls() }
                Link("Circolari pubbliche",destination:URL(string:"https://www.isfrancescoredi.edu.it/circolare/")!)
            }
            refresh
        }
    }
    private var refresh:some View {
        Button("Aggiorna stato",systemImage:"arrow.clockwise") { account.run { try await account.refresh() } }
    }
    private var names:some View {
        Group {
            TextField("Nome",text:$account.draft.first).textContentType(.givenName)
            TextField("Cognome",text:$account.draft.last).textContentType(.familyName)
        }
    }
    private var schoolFields:some View {
        VStack(alignment:.leading,spacing:16) {
            Picker("Ruolo richiesto",selection:$account.draft.role) {
                ForEach(SchoolRole.publicChoices,id:\.self) { Text($0.label).tag($0) }
            }.pickerStyle(.inline)
            Text(account.draft.role == .student
                 ? "Dopo la verifica dell’email puoi accedere subito come studente."
                 : "Dopo la verifica dell’email il ruolo richiede l’approvazione dell’amministratore.")
                .font(.footnote).foregroundStyle(.secondary)
            Picker("Sede",selection:$account.draft.site) {
                Text(account.draft.role == .teacher ? "Facoltativa" : "Scegli una sede").tag("")
                ForEach(SchoolSite.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
            }
            if account.draft.role != .teacher {
                TextField("Classe, ad esempio 3C",text:$account.draft.section).textInputAutocapitalization(.characters)
                Picker("Indirizzo di studi",selection:$account.draft.track) {
                    Text("Scegli indirizzo").tag("")
                    ForEach(StudyTrack.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
            NavigationLink("Leggi l’informativa") { PrivacyNotice() }
            Toggle("Ho letto l’informativa sulla privacy",isOn:$account.draft.accepted)
        }
    }
}

struct AccountControls:View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var confirmation = false
    @State private var output:DataExport?
    @State private var exporting = false
    @State private var first = ""
    @State private var last = ""
    @State private var password = ""
    @State private var newPassword = ""
    @State private var repeatPassword = ""
    @AppStorage("frb.push") private var push = false
    var body:some View {
        Form {
            if let user=account.user {
                Section("Account FRB") {
                    Text(user.email)
                    Text(user.displayRole.label)
                    if user.state == "active" {
                        TextField("Nome",text:$first)
                        TextField("Cognome",text:$last)
                        Button("Aggiorna i dati dell’account") {
                            account.run { try await account.change("rename",["first":first,"last":last]) }
                        }
                    }
                    if user.state != "deleted" {
                        Button("Esporta dati Firebase") {
                        account.run { output = DataExport(try await account.request("export")); exporting = true }
                    }
                    }
                    Text("Il file JSON è in chiaro. Esporta i dati locali separatamente da Archivio ed esportazione.").font(.footnote)
                }
                if CloudSettings.messaging, account.school != nil {
                    Section("Notifiche") {
                        Toggle("Push dell’account FRB",isOn:$push).onChange(of:push) { _,enabled in
                            account.run {
                                if enabled {
                                    guard try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.badge,.sound]) else {
                                        push=false; return
                                    }
                                    UIApplication.shared.registerForRemoteNotifications()
                                } else { await account.disableMessaging() }
                            }
                        }
                    }
                }
                Section("Sessioni") {
                    Button("Disconnetti questo dispositivo") { account.run { await account.logout() } }
                    PasswordField(label:"Password attuale",text:$password)
                    PasswordField(label:"Nuova password",text:$newPassword,new:true)
                    PasswordField(label:"Conferma nuova password",text:$repeatPassword,new:true)
                    Text("Almeno 12 caratteri, una maiuscola, una minuscola e un numero.").font(.footnote)
                    Button("Cambia password") {
                        account.run {
                            try await reauthenticate()
                            guard let identity = Auth.auth().currentUser else { throw CancellationError() }
                            try await identity.updatePassword(to:newPassword)
                            newPassword=""; repeatPassword=""
                            account.signOut()
                        }
                    }.disabled(password.isEmpty || !CloudAccount.strong(newPassword) || newPassword != repeatPassword)
                    Button("Revoca le sessioni di accesso ai dati FRB") {
                        account.run {
                            try await reauthenticate()
                            _ = try await account.request("revoke")
                            account.signOut()
                        }
                    }.disabled(password.isEmpty)
                    if user.role != .admin {
                        Button("Elimina account e dati",role:.destructive) { confirmation=true }.disabled(password.isEmpty)
                            .confirmationDialog("Eliminare account, comunicazioni e archivio di questo dispositivo?",isPresented:$confirmation,titleVisibility:.visible) {
                                Button("Elimina definitivamente",role:.destructive) {
                                    account.run {
                                        try await reauthenticate()
                                        let space = account.school
                                        account.stopWatching()
                                        do {
                                            guard let identity = Auth.auth().currentUser, identity.uid == user.id else { throw CancellationError() }
                                            try await SchoolStore.remove(uid:user.id)
                                            try await identity.delete()
                                        } catch {
                                            account.signOut()
                                            throw FRBError("Cancellazione interrotta. Accedi di nuovo per completarla e controlla anche l’archivio sul dispositivo.")
                                        }
                                        defer { account.signOut() }
                                        if let space {
                                            try await space.session.deleteLocalData(space.store.mainContext,agenda:space.agenda,localOnly:true)
                                            if FRBSpace.scope != "legacy" { FRBSpace.defaults.removePersistentDomain(forName:FRBSpace.domain) }
                                        }
                                    }
                                }
                            } message: { Text("Esporta prima i dati. Restano copie esterne, permessi Apple, registro e un segnaposto di sicurezza.") }
                    }
                }
            }
        }.frbNavigation("Gestisci account").disabled(account.busy)
        .onAppear { first=account.user?.first ?? ""; last=account.user?.last ?? "" }
        .fileExporter(isPresented:$exporting,document:output,contentType:.json,defaultFilename:"Account-FRB") { _ in output=nil }
    }
    private func reauthenticate() async throws {
        defer { password="" }
        guard let user = Auth.auth().currentUser else { throw CancellationError() }
        _ = try await user.reauthenticate(with:EmailAuthProvider.credential(withEmail:account.address,password:password))
    }
}
