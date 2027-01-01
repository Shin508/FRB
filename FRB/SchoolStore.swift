import Foundation
import FirebaseFirestore

// Only client SDK calls. All privileges are checked independently by Firestore Rules.
enum SchoolStore {
    typealias Fields = [String:Any]

    static func revision(_ data: Fields) -> String {
        guard let time = data["updated"] as? Timestamp else { return "-" }
        return "\(time.seconds).\(time.nanoseconds)"
    }

    private static func row(_ doc: DocumentSnapshot) -> Fields {
        var data = doc.data() ?? [:]
        for (key,value) in data {
            if let time = value as? Timestamp { data[key] = time.dateValue().timeIntervalSince1970 * 1000 }
        }
        data["id"] = doc.documentID
        return data
    }

    private static func json(_ data: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys])
    }

    static func registration(_ form: Fields, email: String, previous: Fields?, operation: String) -> Fields {
        let role = form["requested"] as? String ?? ""
        let student = role == "student"
        let now = FieldValue.serverTimestamp()
        var data: Fields = ["email":email, "requested":role, "state":student ? "active" : "pending",
            "role":student ? "student" : "none", "reason":"", "classes":[String](), "authorized":false,
            "material":false, "privacy":form["privacy"] as? Int ?? 0, "created":previous?["created"] ?? now,
            "updated":now, "version":(previous?["version"] as? Int ?? 0)+1,
            "operation":operation, "action":student ? "activate" : "apply"]
        for field in ["first","last","site","section","track"] {
            data[field] = (form[field] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        }
        for field in ["blockedAt","revoked"] { data[field] = previous?[field] }
        return data
    }

    static func decision(_ input: Fields, previous: Fields) throws -> Fields {
        guard let version = input["version"] as? Int, version == previous["version"] as? Int,
              let action = input["action"] as? String, let operation = input["operation"] as? String else {
            throw FRBError("La scheda è cambiata. Aggiorna la directory e riapri la richiesta.")
        }
        var changes: Fields = ["updated":FieldValue.serverTimestamp(),"action":action,
                               "operation":operation,"version":version+1,"reason":""]
        switch action {
        case "approve","assign":
            let role = (action == "approve" ? previous["requested"] : input["role"]) as? String ?? ""
            let groups = input["classes"] as? [String] ?? []
            guard groups.count <= 30, Set(groups).count == groups.count else {
                throw FRBError("Seleziona al massimo 30 classi distinte.")
            }
            if role == "teacher" {
                changes["section"] = ""
                changes["track"] = ""
                changes["site"] = ""
            } else {
                let key = groups.first?.components(separatedBy:"|") ?? []
                guard groups.count == 1, key.count == 3 else { throw FRBError("Seleziona una sola classe.") }
                changes["site"] = key[0]
                changes["section"] = key[1]
                changes["track"] = key[2]
            }
            changes["role"] = role
            changes["authorized"] = true
            changes["classes"] = groups
            changes["material"] = role == "teacher" && input["material"] as? Bool == true
            changes["state"] = "active"
        case "correction","reject","suspend":
            changes["state"] = action == "reject" ? "rejected" : action == "suspend" ? "suspended" : "correction"
            changes["reason"] = (input["reason"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            if action == "suspend" { changes["blockedAt"] = FieldValue.serverTimestamp() }
        case "revokeRole":
            changes["role"] = "student"
            changes["classes"] = [String]()
            changes["authorized"] = false
            changes["material"] = false
        case "restore": changes["state"] = "active"
        default: throw FRBError("Decisione non disponibile.")
        }
        return changes
    }

    private static func mutate(_ command: String, _ input: Fields, uid: String, email: String) async throws {
        let db = Firestore.firestore()
        let op = input["operation"] as? String ?? UUID().uuidString
        let target = command == "decision" ? input["uid"] as? String ?? "" : uid
        guard !target.isEmpty, !target.contains("/") else { throw FRBError("Profilo non valido.") }
        let profile = db.collection("users").document(target)
        let log = db.collection("auditLogs").document(op)
        let notice = db.collection("notifications").document(target).collection("items").document(op)
        let now = FieldValue.serverTimestamp()
        _ = try await db.runTransaction { tx, errorPointer -> Any? in
            do {
                func audit(_ action: String, _ before: String, _ after: String) {
                    tx.setData(["actor":uid,"target":target,"action":action,"before":before,
                                "after":after,"outcome":"ok","created":now,"source":"ios"],forDocument:log)
                }
                func notify(_ action: String) {
                    tx.setData(["action":action,"title":action == "activate" ? "Account studente attivo" : "Stato dell’account aggiornato",
                                "classId":"","created":now,"read":false],forDocument:notice)
                }
                switch command {
                case "apply":
                    let old = try tx.getDocument(profile).data()
                    let form = registration(input,email:email,previous:old,operation:op)
                    tx.setData(form,forDocument:profile)
                    if form["role"] as? String == "student" { notify("activate") }
                case "decision":
                    let previous = try tx.getDocument(profile).data() ?? [:]
                    let changes = try decision(input,previous:previous)
                    let before = previous["role"] as? String ?? "none"
                    let action = changes["action"] as? String ?? ""
                    tx.updateData(changes,forDocument:profile)
                    let suspension = db.collection("suspensionNotices").document(target)
                    if action == "suspend" {
                        tx.setData(["reason":changes["reason"] ?? "", "created":now,
                                    "validAfter":previous["blockedAt"] ?? NSNull()], forDocument:suspension)
                    } else if action == "restore" {
                        tx.deleteDocument(suspension)
                    }
                    audit(action,before,changes["role"] as? String ?? before)
                    notify(action)
                case "flags":
                    let ref = db.document("appConfig/settings")
                    let old = try tx.getDocument(ref)
                    var flags: Fields = ["boards":input["boards"] as? Bool == true,
                                         "maintenance":input["maintenance"] as? Bool == true,
                                         "revision":op,"updated":now]
                    if let options = old.data()?["portal"] {
                        flags["portal"] = options
                        tx.setData(flags,forDocument:db.collection("configHistory").document(op))
                    }
                    tx.setData(flags,forDocument:ref)
                    audit("flags","admin","admin")
                case "publish":
                    let user = try tx.getDocument(profile)
                    let role = user.get("role") as? String ?? ""
                    var post: Fields = ["role":role,"author":uid,"created":now,"version":user.get("version") ?? 0]
                    for key in ["classId","kind","title","body","due"] { post[key] = input[key] }
                    tx.setData(post,forDocument:db.collection("announcements").document(op))
                    if role == "admin" { audit("publish","admin","admin") }
                case "revoke":
                    tx.updateData(["blockedAt":now,"updated":now],forDocument:profile)
                case "read":
                    guard let id = input["item"] as? String else { throw FRBError("Avviso non valido.") }
                    tx.updateData(["read":true],forDocument:notice.parent.document(id))
                default: throw FRBError("Operazione non disponibile.")
                }
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    private static func page(_ query: Query, cursor: String, collection: CollectionReference,
                             size: Int) async throws -> Fields {
        var request = query
        if !cursor.isEmpty {
            let last = try await collection.document(cursor).getDocument(source:.server)
            guard last.exists else { throw FRBError("Aggiorna l’elenco.") }
            request = request.start(afterDocument:last)
        }
        let docs = try await request.limit(to:size+1).getDocuments(source:.server).documents
        return pageResult(docs.map { row($0) },size:size,directory:collection.collectionID == "users")
    }

    static func pageResult(_ rows: [Fields], size: Int, directory: Bool) -> Fields {
        // A tombstone has no SchoolUser fields. Still advance past it, even on an empty page.
        let page = rows.prefix(size)
        let items = page.filter { !directory || $0["state"] as? String != "deleted" }
        let cursor = rows.count > size ? (page.last?["id"] as? String ?? "") : ""
        return ["items":items, "cursor":cursor]
    }

    static func suspensionReason(uid: String) async throws -> String? {
        let doc = try await Firestore.firestore().collection("suspensionNotices").document(uid)
            .getDocument(source: .server)
        guard let reason = doc.get("reason") as? String, !reason.isEmpty else { return nil }
        return reason
    }

    static func photo(uid: String, version: String) async throws -> Data {
        let snapshot = try await Firestore.firestore().collection("profilePhotos").document(uid)
            .getDocument(source: .server)
        guard snapshot.get("version") as? String == version, let jpeg = snapshot.get("jpeg") as? Data,
              ProfilePhoto.validAccountJPEG(jpeg) else {
            throw FRBError("Foto non disponibile. Aggiorna il profilo.")
        }
        return jpeg
    }

    static func savePhoto(uid: String, jpeg: Data?, expected: String?) async throws -> String {
        if let jpeg, !ProfilePhoto.validAccountJPEG(jpeg) { throw FRBError("Foto non valida.") }
        let db = Firestore.firestore()
        let profile = db.collection("users").document(uid)
        let photo = db.collection("profilePhotos").document(uid)
        let version = jpeg == nil ? "" : UUID().uuidString
        let now = FieldValue.serverTimestamp()
        let saved = try await db.runTransaction { tx, errorPointer -> Any? in
            do {
                let current = try tx.getDocument(profile)
                guard current.get("photoVersion") as? String == expected else { return false }
                tx.updateData(["photoVersion": version, "updated": now], forDocument: profile)
                if let jpeg {
                    tx.setData(["version": version, "jpeg": jpeg, "updated": now], forDocument: photo)
                } else {
                    tx.deleteDocument(photo)
                }
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
        guard saved as? Bool == true else {
            throw FRBError("La foto è cambiata su un altro dispositivo. Riapri il profilo prima di modificarla.")
        }
        return version
    }

    // A correction goes to the existing private support queue. Never queue an
    // offline write or send a proposed change against a superseded profile.
    static func submitCorrection(uid: String, version: Int, message: String, id: String) async throws {
        let db = Firestore.firestore()
        let profile = db.collection("users").document(uid)
        let ticket = db.collection("tickets").document(id)
        let now = FieldValue.serverTimestamp()
        let sent = try await db.runTransaction { tx, errorPointer -> Any? in
            do {
                let current = try tx.getDocument(profile)
                guard current.get("version") as? Int == version,
                      current.get("state") as? String == "active" else { return false }
                tx.setData(["uid": uid, "topic": "Dati personali", "body": message, "priority": "Ordinaria",
                            "status": "Nuova", "created": now, "updated": now, "revision": id], forDocument: ticket)
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
        guard sent as? Bool == true else {
            throw FRBError("Il profilo è cambiato. Riaprilo e verifica i dati prima di inviare.")
        }
    }

    static func unread(uid: String) async throws -> Int {
        let items = Firestore.firestore().collection("notifications").document(uid).collection("items")
        return try await items.whereField("read",isEqualTo:false).count.getAggregation(source:.server).count.intValue
    }

    static func count(_ filters: [String:String], from: Date? = nil, to: Date? = nil) async throws -> Int {
        var query: Query = Firestore.firestore().collection("users")
        for (key,value) in filters { query = query.whereField(key,isEqualTo:value) }
        if let from { query = query.whereField("created",isGreaterThanOrEqualTo:from) }
        if let to { query = query.whereField("created",isLessThan:to) }
        return try await query.count.getAggregation(source:.server).count.intValue
    }

    private static func all(_ query: Query) async throws -> [Fields] {
        var next = query
        var rows: [Fields] = []
        while true {
            try Task.checkCancellation()
            let docs = try await next.limit(to:50).getDocuments(source:.server).documents
            rows += docs.map { row($0) }
            guard docs.count == 50, let last = docs.last else { return rows }
            next = query.start(afterDocument:last)
        }
    }

    static func perform(_ command: String, _ input: Fields, uid: String, email: String) async throws -> Data {
        let db = Firestore.firestore()
        let users = db.collection("users")
        let me = users.document(uid)
        let notices = db.collection("notifications").document(uid).collection("items")
        let posts = db.collection("announcements")
        let cursor = input["cursor"] as? String ?? ""
        switch command {
        case "state":
            let profile = try await me.getDocument(source:.server)
            let config = try await db.document("appConfig/settings").getDocument(source:.server).data() ?? [:]
            let data = profile.data() ?? [:]
            let admin = data["role"] as? String == "admin" && data["state"] as? String == "active"
            let maintenance = config["maintenance"] as? Bool == true
            let options = config["portal"] as? Fields
            let inside = PortalOptions.inWindow(Int64(Date.now.timeIntervalSince1970 * 1000),
                start:options?["start"] as? Int64 ?? 0, end:options?["end"] as? Int64 ?? 0)
            let restricted = maintenance && inside && !admin
            let readOnly = restricted && options?["readOnly"] as? Bool == true
            var result: Fields = ["admin":admin,"maintenance":maintenance,"paused":restricted && !readOnly,
                "readOnly":readOnly,
                "boards":config["boards"] as? Bool == true && data["state"] as? String == "active",
                "notices":[Fields](),"revision":revision(data)+"/"+revision(config)]
            if let options { result["portal"] = options }
            if profile.exists {
                var user = row(profile)
                if data["state"] as? String == "deleted" {
                    user = ["id":uid,"state":"deleted","created":0,"version":0,"requested":"none","role":"none",
                            "first":"","last":"","email":email,"site":"","section":"","track":"","reason":"",
                            "classes":[String](),"material":false]
                }
                result["user"] = user
            }
            return try json(result)
        case "directory":
            if let prefix = input["prefix"] as? String, !prefix.isEmpty,
               let field = input["field"] as? String, ["first","last","email"].contains(field) {
                let match = users.whereField(field,isGreaterThanOrEqualTo:prefix)
                    .whereField(field,isLessThan:prefix+"\u{f8ff}").order(by:field)
                return try json(await page(match,cursor:cursor,collection:users,size:25))
            }
            var query: Query = users
            if let state = input["state"] as? String, !state.isEmpty {
                query = query.whereField("state",isEqualTo:state)
            }
            if let role = input["role"] as? String, !role.isEmpty {
                query = query.whereField("role",isEqualTo:role)
            }
            return try json(await page(query.order(by:FieldPath.documentID()),cursor:cursor,collection:users,size:25))
        case "history":
            let logs = db.collection("auditLogs")
            var query: Query = logs
            if let target = input["target"] as? String, !target.isEmpty {
                query = query.whereField("target",isEqualTo:target)
            }
            return try json(await page(query.order(by:"created",descending:true),cursor:cursor,collection:logs,size:25))
        case "board":
            let docs = try await posts.whereField("classId",isEqualTo:input["classId"] as? String ?? "")
                .order(by:"created",descending:true).limit(to:50).getDocuments(source:.server).documents
            return try json(docs.map { doc -> Fields in
                var item = row(doc)
                item["mine"] = item.removeValue(forKey:"author") as? String == uid
                return item
            })
        case "inbox":
            let docs = try await notices.order(by:"created",descending:true).limit(to:50).getDocuments(source:.server)
            return try json(docs.documents.map { row($0) })
        case "export":
            let profile = row(try await me.getDocument(source:.server))
            var result: Fields = ["profile":profile]
            if profile["state"] as? String == "active", let version = profile["photoVersion"] as? String, !version.isEmpty {
                let data = try await photo(uid: uid, version: version)
                result["profilePhotoJPEG"] = data.base64EncodedString()
            }
            let old = try await db.collection("registrationRequests").document(uid).getDocument(source:.server)
            if old.exists { result["historicalRequest"] = row(old) }
            result["notifications"] = try await all(notices)
            result["posts"] = try await all(posts.whereField("author",isEqualTo:uid))
            for path in ["tickets", "replies"] {
                result[path] = try await all(db.collection(path).whereField("uid",isEqualTo:uid))
            }
            return try json(result)
        default:
            try await mutate(command,input,uid:uid,email:email)
            return try json([String:String]())
        }
    }

    // Keep an irreversible, minimal tombstone so a surviving token cannot recreate a profile.
    static func remove(uid: String) async throws {
        let db = Firestore.firestore()
        let profile = db.collection("users").document(uid)
        _ = try await db.runTransaction { tx, errorPointer -> Any? in
            do {
                let current = try tx.getDocument(profile)
                if current.get("state") as? String != "deleted" {
                    tx.setData(["state":"deleted","updated":FieldValue.serverTimestamp()],forDocument:profile)
                    if let version = current.get("photoVersion") as? String, !version.isEmpty {
                        tx.deleteDocument(db.collection("profilePhotos").document(uid))
                    }
                    if current.get("state") as? String == "suspended" {
                        tx.deleteDocument(db.collection("suspensionNotices").document(uid))
                    }
                    for name in ["registrationRequests","classMemberships","signals"] {
                        tx.deleteDocument(db.collection(name).document(uid))
                    }
                }
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
        let queries: [Query] = [db.collection("notifications").document(uid).collection("items"),
            db.collection("announcements").whereField("author",isEqualTo:uid),
            db.collection("replies").whereField("uid",isEqualTo:uid),
            db.collection("tickets").whereField("uid",isEqualTo:uid),
            db.collection("deviceTokens").whereField("uid",isEqualTo:uid)]
        for query in queries {
            while true {
                let docs = try await query.limit(to:50).getDocuments(source:.server).documents
                if docs.isEmpty { break }
                let batch = db.batch()
                for doc in docs { batch.deleteDocument(doc.reference) }
                try await batch.commit()
            }
        }
    }
}
