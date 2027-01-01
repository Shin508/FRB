import SwiftUI
import PhotosUI
import SwiftData
import LocalAuthentication

struct ProfileLink: View {
    @EnvironmentObject private var session: AccountSession
    var showName = false

    var body: some View {
        if case .active(let account) = session.state {
            NavigationLink {
                AccountForm(account: account)
            } label: {
                HStack(spacing: 12) {
                    Avatar(details: account.details, size: 34)
                    if showName {
                        VStack(alignment: .leading) {
                            Text(account.details.firstName + " " + account.details.lastName)
                            Text(account.details.schoolLabel.isEmpty ? "Profilo" : "Profilo · " + account.details.schoolLabel).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .accessibilityLabel("Il mio profilo")
            .accessibilityIdentifier("openProfile")
        }
    }
}

private struct Avatar: View {
    let details: ProfileDetails
    let size: CGFloat

    var body: some View {
        ZStack {
            if let data = details.photo, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                FRBStyle.banner
                if details.initials.isEmpty {
                    Image(systemName: "person.fill").font(.system(size: size * 0.43))
                } else {
                    Text(details.initials)
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct SchoolAvatar: View {
    let user: SchoolUser
    let size: CGFloat
    @State private var photo: Data?

    var body: some View {
        Avatar(details: ProfileDetails(firstName: user.first, lastName: user.last, photo: photo), size: size)
            .task(id: user.id + "/" + (user.photoVersion ?? "")) {
                photo = nil
                guard let version = user.photoVersion, !version.isEmpty else { return }
                let result = try? await SchoolStore.photo(uid: user.id, version: version)
                if !Task.isCancelled { photo = result }
            }
    }
}

enum ProfileField: String, CaseIterable, Identifiable {
    case first = "Nome", last = "Cognome", email = "Email"
    case section = "Classe", track = "Indirizzo di studi", site = "Sede"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .first: "person"
        case .last: "person.text.rectangle"
        case .email: "envelope"
        case .section: "graduationcap"
        case .track: "book.closed"
        case .site: "mappin.and.ellipse"
        }
    }

    var choices: [String] {
        switch self {
        case .site: SchoolSite.allCases.map(\.rawValue)
        case .track: StudyTrack.allCases.map(\.rawValue)
        default: []
        }
    }

    func normalized(_ input: String) -> String {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .section: return clean.uppercased()
        case .email: return clean.lowercased()
        default: return clean
        }
    }

    func issue(_ value: String, current: String) -> String? {
        let clean = normalized(value)
        guard clean.utf8.count <= 512 else { return "Il valore è troppo lungo." }
        guard !clean.isEmpty else { return "Indica il nuovo valore." }
        guard clean != normalized(current) else { return "Questo valore è già nel profilo." }
        switch self {
        case .email:
            return LocalAccount.validEmail(clean) ? nil : "Inserisci un indirizzo email valido."
        case .section:
            return RegistrationData(section: clean).validSection ? nil : "Indica anno e sezione, ad esempio 3C."
        case .first, .last:
            return clean.count <= 80 && clean.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
                ? nil : "Usa una sola riga di massimo 80 caratteri."
        case .track, .site:
            return choices.contains(clean) ? nil : "Scegli una delle opzioni disponibili."
        }
    }

    func message(value: String, reason: String, current: String) -> String? {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard issue(value, current: current) == nil, !why.isEmpty, why.unicodeScalars.count <= 800 else { return nil }
        return "Richiesta di modifica del profilo\nCampo: \(rawValue)\nNuovo valore: \(normalized(value))\nMotivazione: \(why)"
    }
}

struct ProfileIdentity {
    let uid: String?
    let version: Int?
    let values: [ProfileField: String]

    init(user: SchoolUser? = nil, local: LocalAccount? = nil) {
        uid = user?.id
        version = user?.version
        if let user {
            let groups = user.groups.map { $0.components(separatedBy: "|") }.filter { $0.count == 3 }
            func display(_ value: String, _ index: Int) -> String {
                guard value.isEmpty, user.role == .teacher else { return value }
                return Set(groups.map { $0[index] }).sorted().joined(separator: ", ")
            }
            values = [.first: user.first, .last: user.last, .email: user.email,
                      .section: display(user.section, 1), .track: display(user.track, 2), .site: display(user.site, 0)]
        } else {
            let details = local?.details ?? ProfileDetails()
            let student = StudentClass(details.schoolClass, site: details.site)
            values = [.first: details.firstName, .last: details.lastName, .email: local?.email ?? "",
                      .section: student?.code ?? details.schoolClass, .track: student?.track?.rawValue ?? "",
                      .site: student?.site?.rawValue ?? ""]
        }
    }
}

struct ProtectedProfile: View {
    let identity: ProfileIdentity
    @State private var selected: ProfileField?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("I tuoi dati").font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(ProfileField.allCases) { field in
                    let value = identity.values[field] ?? ""
                    if field != .first { Divider().padding(.leading, 50) }
                    Button {
                        selected = field
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: field.symbol).frame(width: 24).foregroundStyle(FRBStyle.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(field.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(value.isEmpty ? "Non indicato" : value)
                                    .font(.body.weight(.medium)).foregroundStyle(FRBStyle.heading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(SchoolPressStyle())
                    .accessibilityLabel(field.rawValue)
                    .accessibilityValue(value.isEmpty ? "Non indicato" : value)
                    .accessibilityHint("Sola lettura. Tocca per richiedere una modifica.")
                    .accessibilityIdentifier("profile." + field.rawValue)
                }
            }
            .background(FRBStyle.surface, in: RoundedRectangle(cornerRadius: 16))
            if identity.uid == nil {
                Text("Per inviare una richiesta serve un account FRB attivo.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Tocca un dato per chiedere una correzione all’amministratore.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $selected) { field in
            ProfileCorrection(identity: identity, field: field)
        }
    }
}

private struct ProfileCorrection: View {
    // Freeze the reviewed revision even if the listener receives an admin edit.
    @State private var identity: ProfileIdentity
    @ObservedObject private var account = CloudAccount.shared
    @Environment(\.dismiss) private var dismiss
    @State private var field: ProfileField
    @State private var detent = PresentationDetent.medium
    @State private var value = ""
    @State private var reason = ""
    @State private var composing = false
    @State private var confirming = false
    @State private var sending = false
    @State private var sent = false
    @State private var error = ""
    @State private var requestID = UUID().uuidString

    init(identity: ProfileIdentity, field: ProfileField) {
        _identity = State(initialValue: identity)
        _field = State(initialValue: field)
    }

    private var current: String { identity.values[field] ?? "" }
    private var message: String? { field.message(value: value, reason: reason, current: current) }

    var body: some View {
        NavigationStack {
            if sent {
                VStack(spacing: 18) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(FRBStyle.success)
                    Text("Richiesta inviata").font(DeskStyle.title)
                    Text("L’amministratore esaminerà la modifica. Trovi lo stato e la risposta in Scuola → Segnalazioni e assistenza.")
                    Button("Fine") { dismiss() }.schoolAction()
                }.multilineTextAlignment(.center).padding(24)
            } else if composing {
                editor
            } else {
                warning
            }
        }
        .interactiveDismissDisabled(sending)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onAppear { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    private var warning: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Attenzione!", systemImage: "exclamationmark.triangle.fill")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Solo l’amministratore può modificare i tuoi dati personali.").font(.headline)
                    Text("Conferma per indicare il dato da correggere, il nuovo valore e il motivo. Potrai controllare la richiesta prima di inviarla all’amministratore.")
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
                .background(Color(red: 0.69, green: 0.045, blue: 0.13).gradient, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityIdentifier("profile.warning")
                Button("Conferma") { detent = .large; composing = true }
                    .schoolAction().accessibilityIdentifier("profile.continue")
                Button("Annulla", role: .cancel) { dismiss() }.frame(minHeight: 44)
            }.padding(20)
        }
    }

    private var editor: some View {
        Form {
            Section("Quale dato vuoi modificare?") {
                Picker("Campo", selection: $field) {
                    ForEach(ProfileField.allCases) { Text($0.rawValue).tag($0) }
                }.onChange(of: field) { _, _ in value = ""; error = "" }
                LabeledContent("Valore attuale", value: current.isEmpty ? "Non indicato" : current)
                if field.choices.isEmpty {
                    TextField("Nuovo valore", text: $value)
                        .keyboardType(field == .email ? .emailAddress : .default)
                        .textInputAutocapitalization(field == .email ? .never : (field == .section ? .characters : .words))
                        .autocorrectionDisabled().accessibilityIdentifier("profile.value")
                } else {
                    Picker("Nuovo valore", selection: $value) {
                        Text("Scegli").tag("")
                        ForEach(field.choices.filter { $0 != current }, id: \.self) { Text($0).tag($0) }
                    }
                }
                if field == .email {
                    Text("Dopo la modifica dovrai accedere con il nuovo indirizzo e verificarlo.").font(.footnote).foregroundStyle(.secondary)
                }
                if !value.isEmpty, let issue = field.issue(value, current: current) {
                    Text(issue).font(.footnote).foregroundStyle(FRBStyle.missing)
                }
            }
            Section {
                TextField("Motivazione", text: $reason, axis: .vertical)
                    .lineLimit(2...5).accessibilityIdentifier("profile.reason")
            } footer: {
                Text("Spiega il motivo senza inserire password o dati di altre persone. \(reason.unicodeScalars.count)/800")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(FRBStyle.missing) }
                Button(sending ? "Invio in corso…" : "Invia") { confirming = true }
                    .schoolAction().disabled(message == nil || reason.unicodeScalars.count > 800)
                    .accessibilityIdentifier("profile.send")
            }.padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
        }
        .disabled(sending)
        .navigationTitle("Richiedi modifica").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annulla") { dismiss() }.disabled(sending)
            }
        }
        .alert("Inviare la richiesta?", isPresented: $confirming) {
            Button("Torna al modulo", role: .cancel) {}
            Button("Conferma e invia", role: .destructive) { submit() }
        } message: {
            Text("\(field.rawValue) → \(field.normalized(value))\n\nL’amministratore riceverà il nuovo valore e la motivazione insieme al tuo identificativo. Il profilo resterà invariato fino alla sua decisione.")
        }
    }

    private func submit() {
        guard !sending, !sent, let message = self.message else { return }
        guard let uid = identity.uid, let version = identity.version,
              account.user?.id == uid, account.school != nil, account.user?.state == "active" else {
            error = "Per inviare una richiesta devi accedere con un account FRB attivo."
            return
        }
        guard !account.offline, account.status?.readOnly != true, account.status?.portal?.support != false else {
            error = "Invio non disponibile. Controlla la connessione o riprova più tardi."
            return
        }
        error = ""
        sending = true
        Task {
            defer { sending = false }
            do {
                try await SchoolStore.submitCorrection(uid: uid, version: version, message: message, id: requestID)
                guard account.user?.id == uid else { return }
                sent = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch let problem as FRBError {
                error = problem.localizedDescription
            } catch {
                self.error = "Invio non confermato. Controlla le tue segnalazioni prima di riprovare."
            }
        }
    }
}

struct AccountForm: View {
    private enum Field { case email, firstName, lastName, schoolClass }

    let account: LocalAccount?
    @EnvironmentObject private var session: AccountSession
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var details: ProfileDetails
    @State private var selection: PhotosPickerItem?
    @State private var attempted = false
    @State private var error = ""
    @State private var confirmExit = false
    @State private var deleting = false
    @State private var remotePending = false
    @State private var recovering = false
    @Environment(\.modelContext) private var db
    @EnvironmentObject private var agenda: Agenda
    @State private var cropPhoto: ProfilePhoto?
    @ObservedObject private var cloud = CloudAccount.shared
    @State private var photoEdited = false
    @State private var originalVersion: String?
    @State private var savingPhoto = false
    private var connected: Bool { cloud.school?.session === session }
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var schoolStep = false
    @State private var appeared = false
    private var still: Bool { reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var firstStep: Bool { account == nil && !schoolStep }

    init(account: LocalAccount?) {
        self.account = account
        _email = State(initialValue: account?.email ?? "")
        _details = State(initialValue: account?.details ?? ProfileDetails())
    }

    private var invalidEmail: Bool {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return !address.isEmpty && !LocalAccount.validEmail(address)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if account == nil { heading }
                photoPicker
                    .opacity(appeared ? 1 : 0)
                    .offset(y:appeared || still ? 0 : 8)
                    .animation(FRBStyle.arrival.delay(0.05),value:appeared)
                VStack(alignment:.leading, spacing:18) {
                    if let account {
                        ProtectedProfile(identity: ProfileIdentity(user: connected ? cloud.user : nil, local: session.profile ?? account))
                        management
                    } else if firstStep {
                        personalFields
                    } else {
                        schoolFields
                    }
                }
                .id(schoolStep)
                .transition(pageTransition)
                .opacity(appeared ? 1 : 0)
                .offset(y:appeared || still ? 0 : 10)
                .animation(FRBStyle.arrival.delay(0.10),value:appeared)
            }
            .padding(20).frame(maxWidth:560).frame(maxWidth:.infinity)
        }
        .background(FRBStyle.canvas.ignoresSafeArea())
        .safeAreaInset(edge:.bottom, spacing:0) { actions }
        .onAppear { appeared = true }
        .navigationBarBackButtonHidden(deleting || savingPhoto)
        .disabled(deleting || recovering || savingPhoto)
        .onChange(of: session.profile?.photoVersion) { _, _ in
            if !photoEdited { details.photo = session.profile?.details.photo }
        }
        .confirmationDialog("Revoca sul server non confermata", isPresented: $remotePending, titleVisibility: .visible) {
            Button("Elimina solo dal dispositivo", role: .destructive) { deleteProfile(localOnly: true) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Riprova con il servizio disponibile. Se elimini ora, dovrai rimuovere l’iscrizione sul server separatamente.")
        }
        .overlay { if deleting { ProgressView("Eliminazione…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .sheet(item: $cropPhoto) { photo in
            PhotoCropEditor(photo: photo) { editPhoto($0) }
        }
        .tint(FRBStyle.blue)
        .frbNavigation("Il mio profilo")
        .alert("Account", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button("OK") { error = "" }
        } message: { Text(error) }
    }

    private var pageTransition: AnyTransition {
        guard !still else { return .opacity }
        let offset: CGFloat = schoolStep ? 24 : -24
        return .asymmetric(insertion:.offset(x:offset).combined(with:.opacity),
                           removal:.offset(x:-offset).combined(with:.opacity))
    }

    private var heading: some View {
        VStack(alignment:.leading,spacing:14) {
            ViewThatFits(in:.horizontal) {
                HStack {
                    SchoolTitle(title:"Francesco Redi").fixedSize()
                    Spacer()
                    counter.fixedSize()
                }
                VStack(alignment:.leading,spacing:8) { SchoolTitle(title:"Francesco Redi"); counter }
            }
            HStack(spacing:6) {
                Capsule().fill(FRBStyle.blue)
                Capsule().fill(schoolStep ? FRBStyle.blue : FRBStyle.line)
            }.frame(height:4).accessibilityHidden(true)
            Text(firstStep ? "Crea il tuo profilo" : "La tua scuola")
                .font(.largeTitle.bold()).foregroundStyle(FRBStyle.heading)
                .accessibilityAddTraits(.isHeader)
                .contentTransition(.opacity)
        }
        .opacity(appeared ? 1 : 0)
        .animation(FRBStyle.arrival,value:appeared)
    }

    private var counter: some View {
        Text(schoolStep ? "Passaggio 2 di 2" : "Passaggio 1 di 2")
            .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(FRBStyle.blue)
    }

    private var actions: some View {
        HStack(spacing:12) {
            if schoolStep {
                Button {
                    focus = nil
                    withAnimation(still ? nil : FRBStyle.arrival) { schoolStep = false }
                } label: {
                    Image(systemName: "chevron.left").font(.headline)
                }
                .schoolAction(.secondary, expanded: false).accessibilityLabel("Indietro")
            }
            Button(action:submit) {
                HStack(spacing:10) {
                    if savingPhoto {
                        ProgressView().tint(.white)
                        Text("Salvo la foto…")
                    } else if recovering {
                        ProgressView().tint(.white)
                    } else {
                        Text(firstStep ? "Continua" : (account == nil ? "Crea profilo" : (photoEdited ? "Salva foto" : "Fine")))
                        Image(systemName:firstStep ? "arrow.right" : "checkmark").accessibilityHidden(true)
                    }
                }
            }
            .schoolAction()
            .accessibilityIdentifier(firstStep ? "account.next" : "saveAccount")
        }
        .disabled(selection != nil || recovering)
        .padding(.horizontal,20).padding(.vertical,12)
        .frame(maxWidth:560).frame(maxWidth:.infinity).background(.bar)
    }

    private var management: some View {
        VStack(spacing:14) {
            Button("Rivedi il tutorial", systemImage: "play.circle") {
                do { try session.setTutorialStep(0) }
                catch { self.error = error.localizedDescription }
            }
            .disabled(photoEdited || selection != nil)
            if photoEdited {
                Text("Salva o annulla la modifica alla foto prima di rivedere la guida.").font(.footnote).foregroundStyle(.secondary)
            }
            Divider()
            Button("Blocca ed esci", systemImage: "lock") {
                var reason: NSError?
                guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &reason) else {
                    error = "Configura il codice del dispositivo per usare il blocco."
                    return
                }
                NotificationCenter.default.post(name: .lockFRB, object: nil)
            }
            Text("Per rientrare serviranno il codice del dispositivo o la biometria.").font(.footnote)
            if CloudSettings.enabled {
                NavigationLink("Gestisci account FRB") { AccountControls() }
            } else {
                Button("Elimina profilo e dati", systemImage: "trash", role: .destructive) {
                    focus = nil
                    confirmExit = true
                }
                .frame(minHeight: 44)
                .confirmationDialog("Eliminare definitivamente profilo, documenti, chat e dati scolastici?", isPresented: $confirmExit, titleVisibility: .visible) {
                    Button("Elimina tutto", role: .destructive) {
                        deleteProfile()
                    }
                    Button("Annulla", role: .cancel) {}
                } message: {
                    Text("Scollegherai Gmail e le push. Esporta prima i dati da Impostazioni. Restano le copie esportate, i backup, gli elementi Apple e i permessi di sistema. Revoca gli accessi Google e ferma eventuali script separatamente.")
                }
            }
        }.frame(maxWidth:.infinity)
    }

    private var photoPicker: some View {
        var display = session.profile?.details ?? details
        display.photo = details.photo
        let name = [display.trimmed.firstName, display.trimmed.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 18))
        return VStack(spacing: 8) {
            PhotosPicker(selection: $selection, matching: .images) {
                layout {
                    Avatar(details: display, size: 78)
                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").font(.footnote)
                                .foregroundStyle(FRBStyle.blue).frame(width: 28, height: 28)
                                .background(.white, in: Circle())
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name.isEmpty ? "Il tuo profilo" : name)
                            .font(.system(.title3, weight: .bold))
                            .lineLimit(2).minimumScaleFactor(0.8)
                        if !display.schoolLabel.isEmpty {
                            Text(display.schoolLabel).font(.subheadline.weight(.medium))
                        }
                        Text(details.photo == nil ? "Aggiungi foto (facoltativa)" : "Cambia foto")
                            .font(.footnote.weight(.medium)).underline()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(20).foregroundStyle(.white)
                .background {
                    BannerBackground()
                }
            }
            .buttonStyle(SchoolPressStyle())
            .accessibilityLabel(details.photo == nil ? "Aggiungi foto" : "Cambia foto")
            .disabled(selection != nil)
            if let item = selection {
                ProgressView("Preparo la foto…").task(id: item) { await loadPhoto(item) }
            } else if let data = details.photo {
                HStack(spacing: 22) {
                    Button("Ritaglia", systemImage: "crop") {
                        do { cropPhoto = try ProfilePhoto(data: data) }
                        catch { self.error = error.localizedDescription }
                    }
                    Button("Rimuovi foto", role: .destructive) { editPhoto(nil) }
                }.font(.subheadline).frame(minHeight: 44)
            }
            if connected { photoStatus }
        }
    }

    private func editPhoto(_ photo: Data?) {
        if connected && !photoEdited { originalVersion = session.profile?.photoVersion }
        photoEdited = true
        details.photo = photo
    }

    private var photoStatus: some View {
        VStack(spacing: 8) {
            if photoEdited {
                if details.photo != nil {
                    Label("Salva per aggiornare la foto sui tuoi dispositivi.", systemImage: "icloud.and.arrow.up")
                } else {
                    Text("Salva per rimuovere la foto dal profilo.")
                }
                Button("Annulla modifica foto") {
                    details.photo = session.profile?.details.photo
                    photoEdited = false
                }
            } else if cloud.photoUnavailable {
                Text("Impossibile aggiornare la foto dell’account.")
                Button("Riprova") { Task { await cloud.syncPhoto() } }
            } else if details.photo != nil && session.profile?.photoVersion == nil {
                Text("Questa foto è solo su questo dispositivo.")
                Button("Usa come foto dell’account") { editPhoto(details.photo) }
            }
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        defer { if selection == item { selection = nil } }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw FRBError("Foto non disponibile.")
            }
            try Task.checkCancellation()
            cropPhoto = try ProfilePhoto(data: data)
        } catch {
            if !Task.isCancelled { self.error = "Non riesco a caricare la foto. Riprova o scegli un’altra immagine." }
        }
    }

    private var personalFields: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("I tuoi dati").font(.headline).foregroundStyle(FRBStyle.heading).accessibilityAddTraits(.isHeader)
            field("Nome o alias", symbol:"person", prompt:"Il tuo nome", value:$details.firstName, id:.firstName, next:.lastName)
                .textContentType(.givenName)
            field("Cognome facoltativo", symbol:"person.text.rectangle", prompt:"Il tuo cognome", value:$details.lastName, id:.lastName, next:.email)
                .textContentType(.familyName)
            field("Email facoltativa", symbol:"envelope", prompt:"nome@scuola.it", value:$email, id:.email, next:nil)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
            if invalidEmail && (attempted || (!email.isEmpty && focus != .email)) {
                Text("Inserisci un indirizzo email valido.").font(.footnote).foregroundStyle(FRBStyle.missing)
            }
            Label("Basta un nome o un alias. Il profilo resta sul dispositivo. Potrai collegare Gmail separatamente.",
                  systemImage:"lock.fill").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var schoolFields: some View {
        let student = StudentClass(details.schoolClass)
        return VStack(alignment:.leading,spacing:12) {
            Text("Classe e indirizzo").font(.headline).foregroundStyle(FRBStyle.heading).accessibilityAddTraits(.isHeader)
            field("Classe e indirizzo facoltativi", symbol:"graduationcap", prompt:"Es. 3C Informatica", value:$details.schoolClass, id:.schoolClass, next:nil)
            if let student {
                Label("Filtro circolari · " + student.label,systemImage:"checkmark.circle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(FRBStyle.success)
                    .accessibilityIdentifier("account.recognized")
                if student.track == nil {
                    Text("Aggiungi l’indirizzo per distinguere le classi con la stessa sezione.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("Scrivi la classe, per esempio 3C o terza C. Puoi digitare anche l’indirizzo o sceglierlo qui sotto.")
                    .font(.footnote).foregroundStyle(details.trimmed.schoolClass.isEmpty ? Color.secondary : FRBStyle.missing)
            }
            if student != nil || details.trimmed.schoolClass.isEmpty {
                Menu {
                    ForEach(StudyTrack.allCases,id:\.self) { option in
                        Button {
                            focus = nil
                            if details.site == nil { details.site = student?.site }
                            details.schoolClass = [student?.code ?? "", option.rawValue]
                                .filter { !$0.isEmpty }.joined(separator:" ")
                        } label: {
                            if student?.track == option { Label(option.rawValue,systemImage:"checkmark") }
                            else { Text(option.rawValue) }
                        }
                    }
                    if student?.track != nil {
                        Button("Rimuovi indirizzo") {
                            if details.site == nil { details.site = student?.site }
                            details.schoolClass = student?.code ?? ""
                        }
                    }
                } label: {
                    Label(student?.track == nil ? "Scegli indirizzo" : "Cambia indirizzo",systemImage:"book.closed")
                        .font(.subheadline.weight(.semibold)).frame(minHeight:44)
                }
                .accessibilityIdentifier("account.track")
            }
            SiteSelection(site:$details.site)
            Label("FRB controlla le ultime 20 circolari e poi le precedenti. Con gli aggiornamenti automatici scarica i testi dell’anno su Wi-Fi.",
                  systemImage:"doc.text.magnifyingglass")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, symbol: String, prompt: String, value: Binding<String>, id: Field, next: Field?) -> some View {
        let missing = id == .firstName && attempted && value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let invalid = id == .email && invalidEmail && (attempted || (!email.isEmpty && focus != .email))
        let accent: Color = missing || invalid ? FRBStyle.missing : FRBStyle.blue
        return HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 26).foregroundStyle(accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(focus == id ? accent : .secondary)
                TextField(title, text: value, prompt: Text(prompt))
                    .accessibilityIdentifier("account.\(id)")
                    .focused($focus, equals: id)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(id == .email ? .never : (id == .schoolClass ? .characters : .words))
                    .submitLabel(next == nil ? .done : .next)
                    .onSubmit { focus = next }
                if missing && id != .email {
                    Text("Campo obbligatorio").font(.footnote).foregroundStyle(.red)
                }
            }
            if id == .email && !email.isEmpty && !invalidEmail {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Formato valido")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(FRBStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(focus == id || missing || invalid ? accent : FRBStyle.line, lineWidth: focus == id ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle()).onTapGesture { focus = id }
    }

    private func deleteProfile(localOnly: Bool = false) {
        deleting = true
        Task {
            defer { deleting = false }
            do { try await session.deleteLocalData(db, agenda: agenda, localOnly: localOnly) }
            catch AccountSession.RemovalError.remotePending { remotePending = true }
            catch { self.error = error.localizedDescription }
        }
    }

    private func submit() {
        if account != nil {
            guard photoEdited else { dismiss(); return }
            if connected && (details.photo != nil || !(originalVersion ?? "").isEmpty) {
                savingPhoto = true
                Task {
                    defer { savingPhoto = false }
                    do {
                        try await cloud.savePhoto(details.photo, expected: originalVersion, session: session)
                        if connected { dismiss() }
                    } catch is CancellationError {
                    } catch { self.error = error.localizedDescription }
                }
            } else if !CloudSettings.enabled || (connected && session.profile?.photoVersion == originalVersion) {
                // A local photo or a pre-sync crop can be removed without touching identity.
                do { try session.applyLocalPhoto(details.photo); dismiss() }
                catch { self.error = error.localizedDescription }
            } else {
                error = "Il profilo è cambiato. Riaprilo prima di salvare la foto."
            }
            return
        }
        attempted = true
        let clean = details.trimmed
        if clean.firstName.isEmpty { focus = .firstName; return }
        if invalidEmail { focus = .email; return }
        focus = nil
        do {
            if firstStep {
                var identity = clean
                identity.schoolClass = ""
                _ = try identity.validated()
                withAnimation(still ? nil : FRBStyle.arrival) { schoolStep = true }
                return
            }
            if account == nil {
                // Previous releases could remove only the profile, leaving private records behind.
                if try LocalData.hasPrivateArchive(db) {
                    recovering = true
                    Task {
                        defer { recovering = false }
                        do {
                            guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                localizedReason: "Collega al profilo i dati FRB già presenti su questo dispositivo") else { return }
                            if FRBSpace.defaults.object(forKey: "retain") == nil {
                                FRBSpace.defaults.set(7, forKey: "retain")
                            }
                            try session.register(email: email, details: details)
                        } catch { self.error = error.localizedDescription }
                    }
                } else {
                    try session.register(email: email, details: details)
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}

private struct SiteSelection: View {
    @Binding var site: SchoolSite?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Sede").font(.headline).foregroundStyle(FRBStyle.heading).accessibilityAddTraits(.isHeader)
                Text("Facoltativa").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.top,6)
            VStack(spacing:0) {
                ForEach(SchoolSite.allCases,id:\.self) { option in
                    let selected = site == option
                    if option != .belpasso { Divider().padding(.leading,50) }
                    Button {
                        let still = reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
                        withAnimation(still ? nil : FRBStyle.arrival) { site = selected ? nil : option }
                    } label: {
                        HStack(spacing:14) {
                            Image(systemName:"mappin.and.ellipse").frame(width:22).foregroundStyle(FRBStyle.blue)
                            Text(option.rawValue).font(.body.weight(selected ? .semibold : .regular))
                                .foregroundStyle(FRBStyle.heading)
                            Spacer()
                            Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(selected ? FRBStyle.blue : Color.secondary)
                                .contentTransition(.opacity)
                        }
                        .padding(.horizontal,14).padding(.vertical,12).frame(minHeight:52)
                        .background(FRBStyle.blue.opacity(selected ? 0.09 : 0))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SchoolPressStyle())
                    .accessibilityLabel(option.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(selected ? "Tocca di nuovo per rimuovere la sede" : "Seleziona questa sede")
                    .accessibilityIdentifier("account.site." + option.key)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:12)).modifier(HomeSurface())
        }
    }
}

#if DEBUG
@MainActor private func profilePreview(_ account: LocalAccount?) -> some View {
    let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let session = AccountSession(file:file)
    if let account { try? session.register(email:account.email,details:account.details) }
    return AccountForm(account:account)
        .environmentObject(session).environmentObject(Agenda())
        .modelContainer(for:[SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,Participant.self,SchoolFile.self,ChatLine.self],inMemory:true)
}

#Preview("Crea profilo") {
    profilePreview(nil)
}

#Preview("Profilo con sede") {
    NavigationStack {
        profilePreview(try? LocalAccount(email:"",details:ProfileDetails(firstName:"Ada",schoolClass:"3C Informatica",site:.belpasso)))
    }
}
#endif
