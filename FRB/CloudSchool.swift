import SwiftUI
import Charts

struct AccountLinks:View {
    @ObservedObject private var account = CloudAccount.shared
    var body:some View {
        if CloudSettings.enabled, let status=account.status {
            VStack(alignment:.leading,spacing:12) {
                if account.offline {
                    Label("Offline · Ultimo stato disponibile",systemImage:"wifi.slash")
                }
                PortalLinks()
                NavigationLink { AccountControls() } label: { SettingsLabel("Gestisci account FRB","person.crop.circle") }
                NavigationLink { SchoolInbox() } label: {
                    HStack {
                        SettingsLabel("Centro notifiche","bell.badge")
                        Spacer()
                        if account.unread > 0 { Text("\(account.unread)").bold().accessibilityLabel("\(account.unread) non lette") }
                    }
                }
                if account.admin {
                    if account.hasPending {
                        NavigationLink("Richieste in attesa") { Administration(queue:true) }
                    }
                    NavigationLink { Administration() } label: { SettingsLabel("Amministrazione","shield.lefthalf.filled") }
                }
                if status.boards && !account.offline {
                    NavigationLink { BoardList() } label: {
                        SettingsLabel(account.user?.role == .teacher ? "Area docenti" : "Bacheche","rectangle.3.group.bubble")
                    }
                }
            }.padding(16).modifier(HomeSurface())
            .task(id:status.revision+(account.offline ? "-offline" : "")) { await account.countUnread() }
        }
    }
}

struct SchoolInbox:View {
    @ObservedObject private var account = CloudAccount.shared
    var body:some View {
        List {
            if account.admin && account.hasPending {
                NavigationLink("Nuove richieste da verificare") { Administration(queue:true) }
            }
            if account.status?.boards == true && !account.offline {
                NavigationLink("Avvisi delle bacheche") { BoardList() }
            }
            if account.status?.notices.isEmpty != false {
                ContentUnavailableView("Nessuna notifica",systemImage:"bell")
            }
            ForEach(account.status?.notices ?? []) { item in
                NavigationLink {
                    Group {
                        if item.action == "apply" && account.admin { Administration(queue:true) }
                        else if !item.classId.isEmpty && account.status?.boards == true { ClassBoard(group:item.classId) }
                        else {
                            List {
                                Text(item.title).font(.headline)
                                if let user=account.user {
                                    Text(user.label)
                                    Text(user.displayRole.label)
                                    if !user.reason.isEmpty { Text(user.reason) }
                                }
                            }.navigationTitle("Stato dell’account")
                        }
                    }.task {
                        if !item.read { try? await account.change("read",["item":item.id]) }
                    }
                } label: {
                    Label {
                        VStack(alignment:.leading) {
                            Text(item.title).fontWeight(item.read ? .regular:.bold)
                            Text(Date(timeIntervalSince1970:item.created/1000),format:.dateTime.day().month().hour().minute())
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName:item.read ? "envelope.open":"envelope.badge.fill") }
                }.accessibilityValue(item.read ? "Letta" : "Da leggere")
            }
        }.frbNavigation("Notifiche")
        .task(id:account.status?.revision) { await loadInbox() }
        .refreshable { await loadInbox() }
    }
    private func loadInbox() async {
        do { try await account.inbox() }
        catch { if !Task.isCancelled { account.error = "Avvisi non disponibili. Riprova quando sei online." } }
    }
}

private struct PageResult<Row:Decodable>:Decodable {
    let items:[Row]
    let cursor:String?
}
private struct HistoryEntry:Decodable,Identifiable {
    let id, actor, target, action, before, after, outcome:String
    let created:Double
}

private struct Administration:View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var users:[SchoolUser] = []
    @State private var search = ""
    @State private var field = "last"
    @State private var prefix = ""
    @State private var role = ""
    @State private var site = ""
    @State private var section = ""
    @State private var state = ""
    @State private var loading = false
    @State private var message = ""
    @State private var reload = UUID()
    @State private var cursor = ""
    @State private var totals: [String:Int] = [:]
    @State private var trend: [Date:Int] = [:]
    @State private var computing = false
    private var queryID:String { [state,role,field,prefix,reload.uuidString].joined(separator:"/") }
    private var queryRole: String {
        if role.isEmpty || !prefix.isEmpty { return "" }
        if ["pending","rejected","correction"].contains(state) { return "none" }
        return state.isEmpty && ["teacher","representative"].contains(role) ? "" : role
    }
    init(queue:Bool=false) { _state = State(initialValue:queue ? "pending":"") }
    private var filtered:[SchoolUser] {
        users.filter { u in
            (search.isEmpty || (u.name+" "+u.email).localizedCaseInsensitiveContains(search)) &&
            (role.isEmpty || role == u.displayRole.rawValue) && (state.isEmpty || state == u.state) &&
            (site.isEmpty || site == u.site || u.classes.contains(where:{$0.hasPrefix(site+"|")})) &&
            (section.isEmpty || section.uppercased() == u.section || u.classes.contains(where:{$0.contains("|"+section.uppercased()+"|")}))
        }
    }
    private var calendar:Calendar { SchoolTime.calendar }
    private var days:[Date] {
        (0..<14).reversed().compactMap { calendar.date(byAdding:.day,value: -$0,to:calendar.startOfDay(for:.now)) }
    }
    var body:some View {
        Group {
            if account.admin {
                List {
                    if loading { ProgressView("Aggiorno la directory…") }
                    if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                    overview
                    Section("Strumenti") {
                        NavigationLink("Registro amministrativo") { History() }
                        NavigationLink("Gestisci servizi") { FeatureControls() }
                        Button("Richieste in attesa") {
                            state="pending"; role=""; site=""; section=""; search=""; prefix=""
                        }
                    }
                    filters
                    Section("Ricerca in tutta la directory") {
                        Picker("Cerca per",selection:$field) {
                            Text("Cognome").tag("last")
                            Text("Nome").tag("first")
                            Text("Email").tag("email")
                        }.onChange(of:field) { _,_ in prefix="" }
                        TextField("Inizia con…",text:$prefix)
                            .textInputAutocapitalization(field == "email" ? .never : .words)
                            .autocorrectionDisabled()
                        Text("Rispetta maiuscole e minuscole. I filtri si applicano ai risultati caricati.").font(.footnote)
                    }
                    Section("Risultati caricati · \(filtered.count)") {
                        ForEach(filtered) { user in
                            NavigationLink {
                                UserReview(user:user) { reload=UUID() }
                            } label: {
                                HStack(spacing:12) {
                                    SchoolAvatar(user:user, size:40)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(user.name).font(.headline)
                                        Text(user.email)
                                        Text(user.displayRole.label+" · "+user.label).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    if !cursor.isEmpty {
                        Button("Carica altri utenti") { Task { await load(more:true) } }.disabled(loading)
                    }
                    Text("Nome, email, plesso e classe filtrano le pagine caricate. Seleziona stato e ruolo per restringere l’elenco.").font(.footnote)
                }.searchable(text:$search,prompt:"Nome, cognome o email")
                .task(id:queryID) { await load() }
                .refreshable { await load() }
            } else { ContentUnavailableView("Accesso riservato",systemImage:"lock.shield") }
        }.frbNavigation("Amministrazione")
    }
    private var overview:some View {
        Section("Panoramica") {
            Button(computing ? "Calcolo in corso…" : "Aggiorna statistiche") {
                Task { await statistics() }
            }.schoolAction(.secondary).disabled(computing)
            if let total = totals["all"] {
                LabeledContent("Utenti registrati",value:"\(total)")
                ForEach(SchoolRole.publicChoices,id:\.self) { value in
                    LabeledContent(value.label,value:"\(totals[value.rawValue] ?? 0)")
                }
                LabeledContent("Sospesi",value:"\(totals["suspended"] ?? 0)")
                LabeledContent("In attesa",value:"\(totals["pending"] ?? 0)")
                LabeledContent("Registrazioni di oggi",value:"\(trend[calendar.startOfDay(for:.now)] ?? 0)")
                Chart(days,id:\.self) { day in
                    BarMark(x:.value("Giorno",day,unit:.day),
                            y:.value("Registrazioni",trend[day] ?? 0))
                        .foregroundStyle(FRBStyle.blue)
                }.frame(height:145).accessibilityLabel("Registrazioni negli ultimi 14 giorni")
            }
        }
    }
    private func statistics() async {
        computing = true
        defer { computing = false }
        do {
            var counts: [String:Int] = [:], history: [Date:Int] = [:]
            let total = try await SchoolStore.count([:])
            let deleted = try await SchoolStore.count(["state":"deleted"])
            counts["all"] = total - deleted
            for item in SchoolRole.publicChoices {
                counts[item.rawValue] = try await SchoolStore.count(["role":item.rawValue,"state":"active"])
            }
            for item in ["suspended","pending"] { counts[item] = try await SchoolStore.count(["state":item]) }
            for day in days {
                guard account.admin else { return }
                history[day] = try await SchoolStore.count([:],from:day,to:calendar.date(byAdding:.day,value:1,to:day))
            }
            totals = counts
            trend = history
        } catch { message = "Statistiche non disponibili." }
    }
    private var filters:some View {
        Section("Filtri") {
            Picker("Stato",selection:$state) {
                Text("Tutti").tag("")
                Text("In attesa").tag("pending")
                Text("Attivo").tag("active")
                Text("Sospeso").tag("suspended")
                Text("Rifiutato").tag("rejected")
                Text("Da correggere").tag("correction")
            }
            Picker("Ruolo",selection:$role) {
                Text("Tutti").tag("")
                ForEach(SchoolRole.allCases.filter{$0 != .none},id:\.self){ Text($0.label).tag($0.rawValue) }
            }
            Picker("Sede",selection:$site) {
                Text("Tutte").tag("")
                ForEach(SchoolSite.allCases,id:\.self){ Text($0.rawValue).tag($0.rawValue) }
            }
            TextField("Classe",text:$section).textInputAutocapitalization(.characters)
        }
    }
    private func load(more:Bool = false) async {
        let selection = queryID
        if !more { users=[]; cursor=""; totals=[:] }
        loading=true
        defer { if selection == queryID { loading=false } }
        do {
            if !more && !prefix.isEmpty { try await Task.sleep(for:.milliseconds(500)) }
            let page:PageResult<SchoolUser> = try await account.fetch("directory",[
                "cursor":cursor,"state":prefix.isEmpty ? state : "","role":queryRole,"field":field,"prefix":prefix])
            try Task.checkCancellation()
            guard selection == queryID, account.admin else { return }
            cursor = page.cursor ?? ""
            let known = Set(users.map(\.id))
            users += page.items.filter { $0.state != "deleted" && !known.contains($0.id) }
            message=""
        } catch { if !Task.isCancelled { message="Aggiornamento non riuscito. Trascina per riprovare." } }
    }
}

private struct FeatureControls:View {
    @ObservedObject private var account = CloudAccount.shared
    @State private var maintenance = false
    @State private var boards = false
    var body:some View {
        Form {
            if account.admin {
                Toggle("Manutenzione",isOn:$maintenance)
                Toggle("Bacheche e avvisi",isOn:$boards)
                Text("La manutenzione segue gli orari e la modalità configurati dal portale. Verificali prima di attivarla.")
                Button("Salva") {
                    account.run { try await account.change("flags",["maintenance":maintenance,"boards":boards,"operation":UUID().uuidString]) }
                }.disabled(account.busy)
            }
        }.frbNavigation("Servizi").onAppear {
            maintenance=account.status?.maintenance == true
            boards=account.status?.boards == true
        }
    }
}

private struct UserReview:View {
    let user:SchoolUser
    let reload:()->Void
    @ObservedObject private var account = CloudAccount.shared
    @Environment(\.dismiss) private var dismiss
    @State private var role:SchoolRole = .student
    @State private var groups:[String]=[]
    @State private var site=SchoolSite.belpasso
    @State private var section=""
    @State private var track=StudyTrack.informatica
    @State private var reason=""
    @State private var material=false
    var body:some View {
        Form {
            if account.admin {
                Section(user.name) {
                    HStack { SchoolAvatar(user:user, size:56); Text(user.email) }
                    Text(user.label)
                    LabeledContent("Ruolo richiesto",value:user.requested.label)
                    if !user.site.isEmpty { Text(user.site+" "+user.section+" "+user.track) }
                    if !user.reason.isEmpty { Text(user.reason) }
                    NavigationLink("Storico decisioni") { History(target:user.id) }
                }
                if user.role != .admin {
                    if user.state == "pending" || user.state == "active" { memberships }
                    Section("Decisione") {
                        TextField("Motivazione",text:$reason,axis:.vertical)
                        if user.state == "pending" {
                            Button("Approva richiesta") { decide("approve") }.schoolAction()
                            Button("Richiedi correzione") { decide("correction") }.schoolAction(.secondary).disabled(reason.isEmpty)
                            Button("Rifiuta",role:.destructive) { decide("reject") }.disabled(reason.isEmpty)
                        }
                        if user.state == "active" {
                            Button("Salva ruolo e classi") { decide("assign") }.schoolAction()
                            if user.role != .student || !user.groups.isEmpty {
                                Button("Revoca ruolo e classi",role:.destructive) { decide("revokeRole") }
                            }
                            Button("Sospendi",role:.destructive) { decide("suspend") }.disabled(reason.isEmpty)
                        }
                        if user.state == "suspended" { Button("Riattiva") { decide("restore") }.schoolAction() }
                        Text("La sospensione blocca i dati FRB. Per disabilitare o cancellare un altro account Authentication usa la console Firebase.").font(.footnote)
                        Link("Apri Firebase Authentication",destination:URL(string:"https://console.firebase.google.com/project/frb-francesco-redi/authentication/users")!)
                    }
                }
            }
        }.disabled(account.busy).frbNavigation("Scheda utente").onAppear {
            role=user.displayRole
            groups=user.groups
            if !user.section.isEmpty && (user.state=="pending" || role == .student && groups.isEmpty) && role != .teacher { groups=[[user.site,user.section,user.track].joined(separator:"|")] }
            material=user.material
        }
    }
    private var memberships:some View {
        Section("Associazioni autorizzate") {
            if user.state=="active" {
                if user.role == .student && user.groups.isEmpty {
                    Text("Classe dichiarata. Verifica l’appartenenza prima di concedere l’accesso.").font(.footnote)
                }
                Picker("Ruolo",selection:$role) {
                    ForEach(SchoolRole.publicChoices,id:\.self) { Text($0.label).tag($0) }
                }
            }
            ForEach(groups,id:\.self) { group in
                HStack {
                    Text(group.replacingOccurrences(of:"|",with:" · "))
                    if role == .teacher || user.state=="active" {
                        Spacer()
                        Button("Rimuovi",role:.destructive){ groups.removeAll{$0==group} }
                    }
                }
            }
            if role == .teacher || user.state=="active" {
                Picker("Sede",selection:$site) {
                    ForEach(SchoolSite.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Classe, es. 3C",text:$section).textInputAutocapitalization(.characters)
                Picker("Indirizzo",selection:$track) {
                    ForEach(StudyTrack.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Button("Associa classe") {
                    let group=[site.rawValue,section.uppercased(),track.rawValue].joined(separator:"|")
                    if role != .teacher { groups=[] }
                    if !groups.contains(group) { groups.append(group) }
                    section=""
                }.disabled(section.uppercased().range(of:"^[1-5][A-Z]{1,2}$",options:.regularExpression)==nil)
                if role == .teacher { Toggle("Consenti link a materiale didattico",isOn:$material) }
            }
        }
    }
    private func decide(_ action:String) {
        let operation=UUID().uuidString
        account.run {
            try await account.change("decision",["uid":user.id,"action":action,"version":user.version,
                "classes":groups,"role":role.rawValue,"reason":reason,"material":material,
                "operation":operation])
            reload()
            dismiss()
        }
    }
}

private struct History:View {
    var target:String? = nil
    @ObservedObject private var account = CloudAccount.shared
    @State private var entries:[HistoryEntry]=[]
    @State private var cursor=""
    var body:some View {
        List {
            if account.admin {
                ForEach(entries.filter{target == nil || $0.target == target}) { record in
                    VStack(alignment:.leading,spacing:5) {
                        Text(record.action+" · "+record.outcome).bold()
                        Text(Date(timeIntervalSince1970:record.created/1000),format:.dateTime)
                        Text("Operatore \(record.actor)\nAccount \(record.target)").font(.caption)
                        Text(record.before+" → "+record.after)
                    }
                }
                if !cursor.isEmpty { Button("Altre operazioni") { more() }.disabled(account.busy) }
            }
        }.frbNavigation("Registro").onAppear { if entries.isEmpty { more() } }
    }
    private func more() {
        account.run {
            let result:PageResult<HistoryEntry> = try await account.fetch("history",["cursor":cursor,"target":target ?? ""])
            entries += result.items
            cursor=result.cursor ?? ""
        }
    }
}

private struct BoardList:View {
    @ObservedObject private var account = CloudAccount.shared
    var body:some View {
        List {
            if let user=account.user, account.status?.boards == true {
                NavigationLink("Avvisi generali") { ClassBoard(group:"all") }
                if account.admin {
                    ForEach(SchoolSite.allCases,id:\.self) { site in
                        NavigationLink(site.rawValue) { ClassBoard(group:site.rawValue) }
                    }
                } else {
                    ForEach(user.campuses,id:\.self) { campus in
                        NavigationLink(campus) { ClassBoard(group:campus) }
                    }
                }
                ForEach(user.groups,id:\.self) { group in
                    NavigationLink(group.replacingOccurrences(of:"|",with:" · ")) { ClassBoard(group:group) }
                }
            }
        }.frbNavigation("Bacheche")
    }
}

private struct BoardPost:Decodable,Identifiable {
    let id,kind,title,body:String
    let due,created:Double
    let mine:Bool
}
private struct ClassBoard:View {
    let group:String
    @ObservedObject private var account = CloudAccount.shared
    @State private var posts:[BoardPost]=[]
    @State private var kind="notice"
    @State private var title=""
    @State private var bodyText=""
    @State private var due=Date.now.addingTimeInterval(86400)
    private var canWrite:Bool {
        account.admin || (account.user?.groups.contains(group) == true &&
            (account.user?.role == .teacher || account.user?.role == .representative))
    }
    var body:some View {
        List {
            if account.status?.boards == true && !account.offline && (account.admin || group == "all" || account.user?.campuses.contains(group) == true || account.user?.groups.contains(group) == true) {
                Section(group=="all" ? "Istituto" : group.replacingOccurrences(of:"|",with:" · ")) {
                    if canWrite && account.status?.readOnly != true { compose }
                    ForEach(posts) { item in
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.title).bold()
                            if item.mine { Text("Pubblicato da te").font(.caption) }
                            if item.kind == "material", let url=URL(string:item.body), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil { Link("Apri materiale",destination:url) }
                            else { Text(item.body) }
                            if item.due>0 { Text(Date(timeIntervalSince1970:item.due/1000),format:.dateTime).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }.frbNavigation("Bacheca").task(id:account.status?.revision) { await load() }
        .refreshable { await load() }
    }
    private var compose:some View {
        DisclosureGroup("Nuova comunicazione") {
            Picker("Tipo",selection:$kind) {
                Text("Avviso").tag("notice")
                if account.user?.role == .representative {
                    Text("Raccolta").tag("collection")
                    Text("Promemoria").tag("reminder")
                    Text("Scadenza").tag("deadline")
                }
                if account.user?.material == true { Text("Materiale").tag("material") }
            }
            TextField("Titolo",text:$title)
            TextField(kind=="material" ? "Link HTTPS" : "Testo senza dati personali",text:$bodyText,axis:.vertical)
            if ["reminder","deadline"].contains(kind) { DatePicker("Scadenza",selection:$due,in:Date.now...) }
            Button("Pubblica") {
                account.run {
                    let expiry = ["reminder","deadline"].contains(kind) ? Int(due.timeIntervalSince1970*1000):0
                    try await account.change("publish",["classId":group,"title":title,"body":bodyText,"kind":kind,
                        "due":expiry,"operation":UUID().uuidString])
                    title=""
                    bodyText=""
                    await load()
                }
            }.schoolAction().disabled(title.isEmpty || bodyText.isEmpty || account.busy)
        }
    }
    private func load() async {
        do {
            let items: [BoardPost] = try await account.fetch("board",["classId":group])
            try Task.checkCancellation()
            posts=items
        } catch { posts=[]; if !Task.isCancelled { account.error="Bacheca non disponibile per questa classe." } }
    }
}
