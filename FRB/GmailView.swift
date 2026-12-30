import SwiftUI
import WebKit
import UserNotifications

struct GmailView: View {
    @ObservedObject private var gmail = Gmail.shared
    @State private var error = ""
    @State private var choosingAccess = false
    @State private var removing: MailAccount?
    @State private var composing: MailAccount?

    var body: some View {
        Group {
            if let session = gmail.current {
                GmailInbox(gmail:session)
                    .id(ObjectIdentifier(session))
                    .toolbar {
                        ToolbarItem(placement:.topBarTrailing) {
                            if session.account.canSend {
                                Button("Scrivi email",systemImage:"square.and.pencil") { composing = session.account }
                            }
                        }
                    }
                    .sheet(item:$composing) { account in
                        if account == session.account { NavigationStack { GmailCompose(gmail:session) } }
                    }
            } else {
                ContentUnavailableView {
                    VStack(spacing:18) {
                        Notebook(symbol: "envelope.fill", accent: DeskStyle.apricot, size: 112)
                        Text("La tua posta").font(DeskStyle.title).foregroundStyle(FRBStyle.heading)
                    }
                } description: {
                    Text("Puoi collegare più caselle Google e scegliere per ciascuna se leggere soltanto o anche inviare email.")
                } actions: {
                    Button { choosingAccess = true } label: {
                        Label(gmail.changing ? "Collegamento…" : "Accedi con Google",systemImage:"arrow.right.circle")
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 18)
                            .modifier(PrimaryAction()).frame(maxWidth:320)
                    }.buttonStyle(SchoolPressStyle()).disabled(gmail.changing)
                }
            }
        }
        .background(FRBStyle.canvas).frbNavigation("Gmail")
        .toolbar {
            if let session = gmail.current {
                ToolbarItem(placement:.topBarLeading) {
                    Menu {
                        Section("Caselle collegate") {
                            ForEach(gmail.accounts) { account in
                                Button(account.address, systemImage: account.id == gmail.selected ? "checkmark" : "envelope") {
                                    gmail.select(account.id)
                                }
                            }
                        }
                        Button("Cambia permessi Google", systemImage:"hand.raised") { choosingAccess = true }
                        Button("Aggiungi account", systemImage:"person.badge.plus", action:{ choosingAccess = true })
                        Button("Scollega questa casella", systemImage:"person.badge.minus", role:.destructive) {
                            removing = session.account
                        }
                    } label: {
                        Label("Account Gmail", systemImage:"person.crop.circle.fill")
                    }.disabled(gmail.changing)
                }
            }
        }
        .confirmationDialog("Collega Gmail", isPresented: $choosingAccess, titleVisibility: .visible) {
            Button("Solo lettura") { connect(allowSending: false) }
            Button("Lettura e invio") { connect(allowSending: true) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("FRB leggerà la posta e controllerà i nuovi arrivi anche in background. Salva il token nel Portachiavi. Con l’invio potrai anche spedire email. Se hai già autorizzato l’invio, revoca l’accesso su Google prima di ricollegarti in sola lettura.")
        }
        .confirmationDialog("Scollegare \(removing?.address ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility:.visible, presenting:removing) { account in
            Button("Scollega",role:.destructive) {
                Task {
                    do { try await gmail.disconnect(account) }
                    catch { self.error = error.localizedDescription }
                }
            }
        } message: { _ in
            Text("FRB rimuoverà il token dal dispositivo. Per revocare anche l’autorizzazione Google apri Connessioni Google in Come usiamo i dati. Gli script esterni restano attivi.")
        }
        .alert("Gmail", isPresented:Binding(get:{ !error.isEmpty },set:{ if !$0 { error = "" } })) {
            Button("OK") { error = "" }
        } message: { Text(error) }
    }

    private func connect(allowSending: Bool) {
        Task {
            do { try await gmail.connect(allowSending: allowSending) }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct GmailInbox: View {
    @ObservedObject var gmail: GmailSession
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: GmailMessage?
    @State private var search = ""
    @State private var unreadOnly = false
    @State private var messages: [GmailMessage] = []
    @State private var nextPage: String?
    @State private var loading = false
    @State private var error = ""
    @State private var denied = false
    @State private var refreshID = UUID()
    @State private var needsRefresh = true
    @Environment(\.tourStep) private var tour

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 760 && !typeSize.isAccessibilitySize
            HStack(spacing:0) {
                inbox(wide:wide)
                    .frame(width:wide ? min(430,area.size.width * 0.43) : nil)
                if wide {
                    Divider()
                    if let selection {
                        GmailDetail(gmail:gmail, summary:selection)
                            .id(selection.id).frame(maxWidth:.infinity)
                    } else {
                        ContentUnavailableView("Seleziona un messaggio", systemImage:"envelope.open")
                    }
                }
            }
        }
        .searchable(text:$search, prompt:"Cerca tra le email caricate")
        .task(id:refreshID) {
            guard tour == nil else { return }
            denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
            if messages.isEmpty || needsRefresh { await load(page:nil) }
        }.onChange(of:gmail.inboxRevision) { _,_ in needsRefresh = true; refreshID = UUID() }
    }

    private var filtered: [GmailMessage] {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard unreadOnly || !term.isEmpty else { return messages }
        return messages.filter { item in
            (!unreadOnly || item.unread) && (term.isEmpty || item.header("From").localizedStandardContains(term)
                || item.header("Subject").localizedStandardContains(term) || item.snippet?.localizedStandardContains(term) == true)
        }
    }

    private func inbox(wide: Bool) -> some View {
        List {
            VStack(alignment:.leading,spacing:12) {
                if !gmail.account.canSend { Text("Sola lettura").font(.caption) }
                Label(gmail.address,systemImage:"tray.fill").font(DeskStyle.heading).foregroundStyle(FRBStyle.heading)
                Picker("Posta in arrivo",selection:$unreadOnly) {
                    Text("Tutte").tag(false)
                    Text("Da leggere").tag(true)
                }.pickerStyle(.segmented)
            }.padding(.vertical,6).listRowSeparator(.hidden)
            if denied {
                Link("Abilita le notifiche nelle impostazioni", destination:URL(string:UIApplication.openSettingsURLString)!)
            }
            if !error.isEmpty { Text(error); Button("Riprova") { needsRefresh = true; refreshID = UUID() } }
            if !gmail.checkError.isEmpty { Text(gmail.checkError) }
            let visible = filtered
            if !loading && visible.isEmpty && error.isEmpty {
                if messages.isEmpty {
                    Text("Nessuna email in arrivo").foregroundStyle(.secondary)
                } else {
                    Text(unreadOnly && search.isEmpty ? "Hai letto tutte le email caricate." : "Nessun risultato tra le email caricate.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(visible) { message in
                if wide {
                    Button { selection = message } label: { MailRow(item:message) }
                        .buttonStyle(.plain)
                        .listRowBackground(selection?.id == message.id ? FRBStyle.blue.opacity(0.10) : Color.clear)
                } else {
                    NavigationLink {
                        GmailDetail(gmail:gmail,summary:message).navigationTitle("Messaggio").navigationBarTitleDisplayMode(.inline)
                    } label: { MailRow(item:message) }
                }
            }
            if loading { ProgressView("Caricamento posta…") }
            if let nextPage {
                Button("Carica altre email") { Task { await load(page:nextPage) } }.disabled(loading)
            }
        }
        .listStyle(.plain)
        .refreshable { await load(page:nil) }
    }

    @State private var requestID = UUID()
    private func load(page:String?) async {
        let request = UUID()
        requestID = request
        loading = true
        defer { if requestID == request { loading = false } }
        do {
            let (items, next) = try await gmail.inbox(page:page)
            guard requestID == request, !Task.isCancelled else { return }
            if page == nil { messages = items }
            else {
                var existing = Set(messages.map(\.id))
                messages += items.filter { existing.insert($0.id).inserted }
            }
            nextPage = next
            needsRefresh = false
            error = ""
        } catch { if requestID == request && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct MailRow: View {
    let item: GmailMessage
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        HStack(alignment:.top,spacing:12) {
            if !typeSize.isAccessibilitySize {
                Text(item.sender.prefix(1).uppercased()).font(DeskStyle.heading)
                    .foregroundStyle(item.unread ? Color.white : FRBStyle.blue).frame(width:40,height:40)
                    .background(item.unread ? DeskStyle.iris : FRBStyle.blue.opacity(0.1),in:Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    if item.unread { Circle().fill(FRBStyle.blue).frame(width:8,height:8).accessibilityLabel("Da leggere") }
                    Text(item.sender).font(.headline).lineLimit(1)
                    Spacer(minLength:4)
                    if let date = item.received {
                        Text(date,format:.dateTime.day().month(.abbreviated)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(item.header("Subject").isEmpty ? "Senza oggetto" : item.header("Subject"))
                    .fontWeight(item.unread ? .semibold : .regular).lineLimit(2)
                if let snippet = item.snippet { Text(snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
        }.padding(.vertical,7).contentShape(Rectangle())
    }
}

private struct GmailDetail: View {
    let gmail: GmailSession
    let summary: GmailMessage
    @State private var message: GmailMessage?
    @State private var error = ""
    @State private var attempt = 0

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(summary.header("Subject").isEmpty ? "Senza oggetto" : summary.header("Subject")).font(.title2.bold())
            Text(summary.header("From"))
            Text(summary.header("Date")).font(.caption).foregroundStyle(.secondary)
            Divider()
            if let message {
                if let plain = message.payload?.text("text/plain") {
                    ScrollView { Text(plain).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) }
                } else if let html = message.payload?.text("text/html") {
                    GmailHTML(html:html)
                } else { Text(message.snippet?.isEmpty == false ? message.snippet! : "Nessun testo nel messaggio.") }
            } else if error.isEmpty { ProgressView() }
            else { Text(error); Button("Riprova") { attempt += 1 } }
            Spacer(minLength:0)
        }.padding()
        .task(id:attempt) {
            error = ""
            do { message = try await gmail.message(summary.id) }
            catch { self.error = error.localizedDescription }
        }
    }
}

// Render HTML-only mail offline, without scripts, navigation or tracking pixels.
private struct GmailHTML: UIViewRepresentable {
    let html: String
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'\">"
        view.loadHTMLString(policy + "<meta name='viewport' content='width=device-width, initial-scale=1'>" + html,baseURL:nil)
        return view
    }
    func updateUIView(_ view:WKWebView, context:Context) {}
}

private struct GmailCompose: View {
    let gmail: GmailSession
    @Environment(\.dismiss) private var dismiss
    @State private var recipient = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var sending = false
    @State private var error = ""
    var body: some View {
        Form {
            LabeledContent("Da", value:gmail.address)
            TextField("Destinatario",text:$recipient).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Oggetto",text:$subject)
            Section("Messaggio") { TextEditor(text:$text).frame(minHeight:180) }
            if !error.isEmpty { Text(error) }
        }.disabled(sending).navigationTitle("Nuova email")
        .interactiveDismissDisabled(sending)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("Annulla") { dismiss() }.disabled(sending) }
            ToolbarItem(placement:.confirmationAction) {
                Button(sending ? "Invio…" : "Invia") {
                    sending = true
                    Task {
                        defer { sending = false }
                        do { try await gmail.send(to:recipient,subject:subject,text:text); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(sending || recipient.isEmpty || (subject.isEmpty && text.isEmpty))
            }
        }
    }
}
