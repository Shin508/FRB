import SwiftUI
import WebKit
import UserNotifications

struct GmailView: View {
    @ObservedObject private var gmail = Gmail.shared
    @State private var connecting = false
    @State private var error = ""

    var body: some View {
        Group {
            if gmail.address.isEmpty {
                ContentUnavailableView {
                    Label("Collega il tuo account Google", systemImage:"envelope")
                } description: {
                    Text(error.isEmpty ? "Apri la posta in arrivo e scrivi email da Francesco Redi." : error)
                } actions: {
                    Button(connecting ? "Collegamento…" : "Accedi con Google") {
                        connecting = true
                        error = ""
                        Task {
                            defer { connecting = false }
                            do { try await gmail.connect() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent).disabled(connecting)
                }
            } else {
                GmailInbox(gmail:gmail).id(gmail.address)
            }
        }.navigationTitle("Gmail")
    }
}

private struct GmailInbox: View {
    @ObservedObject var gmail: Gmail
    @State private var messages: [GmailMessage] = []
    @State private var nextPage: String?
    @State private var loading = false
    @State private var composing = false
    @State private var disconnecting = false
    @State private var error = ""
    @State private var denied = false
    @State private var refreshID = UUID()

    var body: some View {
        List {
            Section {
                if denied {
                    Link("Abilita le notifiche nelle impostazioni", destination:URL(string:UIApplication.openSettingsURLString)!)
                }
                if !error.isEmpty { Text(error); Button("Riprova") { refreshID = UUID() } }
                if !gmail.checkError.isEmpty { Text(gmail.checkError) }
                if loading { ProgressView("Caricamento posta…") }
                if !loading && messages.isEmpty && error.isEmpty { Text("Nessuna email in arrivo") }
                ForEach(messages) { message in
                    NavigationLink {
                        GmailDetail(summary:message)
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(message.header("From")).font(.headline).lineLimit(1)
                            Text(message.header("Subject").isEmpty ? "Senza oggetto" : message.header("Subject")).lineLimit(2)
                            if let snippet = message.snippet { Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                }
                if let nextPage {
                    Button("Carica altre email") { Task { await load(page:nextPage) } }.disabled(loading)
                }
            } header: { Text("Posta in arrivo") } footer: { Text(gmail.address) }
        }.toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Menu("Account Gmail", systemImage:"person.crop.circle") {
                    Button("Scollega account",role:.destructive) { disconnecting = true }
                }
            }
            ToolbarItem(placement:.topBarTrailing) {
                Button("Scrivi email",systemImage:"square.and.pencil") { composing = true }
            }
        }.sheet(isPresented:$composing) { NavigationStack { GmailCompose() } }
        .confirmationDialog("Scollegare Gmail da Francesco Redi?",isPresented:$disconnecting) {
            Button("Scollega",role:.destructive) {
                Task { do { try await gmail.disconnect() } catch { self.error = error.localizedDescription } }
            }
        }.task(id:refreshID) {
            denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
            await load(page:nil)
        }.onChange(of:gmail.inboxRevision) { _,_ in refreshID = UUID() }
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
                let existing = Set(messages.map(\.id))
                messages += items.filter { !existing.contains($0.id) }
            }
            nextPage = next
            error = ""
        } catch { if requestID == request && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct GmailDetail: View {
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
        }.padding().navigationTitle("Messaggio").navigationBarTitleDisplayMode(.inline)
        .task(id:attempt) {
            error = ""
            do { message = try await Gmail.shared.message(summary.id) }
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
    @Environment(\.dismiss) private var dismiss
    @State private var recipient = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var sending = false
    @State private var error = ""
    var body: some View {
        Form {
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
                        do { try await Gmail.shared.send(to:recipient,subject:subject,text:text); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(sending || recipient.isEmpty || (subject.isEmpty && text.isEmpty))
            }
        }
    }
}
