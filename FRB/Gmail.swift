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
    let payload: Part?
    func header(_ name: String) -> String {
        payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }
}

@MainActor final class Gmail: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Gmail()
    private static let refreshKey = "gmail.refresh"
    private let defaults = UserDefaults.standard
    @Published private(set) var address = UserDefaults.standard.string(forKey:"gmail.address") ?? ""
    @Published private(set) var inboxRevision = 0
    @Published private(set) var checkError = ""
    private var browser: ASWebAuthenticationSession?
    private var anchor: UIWindow?
    private var access = ""
    private var expires = Date.distantPast
    private var checking = false
    private var generation = UUID()
    private var client: String { Bundle.main.object(forInfoDictionaryKey:"GmailClientID") as? String ?? "" }
    private let scopes = ["https://www.googleapis.com/auth/gmail.readonly", "https://www.googleapis.com/auth/gmail.send"]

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

    func connect() async throws {
        guard browser == nil, address.isEmpty else { return }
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
            browser = session
            session.presentationContextProvider = self
            if !session.start() { continuation.resume(throwing:FRBError("Impossibile aprire Google.")) }
        }
        let items = URLComponents(url:callback, resolvingAgainstBaseURL:false)?.queryItems ?? []
        guard callback.scheme == scheme, callback.host == nil, callback.path == "/oauthredirect",
              items.first(where:{ $0.name == "state" })?.value == state,
              let code = items.first(where:{ $0.name == "code" })?.value else { throw FRBError("Accesso Google non autorizzato.") }
        let result = try await token(["grant_type":"authorization_code","code":code,"redirect_uri":redirect,"code_verifier":verifier])
        guard let refresh = result.refresh_token, Set(scopes).isSubset(of:Set((result.scope ?? "").components(separatedBy:" "))) else {
            throw FRBError("Consenti sia la lettura sia l’invio della posta e riprova.")
        }
        let profile: Profile = try await fetch("profile", bearer:result.access_token)
        try Vault.put(refresh, Self.refreshKey, accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        use(result)
        defaults.set(profile.historyId, forKey:"gmail.history")
        defaults.set(profile.emailAddress, forKey:"gmail.address")
        address = profile.emailAddress
        PushDelegate.scheduleIfNeeded()
    }

    func disconnect() async throws {
        if defaults.bool(forKey:"gmailRemote") || defaults.string(forKey:"mailEndpoint") != nil {
            defaults.set(false,forKey:"gmailRemote")
            await Server.updateSubscriptions()
            guard defaults.string(forKey:"mailEndpoint") == nil else {
                throw FRBError("Impossibile rimuovere l’iscrizione Gmail. Verifica la connessione al servizio e riprova.")
            }
        }
        try Vault.remove(Self.refreshKey)
        generation = UUID()
        access = ""
        expires = .distantPast
        defaults.removeObject(forKey:"gmail.history")
        defaults.removeObject(forKey:"gmail.address")
        address = ""
        checkError = ""
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:["gmail.inbox"])
    }

    private func fetch<T: Decodable>(_ path: String, query: [String:String] = [:], body: Data? = nil, bearer: String? = nil) async throws -> T {
        let session = generation
        var url = URLComponents(string:"https://gmail.googleapis.com/gmail/v1/users/me/" + path)!
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name:$0.key,value:$0.value) } }
        if bearer == nil && expires <= .now {
            guard let refresh = Vault.read(Self.refreshKey) else { throw FRBError("Portachiavi Gmail non disponibile. Sblocca iPhone o ricollega l’account.") }
            let renewed = try await token(["grant_type":"refresh_token","refresh_token":refresh])
            guard generation == session else { throw CancellationError() }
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
            if generation == session { expires = .distantPast }
            throw FRBError("Sessione Google scaduta. Riprova per aggiornarla.")
        } catch let status as HTTP.Status where status.code == 403 {
            throw FRBError("Accesso Gmail negato. Verifica che la Gmail API sia attiva e che l’account abbia concesso i permessi.")
        }
        guard generation == session else { throw CancellationError() }
        return try JSONDecoder().decode(T.self,from:data)
    }

    private struct Reference: Decodable { let id: String }
    private struct Listing: Decodable { let messages: [Reference]?; let nextPageToken: String? }
    func inbox(page: String?) async throws -> ([GmailMessage], String?) {
        var query = ["labelIds":"INBOX","maxResults":"20"]
        query["pageToken"] = page
        let listing: Listing = try await fetch("messages",query:query)
        var messages: [GmailMessage] = []
        for ref in listing.messages ?? [] {
            try Task.checkCancellation()
            do {
                let message: GmailMessage = try await fetch("messages/" + ref.id,query:["format":"metadata"])
                messages.append(message)
            } catch let status as HTTP.Status where status.code == 404 { continue }
        }
        return (messages, listing.nextPageToken)
    }
    func message(_ id: String) async throws -> GmailMessage { try await fetch("messages/" + id) }

    func send(to: String, subject: String, text: String) async throws {
        let recipient = to.trimmingCharacters(in:.whitespaces)
        guard recipient.range(of:#"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+$"#,options:.regularExpression) != nil,
              recipient.rangeOfCharacter(from:.controlCharacters) == nil else { throw FRBError("Inserisci un indirizzo email valido.") }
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
        guard !address.isEmpty, !checking else { return true }
        checking = true
        defer { checking = false }
        let session = generation
        do {
            if let cursor = defaults.string(forKey:"gmail.history") {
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
                    guard session == generation else { return false }
                    if (status == .authorized || status == .provisional) && !Server.mailEnrolled
                        && !defaults.bool(forKey:"muteLocalSchoolNotifications") {
                        let content = UNMutableNotificationContent()
                        content.title = "Gmail"
                        content.body = ids.count == 1 ? "Hai una nuova email." : "Hai \(ids.count) nuove email."
                        content.userInfo = ["gmail":true]
                        content.sound = .default
                        try await center.add(UNNotificationRequest(identifier:"gmail.inbox",content:content,trigger:nil))
                    }
                }
                guard session == generation else { return false }
                defaults.set(latest, forKey:"gmail.history")
            } else { try await resetHistory() }
            checkError = ""
            return true
        } catch let status as HTTP.Status where status.code == 404 {
            do { try await resetHistory(); inboxRevision += 1; checkError = ""; return true }
            catch { if session == generation { checkError = error.localizedDescription }; return false }
        } catch { if session == generation && !Task.isCancelled { checkError = error.localizedDescription }; return false }
    }
    private func resetHistory() async throws {
        let profile: Profile = try await fetch("profile")
        defaults.set(profile.historyId,forKey:"gmail.history")
    }
}
