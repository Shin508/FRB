import AuthenticationServices
import CryptoKit
import Security
import SwiftUI
import UserNotifications

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of:"+", with:"-")
            .replacingOccurrences(of:"/", with:"_").replacingOccurrences(of:"=", with:"")
    }
}

struct GmailMessage: Decodable, Identifiable {
    struct Part: Decodable {
        struct Header: Decodable { let name, value: String }
        struct Body: Decodable { let data: String? }
        let headers: [Header]?
        let mimeType, filename: String?
        let body: Body?
        let parts: [Part]?

        func text(_ type: String) -> String? {
            guard filename?.isEmpty != false else { return nil }
            if mimeType == type, let encoded = body?.data {
                var base = encoded.replacingOccurrences(of:"-", with:"+").replacingOccurrences(of:"_", with:"/")
                base += String(repeating:"=", count:(4 - base.count % 4) % 4)
                if let bytes = Data(base64Encoded:base) {
                    return String(data:bytes, encoding:.utf8) ?? String(data:bytes, encoding:.isoLatin1)
                }
            }
            return parts?.lazy.compactMap { $0.text(type) }.first
        }
    }
    let id: String
    let snippet: String?
    let labelIds: [String]?
    let internalDate: String?
    var unread: Bool { labelIds?.contains("UNREAD") == true }
    var received: Date? { internalDate.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) } }
    var sender: String {
        let name = header("From").prefix { $0 != "<" }.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        return name.isEmpty ? header("From") : name
    }
    let payload: Part?
    func header(_ name: String) -> String {
        payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }
}

struct MailAccount: Codable, Equatable, Identifiable {
    let id: String
    let address: String
    // Older versions required both scopes. Preserve existing grants on upgrade.
    var sendGranted: Bool? = nil
    var canSend: Bool { sendGranted ?? true }
    var refreshKey: String { id == "legacy" ? "gmail.refresh" : "gmail.refresh." + id }
    var historyKey: String { id == "legacy" ? "gmail.history" : "gmail.history." + id }
    var notificationID: String { id == "legacy" ? "gmail.inbox" : "gmail.inbox." + id }

    static func stored(in defaults: UserDefaults) -> [Self] {
        if let data = defaults.data(forKey: "gmail.accounts"),
           let accounts = try? JSONDecoder().decode([Self].self, from: data) { return accounts }
        guard let old = defaults.string(forKey: "gmail.address"), !old.isEmpty else { return [] }
        return [Self(id: "legacy", address: old)]
    }
}

// One session per mailbox. The personal push service stays bound to the first
// account, independently of the mailbox currently visible in the app.
@MainActor final class Gmail: ObservableObject {
    static private(set) var shared = Gmail()
    static func switchSpace() {
        shared.resetSessions()
        shared = Gmail()
    }
    private let defaults = FRBSpace.defaults
    private let owner = FRBSpace.domain
    @Published private(set) var accounts: [MailAccount]
    @Published private(set) var selected: String
    @Published private(set) var changing = false
    private var sessions: [String: GmailSession] = [:]
    var primary: String { accounts.first?.address ?? "" }
    var current: GmailSession? { sessions[selected] }

    private init() {
        let saved = MailAccount.stored(in: FRBSpace.defaults)
        let active = FRBSpace.defaults.string(forKey: "gmail.selected")
        accounts = saved
        selected = saved.first { $0.id == active }?.id ?? saved.first?.id ?? ""
        for account in saved { sessions[account.id] = GmailSession(account: account) }
    }

    func select(_ id: String) {
        guard sessions[id] != nil else { return }
        selected = id
        defaults.set(id, forKey: "gmail.selected")
    }

    private func persist(_ list: [MailAccount], active: String) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: "gmail.accounts") }
        defaults.set(list.first?.address, forKey: "gmail.address")
        accounts = list
        selected = active
        defaults.set(active, forKey: "gmail.selected")
    }

    func connect(allowSending: Bool) async throws {
        guard !changing else { return }
        changing = true
        defer { changing = false }
        let login = GmailSession(account: MailAccount(id: UUID().uuidString, address: ""))
        let account = try await login.authorize(existing: accounts, allowSending: allowSending)
        guard owner == FRBSpace.domain else { throw CancellationError() }
        sessions[account.id]?.invalidate()
        sessions[account.id] = login
        var updated = accounts
        if let index = updated.firstIndex(where: { $0.id == account.id }) { updated[index] = account }
        else { updated.append(account) }
        persist(updated, active: account.id)
        PushDelegate.scheduleIfNeeded()
    }

    func resetSessions() {
        for session in sessions.values { session.invalidate() }
        sessions.removeAll()
        accounts = []
        selected = ""
    }

    func disconnect(_ account: MailAccount) async throws {
        guard !changing, let session = sessions[account.id] else { return }
        changing = true
        defer { changing = false }
        if accounts.first == account && (defaults.bool(forKey:"gmailRemote") || defaults.string(forKey:"mailEndpoint") != nil) {
            defaults.set(false,forKey:"gmailRemote")
            await Server.updateSubscriptions()
            guard defaults.string(forKey:"mailEndpoint") == nil else {
                throw FRBError("Impossibile rimuovere l’iscrizione Gmail. Verifica la connessione al servizio e riprova.")
            }
        }
        guard owner == FRBSpace.domain else { throw CancellationError() }
        try Vault.remove(account.refreshKey)
        session.invalidate()
        sessions[account.id] = nil
        defaults.removeObject(forKey: account.historyKey)
        let remaining = accounts.filter { $0.id != account.id }
        persist(remaining, active: selected == account.id ? remaining.first?.id ?? "" : selected)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[account.notificationID])
    }

    func checkMail() async -> Bool {
        var success = true
        for account in accounts {
            if Task.isCancelled { return false }
            if let session = sessions[account.id], !(await session.checkMail()) { success = false }
        }
        return success
    }
}

@MainActor final class GmailSession: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private let defaults = FRBSpace.defaults
    private let owner = FRBSpace.domain
    private(set) var account: MailAccount
    var address: String { account.address }
    init(account: MailAccount) { self.account = account; super.init() }
    @Published private(set) var inboxRevision = 0
    @Published private(set) var checkError = ""
    private var browser: ASWebAuthenticationSession?
    private var anchor: UIWindow?
    private var access = ""
    private var expires = Date.distantPast
    private var checking = false
    private var valid = true
    private var client: String { Bundle.main.object(forInfoDictionaryKey:"GmailClientID") as? String ?? "" }
    static func scopes(allowSending: Bool) -> [String] {
        let read = "https://www.googleapis.com/auth/gmail.readonly"
        return allowSending ? [read, "https://www.googleapis.com/auth/gmail.send"] : [read]
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor ?? UIWindow() }

    private struct Token: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token, scope: String?
    }
    private struct Profile: Decodable { let emailAddress, historyId: String }
    private func token(_ fields: [String:String]) async throws -> Token {
        var request = URLRequest(url:URL(string:"https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField:"Content-Type")
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-._~"))
        request.httpBody = Data(fields.merging(["client_id":client]) { a,_ in a }.map {
            $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters:safe) ?? "")
        }.joined(separator:"&").utf8)
        let (data, response) = try await HTTP.session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let code = (try? JSONSerialization.jsonObject(with:data) as? [String:String])?["error"]
            throw FRBError(code == "invalid_grant" ? "Autorizzazione Google scaduta. Scollega e ricollega Gmail." : "Google ha rifiutato l’accesso. Controlla il client iOS e gli utenti di test in Google Cloud.")
        }
        return try JSONDecoder().decode(Token.self, from:data)
    }
    private func use(_ token: Token) {
        access = token.access_token
        expires = Date(timeIntervalSinceNow:TimeInterval(token.expires_in) - 60)
    }

    func authorize(existing: [MailAccount], allowSending: Bool) async throws -> MailAccount {
        let scopes = Self.scopes(allowSending: allowSending)
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where:{ $0.activationState == .foregroundActive })?.keyWindow else { throw FRBError("Riapri Gmail e riprova.") }
        anchor = window
        defer { browser = nil; anchor = nil }
        let scheme = client.components(separatedBy:".").reversed().joined(separator:".")
        let redirect = scheme + ":/oauthredirect"
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data:Data(verifier.utf8))).base64URL
        var auth = URLComponents(string:"https://accounts.google.com/o/oauth2/v2/auth")!
        auth.queryItems = ["client_id":client, "redirect_uri":redirect, "response_type":"code", "state":state,
                           "scope":scopes.joined(separator:" "), "code_challenge":challenge, "code_challenge_method":"S256",
                           "access_type":"offline", "prompt":"consent select_account"].map { URLQueryItem(name:$0.key,value:$0.value) }
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url:auth.url!, callbackURLScheme:scheme) { url, error in
                if let url { continuation.resume(returning:url) }
                else { continuation.resume(throwing:error ?? FRBError("Accesso annullato.")) }
            }
            session.prefersEphemeralWebBrowserSession = true
            browser = session
            session.presentationContextProvider = self
            if !session.start() { continuation.resume(throwing:FRBError("Impossibile aprire Google.")) }
        }
        let items = URLComponents(url:callback, resolvingAgainstBaseURL:false)?.queryItems ?? []
        guard callback.scheme == scheme, callback.host == nil, callback.path == "/oauthredirect",
              callback.fragment == nil, !items.contains(where: { $0.name == "error" }),
              items.filter({ $0.name == "state" }).count == 1, items.filter({ $0.name == "code" }).count == 1,
              items.first(where:{ $0.name == "state" })?.value == state,
              let code = items.first(where:{ $0.name == "code" })?.value, !code.isEmpty else { throw FRBError("Accesso Google non autorizzato.") }
        let result = try await token(["grant_type":"authorization_code","code":code,"redirect_uri":redirect,"code_verifier":verifier])
        guard let refresh = result.refresh_token, Set(scopes).isSubset(of:Set((result.scope ?? "").components(separatedBy:" "))) else {
            throw FRBError("Google non ha concesso i permessi richiesti. Puoi riprovare con la sola lettura.")
        }
        let profile: Profile = try await fetch("profile", bearer:result.access_token)
        guard !profile.emailAddress.isEmpty else { throw FRBError("Indirizzo Gmail mancante.") }
        account = existing.first { $0.address.caseInsensitiveCompare(profile.emailAddress) == .orderedSame }
            ?? MailAccount(id: account.id, address: profile.emailAddress)
        account.sendGranted = allowSending
        guard owner == FRBSpace.domain, valid else { throw CancellationError() }
        try Vault.put(refresh, account.refreshKey, accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        use(result)
        defaults.set(profile.historyId, forKey: account.historyKey)
        return account
    }

    func invalidate() {
        valid = false
        browser?.cancel()
        access = ""
        expires = .distantPast
    }

    private func fetch<T: Decodable>(_ path: String, query: [String:String] = [:], body: Data? = nil, bearer: String? = nil) async throws -> T {
        guard valid, owner == FRBSpace.domain else { throw CancellationError() }
        var url = URLComponents(string:"https://gmail.googleapis.com/gmail/v1/users/me/" + path)!
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name:$0.key,value:$0.value) } }
        if bearer == nil && expires <= .now {
            guard let refresh = Vault.read(account.refreshKey) else { throw FRBError("Portachiavi Gmail non disponibile. Sblocca il dispositivo o ricollega l’account.") }
            let renewed = try await token(["grant_type":"refresh_token","refresh_token":refresh])
            guard valid, owner == FRBSpace.domain else { throw CancellationError() }
            use(renewed)
        }
        var request = URLRequest(url:url.url!)
        request.setValue("Bearer " + (bearer ?? access), forHTTPHeaderField:"Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = body
        }
        let data: Data
        do { data = try await HTTP.send(request) }
        catch let status as HTTP.Status where status.code == 401 {
            if valid { expires = .distantPast }
            throw FRBError("Sessione Google scaduta. Riprova per aggiornarla.")
        } catch let status as HTTP.Status where status.code == 403 {
            throw FRBError("Accesso Gmail negato. Verifica che la Gmail API sia attiva e che l’account abbia concesso i permessi.")
        }
        guard valid, owner == FRBSpace.domain else { throw CancellationError() }
        return try JSONDecoder().decode(T.self,from:data)
    }

    private struct Reference: Decodable { let id: String }
    private struct Listing: Decodable { let messages: [Reference]?; let nextPageToken: String? }
    func inbox(page: String?) async throws -> ([GmailMessage], String?) {
        var query = ["labelIds":"INBOX","maxResults":"20"]
        query["pageToken"] = page
        try Task.checkCancellation()
        let listing: Listing = try await fetch("messages",query:query)
        var messages: [GmailMessage] = []
        for ref in listing.messages ?? [] {
            try Task.checkCancellation()
            do {
                let message: GmailMessage = try await fetch("messages/" + ref.id,query:["format":"metadata", "fields":"id,snippet,internalDate,labelIds,payload(headers)"])
                messages.append(message)
            } catch let status as HTTP.Status where status.code == 404 { continue }
        }
        return (messages, listing.nextPageToken)
    }
    func message(_ id: String) async throws -> GmailMessage { try await fetch("messages/" + id) }

    func send(to: String, subject: String, text: String) async throws {
        let recipient = to.trimmingCharacters(in:.whitespaces)
        guard account.canSend else { throw FRBError("Questa casella è collegata in sola lettura.") }
        guard LocalAccount.validEmail(recipient), LocalAccount.validEmail(address) else { throw FRBError("Inserisci un indirizzo email valido.") }
        let title = Data(subject.utf8).base64EncodedString()
        let content = Data(text.utf8).base64EncodedString(options:[.lineLength76Characters,.endLineWithCarriageReturn,.endLineWithLineFeed])
        let raw = ["From: " + address, "To: " + recipient, "Subject: =?UTF-8?B?" + title + "?=", "MIME-Version: 1.0",
                   "Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: base64","",content].joined(separator:"\r\n")
        let _: Reference = try await fetch("messages/send",body:JSONEncoder().encode(["raw":Data(raw.utf8).base64URL]))
    }

    private struct History: Decodable {
        struct Event: Decodable {
            struct Addition: Decodable {
                struct Message: Decodable { let id: String }
                let message: Message
            }
            let messagesAdded: [Addition]?
        }
        let history: [Event]?
        let historyId: String
        let nextPageToken: String?
    }

    func checkMail() async -> Bool {
        guard valid, !address.isEmpty, !checking else { return true }
        checking = true
        defer { checking = false }
        do {
            if let cursor = defaults.string(forKey:account.historyKey) {
                var query = ["startHistoryId":cursor,"historyTypes":"messageAdded","labelId":"INBOX"]
                var ids = Set<String>()
                var latest = cursor
                repeat {
                    try Task.checkCancellation()
                    let page: History = try await fetch("history",query:query)
                    for event in page.history ?? [] {
                        for addition in event.messagesAdded ?? [] {
                            ids.insert(addition.message.id)
                        }
                    }
                    latest = page.historyId
                    query["pageToken"] = page.nextPageToken
                } while query["pageToken"] != nil
                if !ids.isEmpty {
                    inboxRevision += 1
                    let center = UNUserNotificationCenter.current()
                    let status = await center.notificationSettings().authorizationStatus
                    guard valid else { return false }
                    if defaults.bool(forKey:"gmailLocal") && (status == .authorized || status == .provisional) && !(Server.mailEnrolled && defaults.string(forKey: "mailAddress") == address)
                        && !defaults.bool(forKey:"muteLocalSchoolNotifications") {
                        let content = UNMutableNotificationContent()
                        content.title = "Gmail"
                        content.body = ids.count == 1 ? "Hai una nuova email." : "Hai \(ids.count) nuove email."
                        content.userInfo = ["gmail":true, "mailbox":account.id]
                        content.sound = .default
                        try await center.add(UNNotificationRequest(identifier:account.notificationID,content:content,trigger:nil))
                    }
                }
                guard valid else { return false }
                defaults.set(latest, forKey:account.historyKey)
            } else { try await resetHistory() }
            checkError = ""
            return true
        } catch let status as HTTP.Status where status.code == 404 {
            do { try await resetHistory(); inboxRevision += 1; checkError = ""; return true }
            catch { if valid { checkError = error.localizedDescription }; return false }
        } catch { if valid && !Task.isCancelled { checkError = error.localizedDescription }; return false }
    }
    private func resetHistory() async throws {
        let profile: Profile = try await fetch("profile")
        defaults.set(profile.historyId,forKey:account.historyKey)
    }
}
