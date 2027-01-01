import Foundation
import Combine
#if DEBUG
import UIKit
#endif

struct ProfileDetails: Codable, Equatable {
    var firstName = ""
    var lastName = ""
    var schoolClass = ""
    var site: SchoolSite?
    var photo: Data?

    var trimmed: Self {
        Self(firstName: firstName.trimmingCharacters(in: .whitespacesAndNewlines),
             lastName: lastName.trimmingCharacters(in: .whitespacesAndNewlines),
             schoolClass: schoolClass.trimmingCharacters(in: .whitespacesAndNewlines),
             site: site,
             photo: photo)
    }

    var schoolLabel: String {
        [trimmed.schoolClass, site?.rawValue ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var initials: String {
        let clean = trimmed
        return (String(clean.firstName.prefix(1)) + String(clean.lastName.prefix(1))).uppercased()
    }

    func validated() throws -> Self {
        let clean = trimmed
        guard !clean.firstName.isEmpty else { throw FRBError("Scegli un nome o un alias.") }
        guard clean.firstName.count <= 80, clean.lastName.count <= 80, clean.schoolClass.count <= 64,
              [clean.firstName, clean.lastName, clean.schoolClass].allSatisfy({
                  $0.utf8.count <= 512 && $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
              }) else { throw FRBError("Usa una sola riga, fino a 80 caratteri per nome e cognome e 64 per classe e indirizzo.") }
        return clean
    }
}

struct LocalAccount: Codable, Equatable {
    let email: String
    var details: ProfileDetails
    // nil identifies a pre-sync local photo. An empty version is a confirmed removal.
    var photoVersion: String?
    // nil means the initial tour is complete.
    var tutorialStep: Int? = 0

    init(email: String, details: ProfileDetails) throws {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.isEmpty || Self.validEmail(address) else {
            throw FRBError("Inserisci un indirizzo email valido, ad esempio nome@scuola.it.")
        }
        self.email = address
        self.details = try details.validated()
    }

    static func validEmail(_ address: String) -> Bool {
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, address.utf8.count <= 254, parts[0].utf8.count <= 64,
              !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains("..") else { return false }
        let pattern = #"^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}\z"#
        return address.range(of: pattern, options: .regularExpression) != nil
    }
}

@MainActor
final class AccountSession: ObservableObject {
    enum State: Equatable {
        case registration
        case active(LocalAccount)
        case signingOut
        case unavailable
    }

    @Published private(set) var state: State = .registration
    var profile: LocalAccount? {
        guard case .active(let account) = state else { return nil }
        return account
    }
    var schoolClass: String {
        guard case .active(let account) = state else { return "" }
        return account.details.schoolClass
    }
    var site: SchoolSite? {
        guard case .active(let account) = state else { return nil }
        return account.details.site
    }
    var student: StudentClass? { StudentClass(schoolClass, site: site) }
    private let file: URL

    init(file: URL) {
        self.file = file
        reload()
    }

    nonisolated static var profileURL: URL { FRBSpace.profile }

    static func start() -> AccountSession {
        #if DEBUG
        if FRBApp.testing {
            let testID = ProcessInfo.processInfo.environment["FRB_ACCOUNT_TEST"].flatMap { UUID(uuidString: $0) }
            let url = URL.temporaryDirectory.appendingPathComponent((testID ?? UUID()).uuidString + ".plist")
            let session = AccountSession(file: url)
            if testID == nil {
                var details = ProfileDetails(firstName: "Ada", lastName: "Rossi", schoolClass: "3A")
                if ProcessInfo.processInfo.arguments.contains("-FRBCircularTest") { details.schoolClass = "3C Informatica" }
                if ProcessInfo.processInfo.arguments.contains("-FRBCropTest") {
                    details.photo = UIImage(named: "Brand")?.pngData()
                }
                try? session.register(email: "ada@example.org", details: details)
                try? session.setTutorialStep(nil)
            }
            return session
        }
        #endif
        return AccountSession(file: profileURL)
    }

    func reload() {
        do {
            let data = try Data(contentsOf: file)
            state = .active(try PropertyListDecoder().decode(LocalAccount.self, from: data))
        } catch CocoaError.fileReadNoSuchFile {
            state = .registration
        } catch {
            // Never replace a temporarily inaccessible profile with a new one.
            state = .unavailable
        }
    }

    func register(email: String, details: ProfileDetails) throws {
        guard case .registration = state else { throw FRBError("Profilo già presente.") }
        try save(LocalAccount(email: email, details: details))
    }

    func update(_ details: ProfileDetails, email: String? = nil) throws {
        guard case .active(let account) = state else { throw FRBError("Profilo non disponibile.") }
        var updated = try LocalAccount(email: email ?? account.email, details: details)
        updated.tutorialStep = account.tutorialStep
        updated.photoVersion = account.photoVersion
        try save(updated)
    }

    // The verified profile is authoritative, including when a legacy archive is linked.
    func syncIdentity(_ user: SchoolUser) throws {
        let old = profile
        let details = ProfileDetails(firstName: user.first, lastName: user.last,
            schoolClass: [user.section, user.track].filter { !$0.isEmpty }.joined(separator: " "),
            site: SchoolSite(rawValue: user.site), photo: old?.details.photo)
        if let old {
            guard details != old.details || user.email != old.email else { return }
            try update(details, email: user.email)
        } else {
            try register(email: user.email, details: details)
        }
    }

    func applyLocalPhoto(_ photo: Data?) throws {
        guard case .active(var account) = state, account.photoVersion == nil else {
            throw FRBError("La foto è cambiata. Riapri il profilo.")
        }
        account.details.photo = photo
        try save(account)
    }

    func applyPhoto(_ data: Data?, version: String) throws {
        guard case .active(var account) = state, version.isEmpty == (data == nil) else {
            throw FRBError("Foto del profilo non disponibile.")
        }
        account.details.photo = data
        account.photoVersion = version
        try save(account)
    }

    func setTutorialStep(_ step: Int?) throws {
        guard case .active(var account) = state else { throw FRBError("Profilo non disponibile.") }
        account.tutorialStep = step
        try save(account)
    }

    private func save(_ account: LocalAccount) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(account)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        state = .active(account)
    }

    func signOut() throws {
        guard case .active = state else { return }
        try FileManager.default.removeItem(at: file)
        state = .signingOut
    }

    func finishSignOut() {
        if case .signingOut = state { state = .registration }
    }
}
