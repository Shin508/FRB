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
                    if account != nil || firstStep { personalFields }
                    if !firstStep { schoolFields }
                    if account != nil { management }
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
                    Image(systemName:"chevron.left").font(.headline)
                        .frame(width:48,height:48).modifier(HomeSurface())
                }
                .buttonStyle(SchoolPressStyle()).accessibilityLabel("Indietro")
            }
            Button(action:submit) {
                HStack(spacing:10) {
                    if savingPhoto {
                        ProgressView().tint(.white)
                        Text("Salvo la foto…")
                    } else if recovering {
                        ProgressView().tint(.white)
                    } else {
                        Text(firstStep ? "Continua" : (account == nil ? "Crea profilo" : "Salva modifiche"))
                        Image(systemName:firstStep ? "arrow.right" : "checkmark").accessibilityHidden(true)
                    }
                }
                .padding(.horizontal,8).modifier(PrimaryAction())
            }
            .buttonStyle(SchoolPressStyle())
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
            .disabled(photoEdited || details != account?.details || email != account?.email || selection != nil)
            if photoEdited || details != account?.details || email != account?.email {
                Text("Salva le modifiche prima di rivedere la guida.").font(.footnote).foregroundStyle(.secondary)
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
        let name = [details.trimmed.firstName, details.trimmed.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 18))
        return VStack(spacing: 8) {
            PhotosPicker(selection: $selection, matching: .images) {
                layout {
                    Avatar(details: details, size: 78)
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
                        if !details.schoolLabel.isEmpty {
                            Text(details.schoolLabel).font(.subheadline.weight(.medium))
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
                    Label("Salva per sincronizzare il ritaglio sui tuoi dispositivi. Anche l’amministratore potrà vederlo.", systemImage: "icloud.and.arrow.up")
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
            } else {
                Label(details.photo == nil
                      ? "La foto sarà visibile sui tuoi dispositivi e all’amministratore."
                      : "Foto sincronizzata con l’account FRB e visibile all’amministratore.",
                      systemImage: details.photo == nil ? "icloud" : "checkmark.icloud")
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
            if CloudSettings.enabled {
                Text("Nome, email e preferenze scolastiche qui sotto restano sul dispositivo. Per modificare i dati verificati apri Gestisci account FRB.").font(.footnote)
            }
            Text("I tuoi dati").font(.headline).foregroundStyle(FRBStyle.heading).accessibilityAddTraits(.isHeader)
            field("Nome o alias", symbol:"person", prompt:"Il tuo nome", value:$details.firstName, id:.firstName, next:.lastName)
                .textContentType(.givenName)
            field("Cognome facoltativo", symbol:"person.text.rectangle", prompt:"Il tuo cognome", value:$details.lastName, id:.lastName, next:.email)
                .textContentType(.familyName)
            field("Email facoltativa", symbol:"envelope", prompt:"nome@scuola.it", value:$email, id:.email, next:account == nil ? nil : .schoolClass)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
            if invalidEmail && (attempted || (!email.isEmpty && focus != .email)) {
                Text("Inserisci un indirizzo email valido.").font(.footnote).foregroundStyle(FRBStyle.missing)
            }
            if account == nil {
                Label("Basta un nome o un alias. Il profilo resta sul dispositivo. Potrai collegare Gmail separatamente.",
                      systemImage:"lock.fill").font(.footnote).foregroundStyle(.secondary)
            }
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
            } else if connected && photoEdited && (details.photo != nil || !(originalVersion ?? "").isEmpty) {
                _ = try LocalAccount(email: email, details: details)
                savingPhoto = true
                Task {
                    defer { savingPhoto = false }
                    do {
                        var updated = details
                        try await cloud.savePhoto(details.photo, expected: originalVersion, session: session)
                        guard connected else { return }
                        updated.photo = session.profile?.details.photo
                        try session.update(updated, email: email)
                        dismiss()
                    } catch is CancellationError {
                    } catch { self.error = error.localizedDescription }
                }
            } else {
                // Saving a local preference must never overwrite a newer account photo.
                var updated = details
                if connected && (!photoEdited || session.profile?.photoVersion != originalVersion) {
                    updated.photo = session.profile?.details.photo
                }
                try session.update(updated, email: email)
                dismiss()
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
