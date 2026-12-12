import SwiftUI
import PhotosUI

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
                            Text("Profilo · " + account.details.schoolClass).font(.subheadline).foregroundStyle(.secondary)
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
                LinearGradient(colors: [.indigo, Color(red: 0.06, green: 0.39, blue: 0.48)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if details.initials.isEmpty {
                    Image(systemName: "person.fill").font(.system(size: size * 0.43))
                } else {
                    Text(details.initials)
                        .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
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
    @State private var cropPhoto: ProfilePhoto?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?

    init(account: LocalAccount?) {
        self.account = account
        _details = State(initialValue: account?.details ?? ProfileDetails())
    }

    private var invalidEmail: Bool {
        account == nil && !LocalAccount.validEmail(email.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if account == nil { heading }
                photoPicker
                fields
                Button(action: submit) {
                    HStack(spacing: 10) {
                        Text(account == nil ? "INVIO" : "Salva modifiche").font(.headline)
                        Image(systemName: account == nil ? "arrow.right" : "checkmark")
                            .font(.subheadline.bold()).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white)
                    .background(LinearGradient(colors: [.indigo, Color(red: 0.19, green: 0.29, blue: 0.73)],
                                               startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(SchoolPressStyle())
                .disabled(selection != nil)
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
                    .disabled(details != account?.details || selection != nil)
                    if details != account?.details {
                        Text("Salva le modifiche prima di rivedere la guida.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Divider()
                    Button("Esci dall’account", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        focus = nil
                        confirmExit = true
                    }
                    .frame(minHeight: 44)
                    .confirmationDialog("Uscire dall’account?", isPresented: $confirmExit, titleVisibility: .visible) {
                        Button("Esci", role: .destructive) {
                            do { try session.signOut() } catch { self.error = error.localizedDescription }
                        }
                        Button("Annulla", role: .cancel) {}
                    } message: {
                        Text("Il profilo e la foto verranno rimossi. Chi crea il prossimo profilo potrà accedere all’archivio scolastico, alle chat e alle caselle Gmail collegate. Anche gli altri collegamenti del dispositivo resteranno attivi.")
                    }
                }
            }
            .padding(20).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background {
            Color(.systemGroupedBackground).ignoresSafeArea()
            LinearGradient(colors: [.indigo.opacity(0.10), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
        .sheet(item: $cropPhoto) { photo in
            PhotoCropEditor(photo: photo) { details.photo = $0 }
        }
        .tint(.indigo)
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
                Text("Francesco Redi").font(.system(.headline, design: .rounded)).foregroundStyle(.indigo)
            }
            Text("Crea il tuo account")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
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
                                .foregroundStyle(.indigo).frame(width: 28, height: 28)
                                .background(.white, in: Circle())
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name.isEmpty ? "Il tuo profilo" : name)
                            .font(.system(.title3, design: .rounded, weight: .bold))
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
                    ZStack(alignment: .trailing) {
                        LinearGradient(colors: [Color(red: 0.11, green: 0.16, blue: 0.39),
                                                Color(red: 0.24, green: 0.26, blue: 0.61),
                                                Color(red: 0.05, green: 0.36, blue: 0.46)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Circle().stroke(.white.opacity(0.08), lineWidth: 24).offset(x: 44, y: 30)
                        Circle().stroke(.white.opacity(0.18), lineWidth: 1).offset(x: 22, y: 10)
                    }.clipShape(RoundedRectangle(cornerRadius: 24))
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
            if let account {
                Label("Email non modificabile", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: account.email).textSelection(.enabled).accessibilityIdentifier("profileEmail")
            } else {
                field("Email", symbol: "envelope", prompt: "nome@scuola.it", value: $email, id: .email, next: .firstName)
                    .textContentType(.emailAddress).keyboardType(.emailAddress)
                if invalidEmail && (attempted || (!email.isEmpty && focus != .email)) {
                    Text("Inserisci un indirizzo email valido.").font(.footnote).foregroundStyle(.red)
                }
            }
            field("Nome", symbol: "person", prompt: "Il tuo nome", value: $details.firstName, id: .firstName, next: .lastName)
                .textContentType(.givenName)
            field("Cognome", symbol: "person.text.rectangle", prompt: "Il tuo cognome", value: $details.lastName, id: .lastName, next: .schoolClass)
                .textContentType(.familyName)
            field("Classe", symbol: "graduationcap", prompt: "Es. 3B", value: $details.schoolClass, id: .schoolClass, next: nil)
        }
    }

    private func field(_ title: String, symbol: String, prompt: String, value: Binding<String>, id: Field, next: Field?) -> some View {
        let missing = attempted && value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let invalid = id == .email && invalidEmail && (attempted || (!email.isEmpty && focus != .email))
        let accent: Color = missing || invalid ? .red : .indigo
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
            if id == .email && !invalidEmail {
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

    private func submit() {
        attempted = true
        let clean = details.trimmed
        if invalidEmail { focus = .email; return }
        if clean.firstName.isEmpty { focus = .firstName; return }
        if clean.lastName.isEmpty { focus = .lastName; return }
        if clean.schoolClass.isEmpty { focus = .schoolClass; return }
        focus = nil
        do {
            if account == nil {
                try session.register(email: email, details: details)
            } else {
                try session.update(details)
                dismiss()
            }
        } catch { self.error = error.localizedDescription }
    }
}
