import SwiftUI
import SwiftData
import Combine
import FirebaseCore
import FirebaseFirestore
import FirebaseAuth
import FirebaseMessaging
import FirebaseAppCheck
import CryptoKit
import LocalAuthentication
import UserNotifications
import BackgroundTasks

enum CloudSettings {
    struct Client: Codable, Equatable {
        let appID, sender, key: String

        var valid: Bool {
            sender.range(of: "^[0-9]+$", options: .regularExpression) != nil &&
            appID.range(of: "^1:" + sender + ":ios:[A-Za-z0-9_-]+$", options: .regularExpression) != nil &&
            key.range(of: "^A[A-Za-z0-9_-]{38}$", options: .regularExpression) != nil
        }

        // Una rifirma può riscrivere Info.plist. Non mescolare campi di due configurazioni.
        func resolved(backup: Data?) throws -> Client {
            if valid { return self }
            if let backup, let copy = try? PropertyListDecoder().decode(Client.self, from: backup), copy.valid {
                return copy
            }
            throw FRBError(CloudSettings.configurationMessage)
        }
    }

    static let configurationMessage = "Questa copia di FRB non contiene una configurazione valida per gli account. Aggiorna l’app con l’IPA privata senza disinstallarla."
    private static let backupURL = Bundle.main.url(forResource: "FRBClient", withExtension: "plist")
    private static let bundled = Client(appID: setting("FRBFirebaseAppID"),
                                        sender: setting("FRBFirebaseSender"), key: setting("FRBFirebaseKey"))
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
    static let enabled = emulator || formTest || backupURL != nil ||
        !bundled.appID.isEmpty || !bundled.sender.isEmpty || !bundled.key.isEmpty ||
        UserDefaults.standard.bool(forKey:"frb.accountBound")
    static let attest = !emulator && setting("FRBAttest") == "YES"
    static let messaging = !emulator && setting("FRBMessaging") == "YES"
    @MainActor static func configure(testing:Bool = false) throws {
        #if DEBUG && targetEnvironment(simulator)
        if testing && FirebaseApp.app() != nil { throw FRBError("Il test richiede un simulatore pulito.") }
        let emulator = testing || Self.emulator
        #else
        let emulator = false
        #endif
        if formTest { return }
        if FirebaseApp.app() != nil { return }
        // Firebase Installations validates the shape even with Auth and Firestore on loopback.
        let client: Client
        if emulator {
            client = Client(appID: "1:1234567890:ios:0123456789abcdef", sender: "1234567890",
                            key: "A" + String(repeating: "0", count: 38))
        } else {
            let backup = backupURL.flatMap { try? Data(contentsOf: $0) }
            client = try bundled.resolved(backup: backup)
        }
        // Do not let the SDK choose a debug provider on its own.
        AppCheck.setAppCheckProviderFactory(!emulator && attest ? FRBAttestation() : nil)
        let options = FirebaseOptions(googleAppID:client.appID, gcmSenderID:client.sender)
        options.apiKey = client.key
        options.projectID = emulator ? "demo-frb" : "frb-francesco-redi"
        FirebaseApp.configure(options:options)
        let db = Firestore.firestore()
        let settings = db.settings
        settings.cacheSettings = MemoryCacheSettings()
        #if DEBUG && targetEnvironment(simulator)
        if emulator {
            Auth.auth().useEmulator(withHost:"127.0.0.1",port:9099)
            // Emulator Suite serves plaintext gRPC only on the simulator loopback.
            settings.host = "127.0.0.1:8080"
            settings.isSSLEnabled = false
        }
        #endif
        db.settings = settings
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
    let authorized: Bool?
    var photoVersion: String? = nil
    var campuses: [String] {
        let names = groups.compactMap { $0.split(separator:"|").first.map(String.init) }
        return Set(names + (site.isEmpty ? [] : [site])).sorted()
    }
    var groups: [String] { role == .student && authorized != true ? [] : classes }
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
    var read: Bool
    let created: Double
}
struct SchoolStatus: Decodable {
    let user: SchoolUser?
    let admin, boards, paused, maintenance: Bool
    let portal: PortalOptions?
    let readOnly: Bool?
    var notices: [FRBNotice]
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

struct PasswordRequirements {
    let length, uppercase, lowercase, digit: Bool
    init(_ value: String) {
        length = (12...4096).contains(value.count)
        uppercase = value.contains { $0.isASCII && $0.isUppercase }
        lowercase = value.contains { $0.isASCII && $0.isLowercase }
        digit = value.utf8.contains { (48...57).contains($0) }
    }
    var satisfied: Bool { length && uppercase && lowercase && digit }
}

@MainActor final class CloudAccount: ObservableObject {
    static let shared = CloudAccount()
    @Published var status: SchoolStatus?
    @Published var school: PrivateSchool?
    @Published var signedIn = false
    @Published private(set) var sessionInterrupted = false
    @Published private(set) var suspensionReason: String?
    @Published private(set) var checkingSuspension = false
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
    private var watchers: [ListenerRegistration] = []
    private var watchID = UUID()
    private var background = false
    private var refreshPending = false
    private var updating = false
    @Published var hasPending = false
    private var lastAttempt = Date.distantPast
    private var failures = 0
    var admin: Bool { status?.admin == true && school != nil && !offline }
    @Published private(set) var unread = 0
    private var countedRevision: String?
    private var validated = Set<String>()

    func countUnread() async {
        guard let revision = status?.revision, countedRevision != revision, !offline,
              let uid = user?.id, user?.state != "suspended", user?.state != "deleted" else { return }
        let stamp = epoch
        do {
            let count = try await SchoolStore.unread(uid:uid)
            guard stamp == epoch, status?.revision == revision, !Task.isCancelled else { return }
            unread = count
            countedRevision = revision
        } catch { /* The full inbox can be retried on demand. */ }
    }
    var user: SchoolUser? { status?.user }
    var address: String { ready && !CloudSettings.formTest ? Auth.auth().currentUser?.email ?? "" : "" }

    static func strong(_ value:String) -> Bool {
        PasswordRequirements(value).satisfied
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
            catch {
                let problem = error as NSError
                if problem.domain.lowercased().contains("firestore") {
                    switch problem.code {
                    case 7: self.error = "Operazione non autorizzata. Verifica stato, ruolo e dati inseriti."
                    case 8: self.error = "Quota Firebase raggiunta. Riprova più tardi."
                    case 10: self.error = "Dati aggiornati da un altro dispositivo. Riapri la scheda."
                    default: self.error = "Operazione non confermata. Controlla la rete e aggiorna lo stato."
                    }
                } else { self.error = "Operazione non riuscita. Controlla i dati e la connessione, poi riprova." }
            }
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
        } catch {
            // Before SDK startup CloudAccess shows the installation instructions inline.
            if ready { failure(error) }
        }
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
            sessionInterrupted = false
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
        if status != nil, user == nil, status?.paused == false, draft.valid,
           status?.portal?.allows(draft.role) != false, status?.readOnly != true {
            try await change("apply",draft.payload)
        }
    }
    func request(_ command:String,_ input:[String:Any] = [:]) async throws -> Data {
        guard let identity = Auth.auth().currentUser else { throw CancellationError() }
        let stamp = epoch
        let result = try await SchoolStore.perform(command,input,uid:identity.uid,email:identity.email ?? "")
        guard stamp == epoch, Auth.auth().currentUser?.uid == identity.uid else { throw CancellationError() }
        return result
    }
    func fetch<T:Decodable>(_ command:String,_ input:[String:Any] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self,from:await request(command,input))
    }
    func change(_ command:String,_ input:[String:Any]) async throws {
        _ = try await request(command,input)
        if command == "apply" { draft = RegistrationData() }
        switch command {
        case "decision", "publish": break
        case "read":
            if let id = input["item"] as? String,
               let index = status?.notices.firstIndex(where:{ $0.id == id && !$0.read }) {
                status?.notices[index].read = true
                unread = max(0,unread-1)
            }
        default: try await refresh()
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    func refresh() async throws {
        guard verified, !checkingSuspension, let identity = Auth.auth().currentUser else { return }
        let stamp = epoch
        let ticket = UUID()
        refreshID = ticket
        var latest:SchoolStatus
        do { latest = try await fetch("state") }
        catch {
            guard ticket == refreshID, stamp == epoch else { throw CancellationError() }
            if Self.permissionDenied(error) {
                await checkSuspension(uid: identity.uid)
                return
            }
            failure(error)
            throw error
        }
        guard ticket == refreshID, stamp == epoch else { throw CancellationError() }
        offline = false
        suspensionReason = nil
        if let old = status, old.user?.id == latest.user?.id, !latest.paused,
           latest.user?.state == "active" { latest.notices = old.notices }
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
        await syncPhoto()
    }

    @Published private(set) var photoUnavailable = false

    func syncPhoto() async {
        guard let school, let user, let version = user.photoVersion else { return }
        let session = school.session
        let stamp = refreshID
        guard session.profile?.photoVersion != version else { photoUnavailable = false; return }
        do {
            var data: Data?
            if !version.isEmpty { data = try await SchoolStore.photo(uid: user.id, version: version) }
            guard self.school === school, stamp == refreshID, self.user?.photoVersion == version,
                  !Task.isCancelled else { return }
            try session.applyPhoto(data, version: version)
            photoUnavailable = false
        } catch {
            if self.school === school, stamp == refreshID { photoUnavailable = true }
        }
    }

    func savePhoto(_ crop: Data?, expected: String?, session: AccountSession) async throws {
        guard let school, school.session === session, let uid = user?.id,
              uid == Auth.auth().currentUser?.uid, !offline, status?.readOnly != true else {
            throw FRBError("Per salvare la foto serve una connessione e un account abilitato alle modifiche.")
        }
        let jpeg = try crop.map { try ProfilePhoto.forAccount($0) }
        let version: String
        do {
            version = try await SchoolStore.savePhoto(uid: uid, jpeg: jpeg, expected: expected)
        } catch let problem as FRBError {
            await reloadFromServer()
            throw problem
        } catch {
            throw FRBError("Foto non confermata. Controlla la connessione e riprova.")
        }
        guard self.school === school, user?.id == uid else { throw CancellationError() }
        let current = session.profile?.photoVersion
        if current == expected {
            try session.applyPhoto(jpeg, version: version)
            photoUnavailable = false
        }
        if watchers.isEmpty { await reloadFromServer() }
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
        photoUnavailable = false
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
        sessionInterrupted = false
        suspensionReason = nil
        checkingSuspension = false
        verified = false
        status = nil
        draft = RegistrationData()
        error = ""
        hasPending = false
        unread = 0
        countedRevision = nil
        offline = false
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
            _ = try await Messaging.messaging().token()
        } catch { self.error = "FCM non disponibile. Il centro notifiche resta attivo." }
    }
    func disableMessaging() async {
        try? await Messaging.messaging().deleteToken()
    }
    func inbox() async throws {
        let items: [FRBNotice] = try await fetch("inbox")
        status?.notices = items
        if items.count < 50 {
            unread = items.filter { !$0.read }.count
            countedRevision = status?.revision
        } else {
            countedRevision = nil
            await countUnread()
        }
    }
    func setBackground(_ value:Bool) {
        background = value
        if value { stopWatching() }
        else if verified {
            if status == nil || status?.maintenance == true { Task { await reloadFromServer() } }
            else { listen() }
        }
    }
    func observeMaintenance() async {
        guard let status, status.maintenance, let portal = status.portal else { return }
        // Re-evaluate the boundaries even if the configuration itself stays unchanged.
        for time in [portal.start, portal.end] {
            let delay = Double(time) / 1000 - Date.now.timeIntervalSince1970
            guard delay > 0 else { continue }
            do { try await Task.sleep(for: .seconds(delay + 0.25)) } catch { return }
            guard !background, self.status?.revision == status.revision else { return }
            await reloadFromServer()
        }
    }
    func stopWatching() {
        watchID = UUID()
        watchers.forEach { $0.remove() }
        watchers.removeAll()
        validated.removeAll()
    }
    private func reloadFromServer() async {
        if updating { refreshPending = true; return }
        updating = true
        defer { updating = false }
        repeat {
            refreshPending = false
            try? await refresh()
        } while refreshPending && verified && !background
    }
    func listen() {
        guard watchers.isEmpty, verified, !background, let uid = Auth.auth().currentUser?.uid else { return }
        let db = Firestore.firestore()
        let key = watchID
        for path in ["users/"+uid, "appConfig/settings"] {
            watchers.append(db.document(path).addSnapshotListener(includeMetadataChanges:true) { [weak self] snap, problem in
                Task { @MainActor in
                    guard let self, self.watchID == key else { return }
                    if let problem {
                        if path.hasPrefix("users/"), Self.permissionDenied(problem) {
                            await self.checkSuspension(uid: uid)
                        } else { self.failure(problem) }
                        return
                    }
                    guard let snap, !snap.metadata.hasPendingWrites else { return }
                    if snap.metadata.isFromCache {
                        self.validated.remove(path)
                        self.offline = true
                        return
                    }
                    let data = snap.data() ?? [:]
                    let revision = self.status?.revision.components(separatedBy:"/") ?? []
                    let index = path.hasPrefix("users/") ? 0 : 1
                    if revision.count != 2 || revision[index] != SchoolStore.revision(data) {
                        await self.reloadFromServer()
                    }
                    let confirmed = self.status?.revision.components(separatedBy:"/") ?? []
                    guard key == self.watchID, confirmed.count == 2,
                          confirmed[index] == SchoolStore.revision(data) else { return }
                    self.validated.insert(path)
                    if self.validated.count == 2 && self.status != nil { self.offline = false }
                }
            })
        }
        if status?.admin == true {
            watchers.append(db.collection("users").whereField("state",isEqualTo:"pending").limit(to:1)
                .addSnapshotListener { [weak self] snap, _ in
                    Task { @MainActor in
                        guard let self, self.watchID == key else { return }
                        self.hasPending = snap?.isEmpty == false
                    }
                })
        }
    }
    private static func permissionDenied(_ error: Error) -> Bool {
        let code = error as NSError
        return code.domain.lowercased().contains("firestore") && code.code == 7
    }

    // Il blocco invalida la lettura del profilo anche su un dispositivo già
    // connesso. Chiudi prima i dati privati, poi verifica l'avviso sul server.
    private func checkSuspension(uid: String) async {
        guard !checkingSuspension, verified, Auth.auth().currentUser?.uid == uid else { return }
        checkingSuspension = true
        stopWatching()
        epoch = UUID()
        let stamp = epoch
        closeSpace()
        status = nil
        hasPending = false
        unread = 0
        countedRevision = nil
        error = ""
        defer { if epoch == stamp { checkingSuspension = false } }
        do {
            let reason = try await SchoolStore.suspensionReason(uid: uid)
            guard epoch == stamp, Auth.auth().currentUser?.uid == uid else { return }
            guard let reason else { signOut(); sessionInterrupted = true; return }
            suspensionReason = reason
            offline = false
        } catch {
            guard epoch == stamp, Auth.auth().currentUser?.uid == uid else { return }
            // Una revoca ordinaria non ha avviso. Se manca la rete si può riprovare.
            failure(error)
        }
    }

    func failure(_ problem:Error) {
        if problem is CancellationError { return }
        if let local = problem as? FRBError {
            error = local.message
            return
        }
        let code = problem as NSError
        if code.domain.lowercased().contains("firestore") && [7,16].contains(code.code) ||
           code.domain == "FIRAuthErrorDomain" && [17005,17011,17017,17021].contains(code.code) {
            signOut()
            sessionInterrupted = true
            return
        }
        offline = true
        if code.domain.lowercased().contains("firestore") && code.code == 8 {
            error = "Quota Firebase raggiunta. Riprova più tardi."
        } else if problem is DecodingError {
            error = "FRB non riesce a leggere i dati dell’account. Verifica di avere l’ultima versione dell’app."
        } else {
            error = "Impossibile aggiornare l’account in questo momento. Riprova tra poco."
        }
    }
}
