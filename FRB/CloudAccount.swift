import SwiftUI
import SwiftData
import Combine
import FirebaseCore
import FirebaseAuth
import FirebaseMessaging
import FirebaseAppCheck
import CryptoKit
import LocalAuthentication
import UserNotifications
import BackgroundTasks

enum CloudSettings {
    static func setting(_ name: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: name) as? String ?? ""
    }
    static let emulator: Bool = {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-FRBEmulators")
        #else
        false
        #endif
    }()
    static let formTest: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-FRBAuthFormTest")
        #else
        false
        #endif
    }()
    static let enabled = emulator || formTest || !setting("FRBAccountURL").isEmpty ||
        UserDefaults.standard.bool(forKey:"frb.accountBound")
    static let attest = !emulator && setting("FRBAttest") == "YES"
    static let messaging = !emulator && setting("FRBMessaging") == "YES"
    static let pcHost = !emulator && setting("FRBAccountURL") == "firestore"
    static let endpoint = emulator ? URL(string:"http://127.0.0.1:8787") : Server.validEndpoint(setting("FRBAccountURL"))

    @MainActor static func configure() throws {
        if formTest { return }
        guard pcHost || endpoint != nil else { throw FRBError("Questa build richiede il servizio account FRB configurato.") }
        if FirebaseApp.app() != nil { return }
        let appID = emulator ? "1:1234567890:ios:0123456789abcdef" : setting("FRBFirebaseAppID")
        let sender = emulator ? "1234567890" : setting("FRBFirebaseSender")
        let key = emulator ? "demo-frb" : setting("FRBFirebaseKey")
        guard !appID.isEmpty, !sender.isEmpty, !key.isEmpty else { throw FRBError("Configurazione Firebase incompleta.") }
        if attest { AppCheck.setAppCheckProviderFactory(FRBAttestation()) }
        let options = FirebaseOptions(googleAppID:appID, gcmSenderID:sender)
        options.apiKey = key
        options.projectID = emulator ? "demo-frb" : "frb-francesco-redi"
        FirebaseApp.configure(options:options)
        if emulator { Auth.auth().useEmulator(withHost:"127.0.0.1",port:9099) }
        Auth.auth().languageCode = "it"
    }
}

private final class FRBAttestation: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? { AppAttestProvider(app:app) }
}

// Each authenticated UID maps to one private container. The pre-Firebase archive
// stays in place and can be bound once, following local device authentication.
enum FRBSpace {
    private static let mutex = NSLock()
    private static var selected: String? = nil
    static var scope: String? { mutex.withLock { selected } }
    static var available: Bool { !CloudSettings.enabled || scope != nil }
    static func select(_ value:String?) { mutex.withLock { selected = value } }
    static var legacyFile: URL { URL.applicationSupportDirectory.appendingPathComponent("FRBProfile.plist") }
    static var binding: URL { URL.applicationSupportDirectory.appendingPathComponent("FRBLegacyOwner") }
    static func key(_ uid:String) -> String {
        let project = CloudSettings.emulator ? "demo-frb" : "frb-francesco-redi"
        return SHA256.hash(data:Data((project + "/" + uid).utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func storageDomain(bundle:String,scope:String?) -> String {
        let name = scope ?? "signed-out"
        return name == "legacy" ? bundle : bundle + ".profile." + name
    }
    static var domain: String {
        let bundle = Bundle.main.bundleIdentifier ?? "FRB"
        return CloudSettings.enabled ? storageDomain(bundle:bundle,scope:scope) : bundle
    }
    static var defaults: UserDefaults {
        let name = domain
        return name == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName:name)!
    }
    static var profile: URL {
        guard CloudSettings.enabled, scope != "legacy" else { return legacyFile }
        return URL.applicationSupportDirectory.appendingPathComponent(domain, isDirectory:true)
            .appendingPathComponent("FRBProfile.plist")
    }
    static func owner(at url:URL = binding) throws -> String? {
        do { return try String(contentsOf:url, encoding:.utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }
    static func bind(_ key:String, at url:URL = binding) throws {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data(key.utf8).write(to:url,options:[.withoutOverwriting,.completeFileProtection])
    }
    static func container(legacy:Bool, directory:URL? = nil) throws -> ModelContainer {
        let schema = Schema([SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,
                             Participant.self,SchoolFile.self,ChatLine.self])
        if legacy { return try ModelContainer(for:schema) }
        let dir = directory ?? profile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let config = ModelConfiguration(schema:schema,url:dir.appendingPathComponent("private.store"),cloudKitDatabase:.none)
        return try ModelContainer(for:schema,configurations:[config])
    }
}

enum SchoolRole: String, Codable, CaseIterable {
    case none, student, representative, teacher, admin
    static let publicChoices: [Self] = [.student,.representative,.teacher]
    var label: String {
        switch self {
        case .none: "Nessuno"
        case .student: "Studente"
        case .representative: "Rappresentante di classe"
        case .teacher: "Docente"
        case .admin: "Amministratore"
        }
    }
}

struct SchoolUser: Decodable, Identifiable, Equatable {
    let id, first, last, email, state, reason, site, section, track: String
    let requested, role: SchoolRole
    let classes: [String]
    let material: Bool
    let version: Int
    let created: Double
    var date: Date { Date(timeIntervalSince1970:created/1000) }
    var name: String { first + " " + last }
    var displayRole: SchoolRole { role == .none ? requested : role }
    var label: String {
        switch state {
        case "active": "Attivo"
        case "suspended": "Account sospeso"
        case "pending": "In attesa di approvazione"
        case "rejected": "Registrazione rifiutata"
        case "correction": "Correzione richiesta"
        case "deleted": "Account eliminato"
        default: "Accesso non disponibile"
        }
    }
}
struct FRBNotice: Decodable, Identifiable {
    let id, title, action, classId: String
    let read: Bool
    let created: Double
}
struct SchoolStatus: Decodable {
    let user: SchoolUser?
    let admin, refresh, boards, paused, maintenance: Bool
    let notices: [FRBNotice]
    let revision: String
}

@MainActor final class PrivateSchool {
    let store: ModelContainer
    let session: AccountSession
    let agenda: Agenda
    let key: String
    init(key:String,user:SchoolUser,legacy:Bool) throws {
        self.key = key
        store = try FRBSpace.container(legacy:legacy)
        session = AccountSession(file:FRBSpace.profile)
        agenda = Agenda()
        switch session.state {
        case .registration:
            let details = ProfileDetails(firstName:user.first,lastName:user.last,
                schoolClass:[user.section,user.track].filter{ !$0.isEmpty }.joined(separator:" "),
                site:SchoolSite(rawValue:user.site))
            try session.register(email:user.email,details:details)
        case .active: break
        default: throw FRBError("Sblocca il dispositivo e riprova. Il profilo non è stato modificato.")
        }
        FRBSpace.defaults.set(PrivacyNotice.version,forKey:"privacyNotice")
        if !CloudSettings.emulator { UserDefaults.standard.set(true,forKey:"frb.accountBound") }
    }
}

@MainActor final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()
    @Published var status: SchoolStatus?
    @Published var school: PrivateSchool?
    @Published var signedIn = false
    @Published var verified = false
    @Published var migration = false
    @Published var error = ""
    @Published var busy = false
    @Published var loading = true
    @Published var openInbox = false
    @Published var offline = false
    @Published var ready = false
    @Published var draft = RegistrationData()
    private var epoch = UUID()
    private var refreshID = UUID()
    private var watcher: Task<Void,Never>?
    private var lastAttempt = Date.distantPast
    private var failures = 0
    private var currentToken: String?
    var admin: Bool { status?.admin == true && school != nil && !offline }
    var unread: Int { status?.notices.filter { !$0.read }.count ?? 0 }
    var user: SchoolUser? { status?.user }
    var address: String { ready && !CloudSettings.formTest ? Auth.auth().currentUser?.email ?? "" : "" }

    static func strong(_ value:String) -> Bool {
        (12...4096).contains(value.count) && value.contains(where: { $0.isASCII && $0.isUppercase }) &&
        value.contains(where: { $0.isASCII && $0.isLowercase }) && value.utf8.contains { (48...57).contains($0) }
    }
    func run(_ action:@escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError {}
            catch let failure as FRBError { error = failure.localizedDescription }
            catch { self.error = "Operazione non riuscita. Controlla i dati e la connessione, poi riprova." }
        }
    }
    func start() async {
        defer { loading = false }
        do {
            WidgetSharing.publish(nil,force:true)
            try CloudSettings.configure()
            ready = true
            guard !CloudSettings.formTest, let identity = Auth.auth().currentUser else { return }
            signedIn = true
            verified = identity.isEmailVerified
            if verified { try await refresh() }
        } catch { failure(error) }
    }
    func login(_ email:String,_ password:String,create:Bool) async throws {
        guard ready, !CloudSettings.formTest else { throw FRBError("Accesso non disponibile in questa configurazione.") }
        guard LocalAccount.validEmail(email), !password.isEmpty else { throw FRBError("Controlla email e password.") }
        guard Date.now.timeIntervalSince(lastAttempt) >= min(60,pow(2,Double(min(failures,6)))) else {
            throw FRBError("Attendi qualche secondo prima di riprovare.")
        }
        lastAttempt = .now
        do {
            let identity: FirebaseAuth.User
            if create {
                guard Self.strong(password) else { throw FRBError("Scegli una password più sicura.") }
                identity = try await Auth.auth().createUser(withEmail:email,password:password).user
            } else {
                draft = RegistrationData()
                identity = try await Auth.auth().signIn(withEmail:email,password:password).user
            }
            failures = 0
            signedIn = true
            verified = identity.isEmailVerified
            if create { try await identity.sendEmailVerification() }
            if verified { try await refresh() }
        } catch {
            failures += 1
            if signedIn { throw FRBError("Account presente. Riprova la verifica o aggiorna lo stato.") }
            throw FRBError("Accesso non riuscito. Controlla i dati o recupera la password.")
        }
    }
    func verify() async throws {
        guard let identity = Auth.auth().currentUser else { return }
        try await identity.reload()
        guard identity.isEmailVerified else { throw FRBError("Apri il link ricevuto per email, poi riprova.") }
        _ = try await identity.getIDToken(forcingRefresh:true)
        verified = true
        try await refresh()
        // Only submit the form confirmed for this identity in this session.
        // On a cold start no draft is persisted, so the user confirms the form again.
        if status != nil, user == nil, status?.paused == false, draft.valid {
            try await change("apply",draft.payload)
        }
    }
    func request(_ command:String,_ input:[String:Any] = [:]) async throws -> Data {
        guard let identity = Auth.auth().currentUser else { throw CancellationError() }
        let stamp = epoch
        if CloudSettings.pcHost { return try await firebaseCall(command,input,identity:identity,stamp:stamp) }
        guard let base = CloudSettings.endpoint else { throw CancellationError() }
        var req = URLRequest(url:base.appendingPathComponent("v1").appendingPathComponent(command))
        req.httpMethod = "POST"
        req.timeoutInterval = command == "watch" ? 60 : 25
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue("Bearer " + (try await identity.getIDToken()),forHTTPHeaderField:"Authorization")
        if CloudSettings.attest {
            let attestation = try await AppCheck.appCheck().token(forcingRefresh:false)
            req.setValue(attestation.token,forHTTPHeaderField:"X-Firebase-AppCheck")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject:input)
        guard stamp == epoch else { throw CancellationError() }
        let (data,response) = try await HTTP.session.data(for:req)
        guard stamp == epoch else { throw CancellationError() }
        return try checkedResponse((response as? HTTPURLResponse)?.statusCode,data)
    }
    private func checkedResponse(_ code:Int?,_ data:Data) throws -> Data {
        switch code {
        case 200: return data
        case 401: signOut(); throw FRBError("Sessione scaduta. Accedi nuovamente.")
        case 403: throw FRBError("Operazione non autorizzata. Verifica il tuo account.")
        case 409: throw FRBError("I dati sono cambiati. Aggiorna la schermata.")
        case 429: throw FRBError("Troppi tentativi. Attendi un minuto.")
        case 408: throw FRBError("Richiesta scaduta. Aggiorna lo stato.")
        case 413: throw FRBError("Esportazione troppo grande per il servizio di prova.")
        case 400: throw FRBError("Controlla i campi e la classe selezionata.")
        default: throw FRBError("Servizio account temporaneamente non disponibile.")
        }
    }
    // On the PC deployment, only Firebase endpoints receive network traffic.
    // Use non-persistent REST calls so iOS never queues an offline administrative action.
    static func relayCommit(_ command:String,_ input:[String:Any],claims:[String:Any],
                            name:String,nonce:String) throws -> Data {
        guard input["password"] == nil, input["idToken"] == nil, input["refreshToken"] == nil else {
            throw FRBError("Credenziali non ammesse nella richiesta.")
        }
        let data=try JSONSerialization.data(withJSONObject:input)
        guard data.count <= 16384, let email=claims["email"] as? String,
              let login=claims["auth_time"] as? NSNumber else { throw FRBError("Controlla i dati e l’accesso.") }
        let version=(claims["frbVersion"] as? NSNumber)?.stringValue ?? "0"
        let values:[String:[String:String]] = [
            "phase":["stringValue":"queued"],"nonce":["stringValue":nonce],
            "command":["stringValue":command],"body":["stringValue":String(decoding:data,as:UTF8.self)],
            "email":["stringValue":email],"authTime":["integerValue":login.stringValue],
            "version":["integerValue":version],"role":["stringValue":claims["frbRole"] as? String ?? "none"]
        ]
        let update:[String:Any]=["name":name,"fields":values]
        let transform=["fieldPath":"created","setToServerValue":"REQUEST_TIME"]
        let write:[String:Any]=["update":update,"updateTransforms":[transform]]
        return try JSONSerialization.data(withJSONObject:["writes":[write]])
    }
    private var sending = false
    private func firebaseCall(_ command:String,_ input:[String:Any],identity:FirebaseAuth.User,
                              stamp:UUID) async throws -> Data {
        guard identity.uid.range(of:"^[A-Za-z0-9_-]{1,128}$",options:.regularExpression) != nil else {
            throw FRBError("Identificativo Firebase non supportato.")
        }
        let watch = command == "watch"
        if watch { try await Task.sleep(for:.seconds(20)) }
        else {
            while sending { try await Task.sleep(for:.milliseconds(100)) }
            sending = true
        }
        defer { if !watch { sending=false } }
        try Task.checkCancellation()
        guard stamp == epoch else { throw CancellationError() }
        let result = try await identity.getIDTokenResult(forcingRefresh:false)
        let root = "projects/frb-francesco-redi/databases/(default)/documents"
        let slot = "/frbJobs/" + identity.uid
        func send(_ path:String,body:Data? = nil) async throws -> [String:Any] {
            try Task.checkCancellation()
            guard stamp == epoch, let url = URL(string:"https://firestore.googleapis.com/v1/"+root+path) else {
                throw CancellationError()
            }
            var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
            req.setValue("Bearer "+result.token,forHTTPHeaderField:"Authorization")
            if CloudSettings.attest {
                let attestation = try await AppCheck.appCheck().token(forcingRefresh:false)
                req.setValue(attestation.token,forHTTPHeaderField:"X-Firebase-AppCheck")
            }
            if let body {
                req.httpMethod="POST"
                req.httpBody=body
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            }
            guard stamp == epoch else { throw CancellationError() }
            let (data,response) = try await HTTP.session.data(for:req)
            guard stamp == epoch else { throw CancellationError() }
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                return try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
            case 404 where body == nil: return [:]
            case 401: signOut(); throw FRBError("Sessione scaduta. Accedi nuovamente.")
            case 403: throw FRBError("Richiesta non consentita o già in corso. Aggiorna lo stato prima di riprovare.")
            case 429: throw FRBError("Limite Firebase raggiunto. Riprova più tardi.")
            default: throw FRBError("Firebase non disponibile. Controlla la connessione.")
            }
        }
        func fields(_ path:String) async throws -> [String:[String:String]] {
            let doc = try await send(path)
            return doc["fields"] as? [String:[String:String]] ?? [:]
        }
        if watch {
            let signal = try await fields("/signals/"+identity.uid)["revision"]?["stringValue"] ?? ""
            let config = try await fields("/frbMeta/config")["revision"]?["stringValue"] ?? ""
            let changed = (signal+":"+config) != (input["revision"] as? String)
            return try JSONSerialization.data(withJSONObject:["changed":changed])
        }
        let nonce=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
        let commit=try Self.relayCommit(command,input,claims:result.claims,name:root+slot,nonce:nonce)
        _ = try await send(":commit",body:commit)
        let deadline = Date().addingTimeInterval(24)
        for milliseconds in [350,650,1000,1500,2200,3200,4100,5000,5200] {
            try await Task.sleep(for:.milliseconds(milliseconds))
            if Date() > deadline { break }
            let doc = try await fields(slot)
            guard doc["nonce"]?["stringValue"] == nonce else {
                throw FRBError("Richiesta sostituita o scaduta. Controlla lo stato prima di riprovare.")
            }
            if doc["phase"]?["stringValue"] == "done",
               let code=doc["code"]?["integerValue"], let payload=doc["result"]?["stringValue"] {
                return try checkedResponse(Int(code),Data(payload.utf8))
            }
        }
        throw FRBError("Il PC di FRB non risponde. Aggiorna lo stato prima di riprovare.")
    }
    func fetch<T:Decodable>(_ command:String,_ input:[String:Any] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self,from:await request(command,input))
    }
    func change(_ command:String,_ input:[String:Any]) async throws {
        _ = try await request(command,input)
        if command == "apply" { draft = RegistrationData() }
        try await refresh()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    func refresh() async throws {
        guard verified, let identity = Auth.auth().currentUser else { return }
        let stamp = epoch
        let ticket = UUID()
        refreshID = ticket
        var latest:SchoolStatus = try await fetch("state")
        if latest.refresh {
            _ = try await identity.getIDToken(forcingRefresh:true)
            latest = try await fetch("state")
        }
        guard ticket == refreshID, stamp == epoch, !latest.refresh else { throw CancellationError() }
        offline = false
        status = latest
        if let user = latest.user, user.state == "active", !latest.paused {
            guard user.id == identity.uid else { closeSpace(); throw CancellationError() }
            if school == nil {
                let key = FRBSpace.key(identity.uid)
                let owner = try FRBSpace.owner()
                if owner == nil && !CloudSettings.emulator &&
                    !UserDefaults.standard.bool(forKey:"frb.fresh."+key) {
                    let legacy = try FRBSpace.container(legacy:true)
                    let privateRecords = try LocalData.hasPrivateArchive(legacy.mainContext)
                    let hasArchive = FileManager.default.fileExists(atPath:FRBSpace.legacyFile.path) ||
                        privateRecords || !MailAccount.stored(in:.standard).isEmpty
                    migration = hasArchive
                }
                if !migration { try mount(user,key:key,legacy:owner == key) }
            }
        } else { closeSpace() }
        listen()
    }
    func chooseArchive(_ importExisting:Bool) async throws {
        guard let uid = Auth.auth().currentUser?.uid, uid == user?.id, migration else { return }
        let key = FRBSpace.key(uid)
        if importExisting {
            let granted = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason:"Associa definitivamente i dati già presenti a questo account FRB")
            guard granted, uid == Auth.auth().currentUser?.uid, migration else { return }
            try FRBSpace.bind(key)
        } else {
            UserDefaults.standard.set(true,forKey:"frb.fresh."+key)
        }
        migration = false
        try await refresh()
    }
    private func mount(_ user:SchoolUser,key:String,legacy:Bool) throws {
        FRBSpace.select(legacy ? "legacy" : key)
        do {
            Gmail.switchSpace()
            school = try PrivateSchool(key:key,user:user,legacy:legacy)
        } catch { FRBSpace.select(nil); Gmail.switchSpace(); throw error }
    }
    private func closeSpace() {
        migration = false
        openInbox = false
        if school != nil {
            school?.agenda.invalidate()
            school = nil
            CircularSync.shared.invalidate()
            FRBSpace.select(nil)
            Gmail.switchSpace()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:PushDelegate.refreshID)
            UIApplication.shared.unregisterForRemoteNotifications()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        }
        WidgetSharing.publish(nil,force:true)
    }
    func signOut() {
        stopWatching()
        epoch = UUID()
        closeSpace()
        signedIn = false
        verified = false
        status = nil
        draft = RegistrationData()
        error = ""
        currentToken = nil
        if CloudSettings.messaging && ready {
            Messaging.messaging().isAutoInitEnabled = false
            Messaging.messaging().deleteToken { _ in }
        }
        do { try Auth.auth().signOut() }
        catch { self.error = "Sblocca il dispositivo e riprova la disconnessione." }
    }
    func logout() async {
        if CloudSettings.messaging { await disableMessaging() }
        if school != nil && Server.wantsRemote {
            FRBSpace.defaults.set(false,forKey:"circularRemote")
            FRBSpace.defaults.set(false,forKey:"gmailRemote")
            await Server.updateSubscriptions()
        }
        signOut()
    }
    func registerMessaging(_ apns:Data) async {
        guard ready, school != nil else { return }
        Messaging.messaging().apnsToken = apns
        do {
            let token = try await Messaging.messaging().token()
            await device(token)
        } catch { self.error = "FCM non disponibile. Il centro notifiche resta attivo." }
    }
    func disableMessaging() async {
        if let currentToken { _ = try? await request("device",["token":currentToken,"remove":true]) }
        currentToken = nil
        try? await Messaging.messaging().deleteToken()
    }
    func device(_ token:String) async {
        guard signedIn, verified, FRBSpace.defaults.bool(forKey:"frb.push") else { return }
        do {
            _ = try await request("device",["token":token])
            currentToken = token
        } catch { self.error = "Push non registrate. Consulta il centro notifiche." }
    }
    func stopWatching() { watcher?.cancel(); watcher = nil }
    func listen() {
        guard watcher == nil, verified else { return }
        watcher = Task {
            while !Task.isCancelled && verified {
                do {
                    if offline { try await refresh() }
                    let data = try await request("watch",["revision":status?.revision ?? ""])
                    try Task.checkCancellation()
                    if (try JSONSerialization.jsonObject(with:data) as? [String:Bool])?["changed"] == true {
                        try await refresh()
                    }
                } catch {
                    if Task.isCancelled || !verified { break }
                    failure(error)
                    try? await Task.sleep(for:.seconds(15))
                }
            }
        }
    }
    func failure(_ problem:Error) {
        if problem is CancellationError { return }
        if (problem as NSError).domain == "FIRAuthErrorDomain" { signOut(); return }
        offline = true
        error = "Impossibile aggiornare l’account. Riprova quando sei online."
    }
}
