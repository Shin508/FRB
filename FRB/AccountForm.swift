import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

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

enum ProfilePhoto {
    // Downsample before decoding the full camera image and discard its metadata.
    static func thumbnail(_ data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw FRBError("Scegli una foto valida.") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FRBError("Impossibile preparare la foto.") }
        return output as Data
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
    @State private var showGuide = false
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
                if account == nil {
                    VStack(spacing: 6) {
                        Text("Francesco Redi").font(.headline).foregroundStyle(.indigo)
                        Text("Crea il tuo account").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    }.multilineTextAlignment(.center).padding(.top, 16)
                }
                photoPicker
                fields
                if account == nil {
                    Label("Il profilo e la foto restano su questo dispositivo. L’email non collega Gmail.",
                          systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(action: submit) {
                    Text(account == nil ? "INVIO" : "Salva modifiche")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(selection != nil)
                .accessibilityIdentifier("saveAccount")
                if let account {
                    Button("Rivedi il tutorial", systemImage: "play.circle") { showGuide = true }
                        .sheet(isPresented: $showGuide) {
                            AppTutorial(firstName: account.details.firstName, start: 0) { step in
                                if step == nil { showGuide = false }
                            }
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
        .background(Color(.systemGroupedBackground))
        .tint(.indigo)
        .navigationTitle("Il mio profilo").navigationBarTitleDisplayMode(.inline)
        .alert("Account", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button("OK") { error = "" }
        } message: { Text(error) }
    }

    private var photoPicker: some View {
        VStack(spacing: 8) {
            PhotosPicker(selection: $selection, matching: .images) {
                VStack(spacing: 10) {
                    Avatar(details: details, size: 92)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").font(.footnote)
                                .foregroundStyle(.white).frame(width: 30, height: 30)
                                .background(.indigo, in: Circle())
                                .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 3))
                        }
                    Text(details.photo == nil ? "Aggiungi foto (facoltativa)" : "Cambia foto").font(.subheadline.weight(.medium))
                }
            }
            .disabled(selection != nil)
            if let item = selection {
                ProgressView("Preparo la foto…").task(id: item) { await loadPhoto(item) }
            } else if details.photo != nil {
                Button("Rimuovi foto", role: .destructive) { details.photo = nil }.font(.subheadline)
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
            details.photo = try ProfilePhoto.thumbnail(data)
        } catch {
            if !Task.isCancelled { self.error = "Non riesco a caricare la foto. Riprova o scegli un’altra immagine." }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let account {
                Label("Email non modificabile", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: account.email).textSelection(.enabled).accessibilityIdentifier("profileEmail")
            } else {
                field("Email", prompt: "nome@scuola.it", value: $email, id: .email, next: .firstName)
                    .textContentType(.emailAddress).keyboardType(.emailAddress)
                if invalidEmail && (attempted || (!email.isEmpty && focus != .email)) {
                    Text("Inserisci un indirizzo email valido.").font(.footnote).foregroundStyle(.red)
                }
            }
            Divider()
            field("Nome", prompt: "Il tuo nome", value: $details.firstName, id: .firstName, next: .lastName)
                .textContentType(.givenName)
            Divider()
            field("Cognome", prompt: "Il tuo cognome", value: $details.lastName, id: .lastName, next: .schoolClass)
                .textContentType(.familyName)
            Divider()
            field("Classe", prompt: "Es. 3B", value: $details.schoolClass, id: .schoolClass, next: nil)
        }
        .padding(18).modifier(HomeSurface())
    }

    private func field(_ title: String, prompt: String, value: Binding<String>, id: Field, next: Field?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: value, prompt: Text(prompt))
                .accessibilityIdentifier("account.\(id)")
                .focused($focus, equals: id)
                .autocorrectionDisabled()
                .textInputAutocapitalization(id == .email ? .never : (id == .schoolClass ? .characters : .words))
                .submitLabel(next == nil ? .done : .next)
                .onSubmit { focus = next }
            if attempted && id != .email && value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Campo obbligatorio").font(.footnote).foregroundStyle(.red)
            }
        }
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
