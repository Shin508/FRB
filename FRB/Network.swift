import Foundation
import BackgroundTasks
import OSLog
import Security
import SwiftData
import UserNotifications
import UIKit

enum Vault {
    static func query(_ id: String) -> [String: Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:Bundle.main.bundleIdentifier ?? "FRB",
         kSecAttrAccount as String:id]
    }
    static func read(_ id: String) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func put(_ text: String, _ id: String, accessibility: CFString = kSecAttrAccessibleWhenUnlockedThisDeviceOnly) throws {
        var q = query(id)
        let data = Data(text.utf8)
        let updated = SecItemUpdate(q as CFDictionary,[kSecValueData as String:data,kSecAttrAccessible as String:accessibility] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw FRBError("Portachiavi non disponibile.") }
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = accessibility
        guard SecItemAdd(q as CFDictionary,nil) == errSecSuccess else { throw FRBError("Salvataggio nel Portachiavi fallito.") }
    }
    static func clearAppCredentials() throws {
        var service = query("")
        service.removeValue(forKey: kSecAttrAccount as String)
        let status = SecItemDelete(service as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw FRBError("Sblocca il dispositivo e riprova a cancellare le credenziali.")
        }
    }
    static func remove(_ id: String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw FRBError("Eliminazione della chiave fallita.") }
    }
}

// Credentials never follow redirects to a different origin.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum HTTP {
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw Status(code: (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
    struct Status: LocalizedError {
        let code: Int
        var errorDescription: String? { "Il servizio ha risposto con il codice HTTP \(code)." }
    }
}

enum Server {
    static func request(_ path: String) throws -> URLRequest {
        let base = UserDefaults.standard.string(forKey:"backend") ?? ""
        guard let url = URL(string:base), url.scheme == "https", url.host != nil, url.user == nil,
              let token = Vault.read("server:" + base), !token.isEmpty else {
            throw FRBError("Configura indirizzo HTTPS e token del servizio in Impostazioni.")
        }
        var req = URLRequest(url:url.appendingPathComponent(path))
        req.setValue("Bearer " + token, forHTTPHeaderField:"Authorization")
        return req
    }

    struct Feed: Decodable { let items: [Bulletin]; let lastSync: String }
    @MainActor static func refresh(_ context: ModelContext) async throws -> String {
        let data = try await HTTP.send(request("v1/circulars"))
        let feed = try JSONDecoder().decode(Feed.self, from:data)
        let existing = try context.fetch(FetchDescriptor<SavedBulletin>())
        var known = Dictionary(uniqueKeysWithValues:existing.map { ($0.source,$0) })
        for item in feed.items {
            if let row = known[item.id] {
                if row.value != item {
                    try row.update(item)
                    row.summary = ""
                }
            } else {
                let row = try SavedBulletin(item)
                context.insert(row)
                known[item.id] = row
            }
        }
        try context.save()
        return feed.lastSync
    }
    static var bundledPushURL:URL? {
        validEndpoint(Bundle.main.object(forInfoDictionaryKey:"FRBPushURL") as? String ?? "")
    }
    static func validEndpoint(_ value:String) -> URL? {
        guard !value.contains(where: { $0.isWhitespace }), let u = URL(string:value),u.scheme == "https",u.host?.isEmpty == false,u.user == nil,u.password == nil,u.query == nil,u.fragment == nil else { return nil }
        return u
    }
    static var pushURL:URL? {
        validEndpoint(UserDefaults.standard.string(forKey:"pushServer") ?? "") ?? bundledPushURL
    }
    static var wantsRemote: Bool {
        UserDefaults.standard.bool(forKey: "circularRemote") || UserDefaults.standard.bool(forKey: "gmailRemote")
    }
    static var hasPushService:Bool { pushURL != nil }
    static var pushEnrolled:Bool {
        guard let endpoint = pushURL else { return false }
        return UserDefaults.standard.string(forKey:"pushEnrollment") == endpoint.absoluteString
    }
    static var mailEnrolled:Bool {
        let prefs = UserDefaults.standard
        guard let endpoint = pushURL, let address = prefs.string(forKey:"gmail.address") else { return false }
        return prefs.string(forKey:"mailEndpoint") == endpoint.absoluteString && prefs.string(forKey:"mailAddress") == address
    }
    static func subscription(_ endpoint:URL, token:String, enabled:Bool, address:String? = nil) async throws {
        let prefs = UserDefaults.standard
        var req = URLRequest(url:endpoint.appendingPathComponent(address == nil ? "v1/device" : "v1/mail-device"))
        req.httpMethod = "PUT"
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        var data:[String:Any] = ["token":token,"enabled":enabled]
        guard let secret = Vault.read("push-service:" + endpoint.absoluteString), !secret.isEmpty else {
            throw FRBError("Salva il token del servizio personale per gestire le push.")
        }
        req.setValue("Bearer " + secret,forHTTPHeaderField:"Authorization")
        if let address {
            data["address"] = address
        } else {
            data["quietStart"] = prefs.integer(forKey:"quietStart")
            data["quietEnd"] = prefs.integer(forKey:"quietEnd")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject:data)
        do { _ = try await HTTP.send(req) }
        catch let status as HTTP.Status {
            switch status.code {
            case 401: throw FRBError("Il servizio ha rifiutato il token personale.")
            case 409: throw FRBError("Sul servizio è collegata un’altra casella Gmail.")
            case 503: throw FRBError("Il servizio non è pronto. Verifica le credenziali sul server.")
            default: throw status
            }
        }
    }

    static func testPush() async throws {
        guard let endpoint = pushURL, let token = Vault.read("apns") else {
            throw FRBError("Collega il servizio e attendi la registrazione del dispositivo.")
        }
        guard let secret = Vault.read("push-service:" + endpoint.absoluteString) else {
            throw FRBError("Salva il token personale del servizio per inviare una prova.")
        }
        var req = URLRequest(url:endpoint.appendingPathComponent("v1/push-test"))
        req.httpMethod = "POST"
        req.setValue("Bearer " + secret,forHTTPHeaderField:"Authorization")
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.httpBody = try JSONEncoder().encode(["token":token])
        _ = try await HTTP.send(req)
    }

    // Preference changes and token callbacks can overlap. Apply them in order.
    @MainActor private static var pendingUpdate: Task<Void,Never>?
    @MainActor static func updateSubscriptions() async {
        let previous = pendingUpdate
        let update = Task { @MainActor in
            await previous?.value
            await syncSubscription(mail:false)
            await syncSubscription(mail:true)
        }
        pendingUpdate = update
        await update.value
    }
    @MainActor private static func syncSubscription(mail:Bool) async {
        let prefs = UserDefaults.standard
        let endpointKey = mail ? "mailEndpoint" : "pushEnrollment"
        let tokenKey = mail ? "mailDeviceToken" : "circularDeviceToken"
        let statusKey = mail ? "mailPushStatus" : "pushStatus"
        let endpoint = pushURL
        let currentToken = Vault.read("apns")
        let oldEndpoint = prefs.string(forKey:endpointKey).flatMap(validEndpoint)
        let oldToken = Vault.read(tokenKey) ?? prefs.string(forKey:tokenKey) ?? currentToken
        let address = mail ? prefs.string(forKey:"gmail.address") : nil
        let oldAddress = mail ? prefs.string(forKey:"mailAddress") : nil
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let enabled = [.authorized, .provisional, .ephemeral].contains(status)
            && prefs.bool(forKey:mail ? "gmailRemote" : "circularRemote") && (!mail || address != nil)
        do {
            if oldEndpoint != nil && (oldToken == nil || (mail && oldAddress == nil)) {
                throw FRBError("Iscrizione non verificabile. Sblocca il dispositivo e riprova.")
            }
            if let oldEndpoint,let oldToken,
               !enabled || oldEndpoint != endpoint || oldToken != currentToken || oldAddress != address {
                try await subscription(oldEndpoint,token:oldToken,enabled:false,address:oldAddress)
                try Vault.remove(tokenKey)
                prefs.removeObject(forKey:endpointKey)
                prefs.removeObject(forKey:tokenKey)
                if mail { prefs.removeObject(forKey:"mailAddress") }
            }
            guard enabled,let endpoint else { prefs.removeObject(forKey:statusKey); return }
            guard let currentToken else { throw FRBError("In attesa della registrazione con Apple.") }
            try Vault.put(currentToken, tokenKey, accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
            try await subscription(endpoint,token:currentToken,enabled:true,address:address)
            prefs.set(endpoint.absoluteString,forKey:endpointKey)
            prefs.removeObject(forKey:tokenKey)
            if mail { prefs.set(address,forKey:"mailAddress") }
            prefs.set("Iscrizione confermata dal servizio.",forKey:statusKey)
        } catch { prefs.set(error.localizedDescription,forKey:statusKey) }
    }
}

final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        if !FRBApp.testing {
            let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier:Self.refreshID,using:nil) { task in
                guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success:false); return }
                guard Self.profileReady else { refresh.setTaskCompleted(success:true); return }
                Self.schedule()
                let work = Task { @MainActor in
                    do {
                        async let mailOK = Gmail.shared.checkMail()
                        let container = try ModelContainer(for:SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,Participant.self,SchoolFile.self,ChatLine.self)
                        let sync = CircularSync.shared
                        if CircularSync.automatic { await sync.refresh(container.mainContext,background:true) }
                        let checkedMail = await mailOK
                        if !Task.isCancelled { UserDefaults.standard.set(Date.now.timeIntervalSince1970,forKey:"backgroundChecked") }
                        refresh.setTaskCompleted(success:(!CircularSync.automatic || sync.succeeded) && checkedMail && !Task.isCancelled)
                    } catch { refresh.setTaskCompleted(success:false) }
                }
                refresh.expirationHandler = { work.cancel() }
            }
            if registered {
                Self.scheduleIfNeeded()
            } else {
                Self.log.error("Registrazione del controllo circolari in background fallita.")
            }
        }
        return true
    }
    private static let log = Logger(subsystem:Bundle.main.bundleIdentifier ?? "FRB", category:"CircolariBackground")
    // A sideloading tool may change the bundle ID after Xcode expands the plist.
    static let refreshID = (Bundle.main.object(forInfoDictionaryKey:"BGTaskSchedulerPermittedIdentifiers") as? [String])?.first { $0.hasSuffix(".circolari") }
        ?? (Bundle.main.bundleIdentifier ?? "FRB") + ".circolari"
    nonisolated static var profileReady: Bool {
        UserDefaults.standard.integer(forKey: "privacyNotice") == PrivacyNotice.version &&
            FileManager.default.fileExists(atPath: AccountSession.profileURL.path)
    }
    static func scheduleIfNeeded() {
        guard !FRBApp.testing, profileReady else { return }
        let identifier = refreshID
        BGTaskScheduler.shared.getPendingTaskRequests { requests in
            guard !requests.contains(where:{ $0.identifier == identifier }) else { return }
            Task { @MainActor in schedule() }
        }
    }
    static func schedule() {
        guard profileReady else { return }
        let request = BGAppRefreshTaskRequest(identifier:refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow:900)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.error("Richiesta di aggiornamento circolari fallita: \(error.localizedDescription, privacy: .public)")
        }
    }
    // Never request permission on launch. Only a switch in Settings may ask.
    @MainActor static func enableNotifications() async {
        guard !FRBApp.testing, profileReady else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if Server.wantsRemote && Server.hasPushService && [.authorized,.provisional,.ephemeral].contains(status) {
            UIApplication.shared.registerForRemoteNotifications()
        }
        await Server.updateSubscriptions()
    }
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            ModelDownload.shared.attachBackgroundCompletion(identifier: identifier, completionHandler: completionHandler)
        }
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            guard Self.profileReady, Server.wantsRemote else { return }
            do {
                try Vault.put(deviceToken.map { String(format:"%02x",$0) }.joined(), "apns", accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
                await Server.updateSubscriptions()
            } catch { UserDefaults.standard.set(error.localizedDescription,forKey:"pushStatus") }
        }
    }
    func application(_ application:UIApplication, didFailToRegisterForRemoteNotificationsWithError error:Error) {
        UserDefaults.standard.set("Registrazione APNs fallita. Controlla rete e firma.",forKey:"mailPushStatus")
        UserDefaults.standard.set("Registrazione APNs fallita. Controlla rete e firma.",forKey:"pushStatus")
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.content.userInfo["gmail"] as? Bool == true {
            let mailbox = response.notification.request.content.userInfo["mailbox"] as? String
            UserDefaults.standard.set(mailbox ?? "primary", forKey: "openMailbox")
            UserDefaults.standard.set(true,forKey:"openGmail")
        } else if let source = response.notification.request.content.userInfo["url"] as? String {
            UserDefaults.standard.set(source,forKey:"openCircular")
        }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound])
    }
}

