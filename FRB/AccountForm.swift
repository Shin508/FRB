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
                            Text(account.details.schoolClass.isEmpty ? "Profilo" : "Profilo · " + account.details.schoolClass).font(.subheadline).foregroundStyle(.secondary)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?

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
            VStack(spacing: 20) {
                if account == nil {
                    heading
                    Text("Basta un nome o un alias. Gli altri dati sono facoltativi.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                photoPicker
                fields
                Button(action: submit) {
                    HStack(spacing: 10) {
                        Text(account == nil ? "Crea profilo" : "Salva modifiche").font(.headline)
                        Image(systemName: account == nil ? "arrow.right" : "checkmark")
                            .font(.subheadline.bold()).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white)
                    .background(FRBStyle.action, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(SchoolPressStyle())
                .disabled(selection != nil || recovering)
                .accessibilityIdentifier("saveAccount")
                if account == nil {
                    Label("Il profilo resta sul dispositivo. Potrai collegare Gmail separatamente.",
                          systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button("Rivedi il tutorial", systemImage: "play.circle") {
                        do { try session.setTutorialStep(0) }
                        catch { self.error = error.localizedDescription }
                    }
                    .disabled(details != account?.details || email != account?.email || selection != nil)
                    if details != account?.details || email != account?.email {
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
            }
            .padding(20).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background {
            Color(.systemGroupedBackground).ignoresSafeArea()
            LinearGradient(colors: [FRBStyle.blue.opacity(0.10), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
        .navigationBarBackButtonHidden(deleting)
        .disabled(deleting)
        .confirmationDialog("Revoca sul server non confermata", isPresented: $remotePending, titleVisibility: .visible) {
            Button("Elimina solo dal dispositivo", role: .destructive) { deleteProfile(localOnly: true) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Riprova con il servizio disponibile. Se elimini ora, dovrai rimuovere l’iscrizione sul server separatamente.")
        }
        .overlay { if deleting { ProgressView("Eliminazione…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .sheet(item: $cropPhoto) { photo in
            PhotoCropEditor(photo: photo) { details.photo = $0 }
        }
        .tint(FRBStyle.blue)
        .navigationTitle("Il mio profilo").navigationBarTitleDisplayMode(.inline)
        .alert("Account", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button("OK") { error = "" }
        } message: { Text(error) }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image("Brand").resizable().frame(width: 34, height: 34)
                    .background(.white, in: Circle()).clipShape(Circle()).accessibilityHidden(true)
                Text("Francesco Redi").font(.system(.headline)).foregroundStyle(FRBStyle.blue)
            }
            Text("Crea il tuo account")
                .font(.system(.largeTitle, weight: .bold))
                .accessibilityAddTraits(.isHeader)
        }.frame(maxWidth: .infinity, alignment: .leading)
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
                        if !details.trimmed.schoolClass.isEmpty {
                            Text("Classe \(details.trimmed.schoolClass)").font(.subheadline)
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
                    Button("Rimuovi foto", role: .destructive) { details.photo = nil }
                }.font(.subheadline).frame(minHeight: 44)
            }
        }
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

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                field("Email facoltativa", symbol: "envelope", prompt: "nome@scuola.it", value: $email, id: .email, next: .firstName)
                    .textContentType(.emailAddress).keyboardType(.emailAddress)
                if invalidEmail && (attempted || (!email.isEmpty && focus != .email)) {
                    Text("Inserisci un indirizzo email valido.").font(.footnote).foregroundStyle(.red)
                }
            }
            field("Nome o alias", symbol: "person", prompt: "Il tuo nome", value: $details.firstName, id: .firstName, next: .lastName)
                .textContentType(.givenName)
            field("Cognome facoltativo", symbol: "person.text.rectangle", prompt: "Il tuo cognome", value: $details.lastName, id: .lastName, next: .schoolClass)
                .textContentType(.familyName)
            field("Classe facoltativa", symbol: "graduationcap", prompt: "Es. 3C Informatica", value: $details.schoolClass, id: .schoolClass, next: nil)
            Text("Scrivi anche l’indirizzo per riconoscere le circolari della tua classe. Puoi cambiarlo dal profilo.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, symbol: String, prompt: String, value: Binding<String>, id: Field, next: Field?) -> some View {
        let missing = id == .firstName && attempted && value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let invalid = id == .email && invalidEmail && (attempted || (!email.isEmpty && focus != .email))
        let accent: Color = missing || invalid ? .red : FRBStyle.blue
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
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(focus == id || missing || invalid ? accent : .primary.opacity(0.06), lineWidth: focus == id ? 2 : 1)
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
        if invalidEmail { focus = .email; return }
        if clean.firstName.isEmpty { focus = .firstName; return }
        focus = nil
        do {
            if account == nil {
                // Previous releases could remove only the profile, leaving private records behind.
                if try LocalData.hasPrivateArchive(db) {
                    recovering = true
                    Task {
                        defer { recovering = false }
                        do {
                            guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                localizedReason: "Collega al profilo i dati FRB già presenti su questo dispositivo") else { return }
                            if UserDefaults.standard.object(forKey: "retain") == nil {
                                UserDefaults.standard.set(7, forKey: "retain")
                            }
                            try session.register(email: email, details: details)
                        } catch { self.error = error.localizedDescription }
                    }
                } else {
                    try session.register(email: email, details: details)
                }
            } else {
                try session.update(details, email: email)
                dismiss()
            }
        } catch { self.error = error.localizedDescription }
    }
}
