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
    static func validName(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 80
    }
    var validNames: Bool { Self.validName(first) && Self.validName(last) }
    var validSection: Bool {
        section.trimmingCharacters(in: .whitespaces).uppercased()
            .range(of: "^[1-5][A-Z]{1,2}$", options: .regularExpression) != nil
    }
    var valid:Bool {
        validNames && accepted && SchoolRole.publicChoices.contains(role) &&
        (role == .teacher || (!site.isEmpty && !track.isEmpty && validSection))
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
                    if account.loading || account.checkingSuspension { SchoolCover(message: "Verifica dell’accesso in corso…") }
                    else if let school = account.school {
                        AuthenticatedSpace(school:school)
                            .modelContainer(school.store)
                            .environmentObject(school.session)
                            .environmentObject(school.agenda)
                            .defaultAppStorage(FRBSpace.defaults)
                            .id(school.key)
                    } else {
                        NavigationStack {
                            #if DEBUG && targetEnvironment(simulator)
                            if CloudSettings.formTest, let example = ProcessInfo.processInfo.environment["FRB_ACCESS_EXAMPLE"] {
                                AccessExample(screen: example)
                            } else {
                                CloudAccess(account: account)
                            }
                            #else
                            CloudAccess(account: account)
                            #endif
                        }.id(account.user?.state == "suspended")
                    }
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
            if phase != .active { SchoolCover().accessibilityHidden(true) }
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
    var hint: String? = nil
    @State private var visible = false
    var body:some View {
        let prompt = Text(hint ?? label).foregroundColor(AccessStyle.subdued)
        HStack {
            Group {
                if visible { TextField(label, text: $text, prompt: prompt) }
                else { SecureField(label, text: $text, prompt: prompt) }
            }
            .privacySensitive()
            .textContentType(new ? .newPassword : .password)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            Button { visible.toggle() } label: {
                Image(systemName:visible ? "eye.slash" : "eye").frame(minWidth:44,minHeight:44)
            }.buttonStyle(.borderless).accessibilityLabel(visible ? "Nascondi password" : "Mostra password")
        }
    }
}

enum AccessStage: Equatable {
    case verify, migration, maintenance, retry, complete, suspended, profile

    // La sospensione riguarda la persona anche se è in corso una manutenzione generale.
    static func resolve(verified: Bool, migration: Bool, status: SchoolStatus?, editing: Bool) -> Self {
        guard verified else { return .verify }
        if status?.user?.state == "suspended" { return .suspended }
        if migration { return .migration }
        guard let status else { return .retry }
        if status.paused { return .maintenance }
        guard let user = status.user else { return .complete }
        if user.state == "active" { return .retry }
        if editing && ["correction", "rejected"].contains(user.state) { return .complete }
        return .profile
    }
}

enum RecoveryLink {
    static func code(in text: String) -> String? {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: link), let items = url.queryItems,
              items.contains(where: { $0.name == "mode" && $0.value == "resetPassword" }),
              let value = items.first(where: { $0.name == "oobCode" })?.value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}

struct CloudAccess: View {
    fileprivate enum Page: String { case login, create, school, forgot, reset }
    private enum Field { case first, last, email, password, repeated, link, section }
    @ObservedObject var account: CloudAccount
    @State private var page = Page.login
    @State private var email = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var resetLink = ""
    @State private var information = ""
    @State private var editing = false
    @State private var signingOut = false
    @State private var resendAfter = Date.distantPast
    @FocusState private var focus: Field?

    fileprivate init(account: CloudAccount, page: Page = .login) {
        self.account = account
        _page = State(initialValue: page)
    }

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailValid: Bool { LocalAccount.validEmail(address) }
    private var matches: Bool { CloudAccount.strong(password) && password == repeated }
    private var stage: AccessStage {
        .resolve(verified: account.verified, migration: account.migration, status: account.status, editing: editing)
    }

    var body: some View {
        Group {
            if !account.ready {
                AccessPage(title: "Configurazione FRB incompleta", detail: CloudSettings.configurationMessage) {
                    Text("Build " + CloudSettings.setting("CFBundleVersion"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if let reason = account.suspensionReason {
                suspension(reason)
            } else if account.signedIn {
                authenticated
            } else {
                entry.id(page)
            }
        }
        .disabled(account.busy)
        .accessibilityHidden(account.busy)
        .overlay {
            if account.busy { SchoolCover(message: activity) }
        }
        .onChange(of: account.busy) { _, working in if working { focus = nil } }
        .onChange(of: account.signedIn) { _, _ in
            password = ""; repeated = ""; page = .login; information = ""
            email = ""; resetLink = ""; editing = false; resendAfter = .distantPast
        }
    }

    private var activity: String {
        if signingOut { return "Disconnessione in corso…" }
        if account.signedIn {
            return account.verified ? "Verifica dell’account in corso…" : "Verifica dell’email in corso…"
        }
        switch page {
        case .forgot: return "Invio del link in corso…"
        case .reset: return "Aggiornamento della password…"
        case .school: return "Creazione dell’account…"
        default: return "Accesso in corso…"
        }
    }

    private func changePage(_ next: Page) {
        focus = nil
        information = ""
        resetLink = ""
        if next != .school && !(page == .school && next == .create) { password = ""; repeated = "" }
        page = next
    }

    private func action(_ title: String, symbol: String, disabled: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: perform).schoolAction().disabled(disabled)
    }

    private func secondary(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: perform).schoolAction(.secondary)
    }

    private func link(_ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).underline().font(DeskStyle.compactAction)
                .foregroundStyle(FRBStyle.blue)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(SchoolPressStyle())
    }

    @ViewBuilder private var feedback: some View {
        if !information.isEmpty {
            Label(information, systemImage: "checkmark.circle.fill")
                .font(.callout).foregroundStyle(FRBStyle.success)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(FRBStyle.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder private var entry: some View {
        switch page {
        case .login:
            AccessPage(title: "Accedi a FRB", detail: "Usa le tue credenziali FRB. Potrai collegare Gmail dopo l’accesso.", illustration: .identity) {
                if account.sessionInterrupted {
                    Label("Sessione interrotta. Accedi di nuovo per verificare lo stato del tuo account.",
                          systemImage: "lock.circle.fill")
                        .font(.callout).foregroundStyle(FRBStyle.heading)
                }
                feedback
                emailField
                VStack(alignment: .leading, spacing: 4) {
                    AccessField(title: "Password", focused: focus == .password) {
                        PasswordField(label: "Password", text: $password, hint: "Inserisci la password")
                            .focused($focus, equals: .password).submitLabel(.go).onSubmit { signIn() }
                    }
                    link("Password dimenticata?") { changePage(.forgot) }
                }
                action("Accedi", symbol: "arrow.right", disabled: !emailValid || password.isEmpty, perform: signIn)
                VStack(spacing: 12) {
                    Text("Non hai un account?").font(.callout).foregroundStyle(AccessStyle.subdued)
                    secondary("Crea account", symbol: "person.badge.plus") { changePage(.create) }
                        .accessibilityIdentifier("frb.create")
                }.padding(.top, 8)
            }
        case .create:
            AccessPage(title: "Crea account", detail: "Inserisci i tuoi dati e scegli una password.",
                       step: 1, back: { account.draft = RegistrationData(); changePage(.login) }) {
                names
                emailField
                newPassword
                action("Continua", symbol: "arrow.right", disabled: !matches || !emailValid || !account.draft.validNames) {
                    changePage(.school)
                }
            }
        case .school:
            AccessPage(title: "La tua scuola", detail: "Scegli il tuo ruolo e completa i dati scolastici.",
                       step: 2, backTitle: "Indietro", back: { changePage(.create) }) {
                schoolFields
                action("Crea account", symbol: "person.badge.plus", disabled: !account.draft.valid || !matches || !emailValid) {
                    account.run { try await account.login(address, password, create: true) }
                }
            }
        case .forgot:
            AccessPage(title: "Password dimenticata", detail: "Inserisci l’email del tuo account FRB. Ti invieremo un link per scegliere una nuova password.",
                       illustration: .recovery, back: { changePage(.login) }) {
                emailField
                action("Invia link", symbol: "paperplane", disabled: !emailValid, perform: sendLink)
                link("Ho già il link") { changePage(.reset) }
                    .frame(maxWidth: .infinity)
            }
        case .reset:
            AccessPage(title: "Reimposta password", detail: "Incolla il link ricevuto per email e scegli una nuova password.",
                       illustration: .password, back: { changePage(.login) }) {
                feedback
                AccessField(title: "Link ricevuto per email", focused: focus == .link,
                            problem: resetLink.isEmpty || RecoveryLink.code(in: resetLink) != nil ? nil : "Incolla il link completo per reimpostare la password.") {
                    TextField("Link ricevuto per email", text: $resetLink, prompt: Text("https://…").foregroundColor(AccessStyle.subdued))
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .privacySensitive().focused($focus, equals: .link).submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                newPassword
                action("Salva la nuova password", symbol: "checkmark", disabled: !matches || RecoveryLink.code(in: resetLink) == nil,
                       perform: resetPassword)
                link("Richiedi un altro link") { changePage(.forgot) }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func signIn() {
        guard emailValid, !password.isEmpty else { return }
        account.run { try await account.login(address, password, create: false) }
    }

    private func sendLink() {
        guard emailValid else { return }
        account.run {
            guard !CloudSettings.formTest else { return }
            try await Auth.auth().sendPasswordReset(withEmail: address)
            changePage(.reset)
            information = "Se l’account esiste, troverai un link nella posta in arrivo. Controlla anche lo spam."
        }
    }

    private func resetPassword() {
        guard matches, let code = RecoveryLink.code(in: resetLink) else { return }
        account.run {
            guard !CloudSettings.formTest else { return }
            do {
                _ = try await Auth.auth().verifyPasswordResetCode(code)
                try await Auth.auth().confirmPasswordReset(withCode: code, newPassword: password)
            } catch {
                throw FRBError("Non è stato possibile aggiornare la password. Controlla la connessione o richiedi un nuovo link se è scaduto.")
            }
            changePage(.login)
            information = "Password aggiornata. Accedi con la nuova password."
        }
    }

    private var emailField: some View {
        AccessField(title: "Indirizzo email", focused: focus == .email,
                    problem: email.isEmpty || emailValid || focus == .email ? nil : "Inserisci un indirizzo email valido.") {
            TextField("Indirizzo email", text: $email, prompt: Text("nome@esempio.it").foregroundColor(AccessStyle.subdued))
                .accessibilityIdentifier("frb.email")
                .keyboardType(.emailAddress).textContentType(.username)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($focus, equals: .email).submitLabel(page == .forgot ? .send : .next)
                .onSubmit { if page == .forgot { sendLink() } else { focus = .password } }
        }
    }

    private var newPassword: some View {
        let rules = PasswordRequirements(password)
        return VStack(alignment: .leading, spacing: 12) {
            AccessField(title: "Nuova password", focused: focus == .password) {
                PasswordField(label: "Nuova password", text: $password, new: true, hint: "Scegli una password")
                    .focused($focus, equals: .password).submitLabel(.next)
                    .onSubmit { focus = .repeated }
            }
            VStack(alignment: .leading, spacing: 5) {
                requirement(password.count > 4096 ? "Massimo 4096 caratteri" : "Almeno 12 caratteri", rules.length)
                requirement("Una maiuscola e una minuscola", rules.uppercase && rules.lowercase)
                requirement("Un numero", rules.digit)
            }
            AccessField(title: "Conferma password", focused: focus == .repeated,
                        problem: repeated.isEmpty || password == repeated ? nil : "Le password non coincidono.") {
                PasswordField(label: "Conferma password", text: $repeated, new: true, hint: "Ripeti la password")
                    .focused($focus, equals: .repeated).submitLabel(.done).onSubmit { focus = nil }
            }
        }
    }

    private func requirement(_ title: String, _ met: Bool) -> some View {
        Label(title, systemImage: met ? "checkmark.circle.fill" : "circle")
            .font(.footnote).foregroundStyle(met ? FRBStyle.success : FRBStyle.heading)
            .accessibilityValue(met ? "Requisito soddisfatto" : "Da completare")
    }

    @ViewBuilder private var authenticated: some View {
        switch stage {
        case .verify:
            AccessPage(title: "Verifica la tua email", detail: "Apri il link ricevuto e poi torna in FRB.", illustration: .verification) {
                Label(account.address, systemImage: "envelope").font(.headline)
                feedback
                action("Ho verificato l’email", symbol: "checkmark") {
                    account.run { try await account.verify() }
                }
                secondary("Invia un altro link", symbol: "envelope") {
                    account.run {
                        guard Date.now >= resendAfter else { throw FRBError("Attendi un minuto prima di chiedere un altro link.") }
                        try await Auth.auth().currentUser?.sendEmailVerification()
                        resendAfter = .now.addingTimeInterval(60)
                        information = "Nuovo link inviato."
                    }
                }
                signOut
            }
        case .migration:
            AccessPage(title: "Archivio sul dispositivo", detail: account.address) {
                Text("Collega il vecchio profilo e i suoi dati solo se sono tuoi. Non verranno caricati su Firebase. L’associazione è esclusiva e richiede lo sblocco del dispositivo.")
                action("Collega il mio archivio", symbol: "link") { account.run { try await account.chooseArchive(true) } }
                secondary("Inizia con un archivio separato", symbol: "folder.badge.plus") {
                    account.run { try await account.chooseArchive(false) }
                }
                signOut
            }
        case .maintenance:
            AccessPage(title: account.status?.portal?.heading ?? "Manutenzione",
                       detail: account.status?.portal?.message ?? "Il servizio è temporaneamente indisponibile.") {
                if let options = account.status?.portal {
                    if !options.restricted.isEmpty { Text(options.restricted) }
                    if options.end > 0 { Text(Date(timeIntervalSince1970: Double(options.end) / 1000), format: .dateTime) }
                }
                refresh
                signOut
            }
        case .retry:
            AccessPage(title: "Verifica dell’accesso", detail: "Aggiorna lo stato dell’account per aprire il tuo profilo.") {
                refresh
                signOut
            }
        case .complete:
            AccessPage(title: "Completa la registrazione", detail: account.address) {
                names
                schoolFields
                let unavailable = account.status?.portal?.allows(account.draft.role) == false || account.status?.readOnly == true
                if unavailable { Text("Registrazioni temporaneamente sospese per questo ruolo.") }
                action(account.draft.role == .student ? "Attiva account" : "Invia richiesta", symbol: "checkmark",
                       disabled: !account.draft.valid || unavailable) {
                    account.run { try await account.change("apply", account.draft.payload); editing = false }
                }
                signOut
            }
        case .suspended:
            if let user = account.user { suspension(user.reason, user: user) }
        case .profile:
            if let user = account.user { profile(user) }
        }
    }

    fileprivate func suspension(_ reason: String, user: SchoolUser? = nil) -> some View {
        AccessPage(title: "Account sospeso", detail: "L’accesso ai servizi FRB è temporaneamente bloccato.",
                   illustration: .suspended) {
            SuspensionNotice(reason: reason)
            if let user {
                VStack(alignment: .leading, spacing: 5) {
                    Text(user.name + " · " + user.displayRole.label).font(.headline)
                    Text(user.email).font(.callout)
                    if !user.section.isEmpty { Text([user.site, user.section, user.track].joined(separator: " · ")) }
                }
            }
            Text("Per chiarimenti contatta l’amministratore FRB. Dopo la riattivazione aggiorna lo stato e accedi di nuovo.")
                .font(.callout).foregroundStyle(AccessStyle.subdued)
            refresh
            if user != nil { manageAccount }
            signOut
        }
    }

    private func profile(_ user: SchoolUser) -> some View {
        AccessPage(title: user.label, detail: user.name + " · " + user.displayRole.label) {
            if !user.reason.isEmpty { Text(user.reason) }
            Label(user.email, systemImage: "envelope").font(.callout)
            if CloudSettings.emulator {
                Text("UID di prova").font(.caption).foregroundStyle(.secondary)
                Text(user.id).font(.footnote.monospaced()).textSelection(.enabled)
            }
            if !user.section.isEmpty { Text([user.site, user.section, user.track].joined(separator: " · ")) }
            if ["correction", "rejected"].contains(user.state) {
                action("Correggi e reinvia", symbol: "paperplane") { account.draft.load(user); editing = true }
            }
            refresh
            if user.state != "deleted" {
                NavigationLink("Notifiche (\(account.unread))") { SchoolInbox() }
                Link("Circolari pubbliche", destination: URL(string: "https://www.isfrancescoredi.edu.it/circolare/")!)
            }
            manageAccount
            signOut
        }
    }

    private var manageAccount: some View {
        NavigationLink { AccountControls() } label: {
            Label("Gestisci account", systemImage: "person.crop.circle")
        }.schoolAction(.secondary)
    }

    private var refresh: some View {
        action("Aggiorna stato", symbol: "arrow.clockwise") { account.run { try await account.refresh() } }
    }

    private var signOut: some View {
        Button("Disconnetti", systemImage: "rectangle.portrait.and.arrow.right") {
            account.run {
                signingOut = true
                defer { signingOut = false }
                await account.logout()
            }
        }
        .schoolAction(.compact)
    }

    private func name(_ title: String, _ text: Binding<String>, _ field: Field) -> some View {
        let invalid = !text.wrappedValue.isEmpty && !RegistrationData.validName(text.wrappedValue)
        return AccessField(title: title, focused: focus == field,
                           problem: invalid ? "Inserisci da 1 a 80 caratteri." : nil) {
            TextField(title, text: text, prompt: Text(field == .first ? "Il tuo nome" : "Il tuo cognome").foregroundColor(AccessStyle.subdued))
                .accessibilityLabel(title)
                .accessibilityIdentifier(title)
                .textContentType(field == .first ? .givenName : .familyName)
                .textInputAutocapitalization(.words).autocorrectionDisabled()
                .focused($focus, equals: field)
                .submitLabel(field == .last && account.signedIn ? .done : .next)
                .onSubmit { focus = field == .first ? .last : account.signedIn ? nil : .email }
        }
    }

    @ViewBuilder private var names: some View {
        name("Nome", $account.draft.first, .first)
        name("Cognome", $account.draft.last, .last)
    }

    private var schoolFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            rolePicker
            selection("Sede", value: $account.draft.site,
                      placeholder: account.draft.role == .teacher ? "Facoltativa" : "Scegli una sede",
                      options: SchoolSite.allCases.map(\.rawValue))
            if account.draft.role != .teacher {
                AccessField(title: "Classe", focused: focus == .section,
                            problem: account.draft.section.isEmpty || account.draft.validSection || focus == .section
                                ? nil : "Indica l’anno e la sezione, ad esempio 3C.") {
                    TextField("Classe", text: $account.draft.section, prompt: Text("Es. 3C").foregroundColor(AccessStyle.subdued))
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($focus, equals: .section).submitLabel(.done).onSubmit { focus = nil }
                }
                selection("Indirizzo di studi", value: $account.draft.track,
                          placeholder: "Scegli indirizzo", options: StudyTrack.allCases.map(\.rawValue))
            }
            NavigationLink { PrivacyNotice() } label: {
                Label("Leggi l’informativa", systemImage: "doc.text").frame(minHeight: 44)
            }
            Toggle("Ho letto l’informativa sulla privacy", isOn: $account.draft.accepted)
                .font(.callout).tint(FRBStyle.action)
        }
    }

    private var rolePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ruolo richiesto").font(.headline).foregroundStyle(FRBStyle.heading)
            ForEach(SchoolRole.publicChoices, id: \.self) { role in
                let selected = account.draft.role == role
                Button {
                    focus = nil
                    account.draft.role = role
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(FRBStyle.blue).accessibilityHidden(true)
                        Text(role.label).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(FRBStyle.heading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SchoolPressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Text(account.draft.role == .student
                 ? "Puoi accedere subito dopo la verifica dell’email."
                 : "Dopo la verifica dell’email il ruolo richiede l’approvazione dell’amministratore.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func selection(_ title: String, value: Binding<String>,
                           placeholder: String, options: [String]) -> some View {
        AccessField(title: title) {
            Menu {
                Picker(title, selection: value) {
                    Text(placeholder).tag("")
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
            } label: {
                HStack {
                    Text(value.wrappedValue.isEmpty ? placeholder : value.wrappedValue).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(title).accessibilityValue(value.wrappedValue.isEmpty ? placeholder : value.wrappedValue)
        }
    }
}

private struct SuspensionNotice: View {
    let reason: String

    var body: some View {
        let message = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            Text("Motivo della sospensione").font(.headline).foregroundStyle(FRBStyle.missing)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("frb.suspension")
            Text(message.isEmpty ? "L’amministratore non ha indicato un motivo." : message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(FRBStyle.missing.opacity(0.08))
        .overlay(alignment: .leading) { Rectangle().fill(FRBStyle.missing).frame(width: 4) }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct AccessExample: View {
    let screen: String
    @StateObject private var account: CloudAccount = {
        let value = CloudAccount()
        value.ready = true
        return value
    }()

    var body: some View {
        if screen == "suspended" {
            CloudAccess(account: account)
                .suspension("La classe indicata non corrisponde a quella registrata dalla scuola.")
                .allowsHitTesting(false)
        } else {
            CloudAccess(account: account, page: CloudAccess.Page(rawValue: screen) ?? .login)
                .preferredColorScheme(screen == "dark" ? .dark : nil)
        }
    }
}

#Preview("Accesso") { NavigationStack { AccessExample(screen: "login") } }
#Preview("Accesso scuro") { NavigationStack { AccessExample(screen: "dark") } }
#Preview("Registrazione") { NavigationStack { AccessExample(screen: "create") } }
#Preview("Scuola") { NavigationStack { AccessExample(screen: "school") } }
#Preview("Recupero") { NavigationStack { AccessExample(screen: "forgot") } }
#Preview("Nuova password") { NavigationStack { AccessExample(screen: "reset") } }
#Preview("Sospensione") { NavigationStack { AccessExample(screen: "suspended") } }
#Preview("Connessione") { SchoolCover(message: "Verifica dell’accesso in corso…") }
#endif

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
                    HStack { SchoolAvatar(user:user, size:48); Text(user.email) }
                    Text(user.displayRole.label)
                    if user.state == "active" {
                        TextField("Nome",text:$first)
                        TextField("Cognome",text:$last)
                        Button("Aggiorna i dati dell’account") {
                            account.run { try await account.change("rename",["first":first,"last":last]) }
                        }.schoolAction()
                    }
                    if user.state != "deleted" {
                        Button("Esporta dati Firebase") {
                            account.run { output = DataExport(try await account.request("export")); exporting = true }
                        }.schoolAction(.secondary)
                    }
                    Text("Il file JSON è in chiaro e include l’eventuale foto dell’account attivo. Esporta i dati locali separatamente da Archivio ed esportazione.").font(.footnote)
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
                    }.schoolAction().disabled(password.isEmpty || !CloudAccount.strong(newPassword) || newPassword != repeatPassword)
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
