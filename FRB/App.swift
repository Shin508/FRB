import SwiftUI
import SwiftData
import LocalAuthentication
import EventKit
import AppIntents

@main struct FRBApp: App {
    static var testing:Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-FRBUITest")
        #else
        false
        #endif
    }
    #if DEBUG
    // Archivio e domande relative devono condividere lo stesso giorno anche a mezzanotte.
    static let circularTestDate: Date? = {
        guard testing, ProcessInfo.processInfo.arguments.contains("-FRBCircularTest") else { return nil }
        return SchoolTime.calendar.date(from:DateComponents(year:2027,month:3,day:11,hour:12))
    }()
    #endif
    @UIApplicationDelegateAdaptor(PushDelegate.self) var delegate
    @StateObject var sync = CircularSync.shared
    init() {
        if !Self.testing { LegacyDownloads.retire() }
        FRBSpace.defaults.register(defaults:["quietStart":0,"quietEnd":0])
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if CloudSettings.enabled && !Self.testing { CloudRoot() }
                else { LocalRoot() }
            }
            .background(KeyboardDismissal())
            .tint(FRBStyle.blue)
            .scrollDismissesKeyboard(.interactively)
            .environmentObject(sync)
            .environment(\.locale,Locale(identifier:"it_IT")).environment(\.timeZone,SchoolTime.calendar.timeZone)
        }
    }
}

private struct LocalRoot:View {
    @StateObject private var account = AccountSession.start()
    @StateObject private var agenda = Agenda()
    @AppStorage("theme") private var theme = "Automatico"
    var body:some View {
        AppGate()
            .environmentObject(agenda).environmentObject(account)
            .modelContainer(for:[SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,Participant.self,SchoolFile.self,ChatLine.self],inMemory:FRBApp.testing)
            .preferredColorScheme(theme == "Automatico" ? nil : (theme == "Scuro" ? .dark:.light))
    }
}
extension Notification.Name {
    static let lockFRB = Notification.Name("FRBLock")
}

enum WelcomeStyle {
    case first, returning

    static func opening(shown: Bool, notice: Int, state: AccountSession.State) -> Self {
        !shown && notice == 0 && state == .registration ? .first : .returning
    }

    // Riduci movimento cambia gli effetti, a parità di durata totale.
    func timing(still: Bool) -> (start: Int, reveal: Int, hold: Int, fade: Int) {
        let total = self == .first ? 4000 : 2800
        let start = self == .first ? 300 : 180
        let reveal = still ? 250 : (self == .first ? 850 : 600)
        let fade = still ? 250 : 400
        return (start, reveal, total - start - reveal - fade, fade)
    }
}

struct AppGate: View {
    @EnvironmentObject private var session: AccountSession
    @Environment(\.scenePhase) var phase
    @AppStorage("lock") var lock = false
    @AppStorage("privacyNotice") private var notice = 0
    @AppStorage("welcomeShown") private var welcomeShown = false
    @State private var welcomePending = true
    private var showingBrand: Bool {
        welcomePending && (!FRBApp.testing || ProcessInfo.processInfo.arguments.contains("-FRBWelcomeTest"))
    }
    @State private var pendingRoute: URL?
    @State var unlocked = false
    @State var error = ""
    var body: some View {
        ZStack {
            if !lock || unlocked {
                if notice == PrivacyNotice.version || FRBApp.testing || session.state == .signingOut {
                    accountContent
                } else {
                    NavigationStack {
                        PrivacyNotice(onContinue: {
                            // Older releases implicitly saved chat for seven days.
                            if notice == 0, case .active = session.state, FRBSpace.defaults.object(forKey: "retain") == nil {
                                FRBSpace.defaults.set(7, forKey: "retain")
                            }
                            notice = PrivacyNotice.version
                        })
                    }
                }
            }
            else {
                VStack(spacing:18) {
                    Image(systemName:"lock.fill").font(.largeTitle)
                    Button("Sblocca Francesco Redi") {
                        Task {
                            do { unlocked = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Apri il tuo spazio scolastico") }
                            catch { self.error = error.localizedDescription }
                        }
                    }.schoolAction(expanded: false).padding(.horizontal)
                    if !error.isEmpty { Text(error) }
                }
            }
            if phase != .active { SchoolCover().accessibilityHidden(true) }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onChange(of:session.state,initial:true) { _, state in
            if case .active = state, !lock, notice == PrivacyNotice.version { return }
            WidgetSharing.publish(nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: .lockFRB)) { _ in
            unlocked = false
            lock = true
        }
        .onOpenURL { url in
            if url.scheme == "stefy" { pendingRoute = url }
        }
        .accessibilityHidden(showingBrand)
        .allowsHitTesting(!showingBrand)
        .overlay {
            if showingBrand {
                WelcomeWindow(animation: WelcomeAnimation(
                    style: .opening(shown:welcomeShown,notice:notice,state:session.state), phase:phase
                ) {
                    welcomePending = false
                    welcomeShown = true
                })
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onChange(of:phase) { _,new in
            if new == .background {
                // Face ID e i pannelli di sistema passano per inactive senza uscire dall’app.
                welcomePending = true
                unlocked = false
                PushDelegate.scheduleIfNeeded()
            }
        }
        .onChange(of:lock) { _,value in
            if value { WidgetSharing.publish(nil) }
        }
    }

    @ViewBuilder private var accountContent: some View {
        switch session.state {
        case .unavailable:
            ContentUnavailableView {
                Label("Profilo non disponibile", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text("Non riesco a leggere il profilo salvato. Sblocca il dispositivo e riprova.")
            } actions: {
                Button("Riprova", systemImage: "arrow.clockwise") { session.reload() }.schoolAction(expanded: false)
            }
        case .registration:
            AccountForm(account: nil)
        case .active(let account):
            RootTabs(pendingRoute: $pendingRoute, tour: account.tutorialStep.map { TourStep(rawValue: $0) ?? .today })
                .id(account.tutorialStep != nil)
                .modifier(ProfileCirculars(student: session.student))
        case .signingOut:
            SchoolCover(message: "Disconnessione in corso…")
                .task {
                    pendingRoute = nil
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    session.finishSignOut()
                }
        }
    }
}
// Resta attivo anche durante la guida, indipendentemente dalla scheda aperta e dalla chat.
private struct ProfileCirculars: ViewModifier {
    let student: StudentClass?
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var db
    @AppStorage("autoCirculars") private var automatic = true

    func body(content: Content) -> some View {
        content
            .onChange(of: student, initial: true) { _, target in
                if phase == .active { CircularSync.shared.activate(db,for:target) }
            }
            .onChange(of: phase) { _, new in
                if new == .background { CircularSync.shared.suspend() }
                if new == .active { CircularSync.shared.activate(db,for:student) }
            }
            .onChange(of: automatic) { _, enabled in
                if enabled && phase == .active { Task { await CircularSync.shared.refresh(db) } }
            }
            .onDisappear { CircularSync.shared.suspend() }
    }
}

// Sopra anche ai fogli rimasti aperti. La finestra dell’app conserva focus e navigazione.
private struct WelcomeWindow: UIViewRepresentable {
    let animation: WelcomeAnimation

    final class Anchor: UIView {
        var cover: UIWindow?
        var animation: WelcomeAnimation? {
            didSet {
                if let host = cover?.rootViewController as? UIHostingController<WelcomeAnimation>, let animation {
                    host.rootView = animation
                } else { attach() }
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        private func attach() {
            guard let scene = window?.windowScene, let animation else {
                cover?.isHidden = true
                cover = nil
                return
            }
            guard cover?.windowScene !== scene else { return }
            let overlay = UIWindow(windowScene:scene)
            overlay.windowLevel = .normal + 1
            let host = UIHostingController(rootView:animation)
            host.view.backgroundColor = .clear
            overlay.rootViewController = host
            overlay.isHidden = false
            cover = overlay
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.animation = animation }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.animation = nil }
}

private struct WelcomeAnimation: View {
    let style: WelcomeStyle
    let phase: ScenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = false
    @State private var revealed = false
    @State private var fading = false
    let finish: () -> Void

    private var still: Bool { reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 410 || style == .returning
            let lift: CGFloat = compact ? 38 : 54
            let width = min(proxy.size.width, 620)
            ZStack {
                Color.white
                FRBStyle.banner
                    .overlay(alignment:.bottomTrailing) {
                        SchoolArcs().frame(width:width * 0.88, height:width * 0.78)
                            .offset(x:opened || still ? 0 : 42, y:opened || still ? 0 : 32)
                    }
                    .overlay(alignment:.topLeading) {
                        SchoolArcs().frame(width:width * 0.72, height:width * 0.66)
                            .rotationEffect(.degrees(180))
                            .offset(x:opened || still ? 0 : -42, y:opened || still ? 0 : -32)
                    }
                    .clipped()
                    .opacity(opened ? 1 : 0)

                // Il primo fotogramma coincide con il marchio da 112 pt del LaunchScreen.
                Image("Brand").resizable().scaledToFit().frame(width:112,height:112)
                    .padding(10).background(.white).clipShape(Circle())
                    .overlay {
                        ForEach(0..<2,id:\.self) { i in
                            Circle().strokeBorder(.white.opacity(i == 0 ? 0.48 : 0.20),lineWidth:1)
                                .padding(i == 0 ? -8 : -17)
                                .scaleEffect(revealed || still ? 1 : 0.92)
                                .opacity(revealed ? 1 : 0)
                                .animation(FRBStyle.arrival.delay(Double(i) * 0.06),value:revealed)
                        }
                    }
                    .scaleEffect(compact && (opened || still) ? 0.83 : 1)
                    .offset(y:opened && !still ? -lift : 0)

                VStack(spacing:16) {
                    Text("Francesco Redi")
                        .font(.system(size:compact ? 30 : 36,weight:.bold))
                        .lineLimit(1).minimumScaleFactor(0.55).foregroundStyle(.white)
                        .padding(.horizontal,24)
                    SchoolTricolor()
                    .frame(width:84,height:4)
                    .opacity(revealed ? 1 : 0)
                    .scaleEffect(x:revealed || still ? 1 : 0.92,y:1)
                    .animation(FRBStyle.arrival.delay(0.08),value:revealed)
                }
                .offset(y:(still ? 0 : -lift) + (compact ? 111 : 132) + (revealed || still ? 0 : 10))
                .opacity(revealed ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .opacity(fading ? 0 : 1)
        .accessibilityHidden(true)
        .task(id:phase) {
            guard phase == .active else { opened = false; revealed = false; fading = false; return }
            let timing = style.timing(still:still)
            do {
                try await Task.sleep(for:.milliseconds(timing.start))
                let duration = Double(timing.reveal) / 1000
                withAnimation(still ? .easeOut(duration:0.2) : .timingCurve(0.77,0,0.175,1,duration:duration)) {
                    opened = true
                }
                try await Task.sleep(for:.milliseconds(timing.reveal))
                withAnimation(still ? .easeOut(duration:0.25) : .easeOut(duration:0.5)) { revealed = true }
                try await Task.sleep(for:.milliseconds(timing.hold))
                withAnimation(.timingCurve(0.23,1,0.32,1,duration:Double(timing.fade) / 1000)) { fading = true }
                try await Task.sleep(for:.milliseconds(timing.fade))
                try Task.checkCancellation()
                finish()
            } catch { return }
        }
    }
}

// L'ordine coincide con quello della barra nativa misurata dalla guida.
enum MainTab: Int, CaseIterable {
    case today, study, circulars, school, assistant
}

enum TodayPage: Hashable { case gmail }

struct RootTabs: View {
    @ObservedObject private var cloud = CloudAccount.shared
    @Binding var pendingRoute: URL?
    let tour: TourStep?
    @State private var targets = TourTargets()
    @State private var selectedTab = MainTab.today
    private var tab: MainTab { tour?.tab ?? selectedTab }
    @State private var todayPath: [TodayPage] = []
    @State private var studyPage = StudyPage.attivita
    @State private var studyVisit = 0
    @State private var schoolPath: [SchoolRoute] = []
    @AppStorage("openGmail") private var openGmail = false
    @AppStorage("openCircular") var open = ""
    @AppStorage("openAssistant") var assistant = false
    @AppStorage("stefyLocalContext") private var includeContext = false
    @Environment(\.modelContext) var db
    @EnvironmentObject var sync:CircularSync
    @EnvironmentObject var agenda:Agenda
    @Environment(\.scenePhase) var phase
    @Query(sort:\Lesson.start) var lessons:[Lesson]
    @Query var tasks:[Assignment]
    @Query var books:[CollectionBook]
    @AppStorage("studyAlerts") var studyAlerts = false
    @AppStorage("advance") var advance = 30

    init(pendingRoute: Binding<URL?>, tour: TourStep?) {
        _pendingRoute = pendingRoute
        self.tour = tour
    }

    var alarms:[StudyAlert] {
        guard studyAlerts else { return [] }
        let taskAlarms = tasks.filter { !$0.done }.map { StudyAlert(id:$0.alertID,title:$0.title,date:$0.due) }
        return taskAlarms + books.compactMap { book in
            guard !book.isFinished, let date = book.due else { return nil }
            return StudyAlert(id:book.alertID,title:book.title,date:date)
        }
    }
    var body: some View {
        if let tour {
            tabs
                .environment(targets)
                .environment(\.tourStep, tour)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .overlay { AppTutorial(step: tour, targets: targets) }
        } else {
            interactiveTabs
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { tab }, set: { if tour == nil { selectedTab = $0 } })) {
            NavigationStack(path: $todayPath) {
                Dashboard(openMail: { todayPath = [.gmail] })
                    .navigationDestination(for: TodayPage.self) { _ in GmailView() }
            }
            .modifier(TabArrival(active: tab == .today))
            .tabItem { Label("Oggi", systemImage: "sun.max") }.tag(MainTab.today)

            NavigationStack { StudyView(page: $studyPage) }
                .id(studyVisit)
                .modifier(TabArrival(active: tab == .study))
                .tabItem { Label("Studio", systemImage: "book.pages") }.tag(MainTab.study)

            NavigationStack { CircularsView() }
                .modifier(TabArrival(active: tab == .circulars))
                .tabItem { Label("Circolari", systemImage: "newspaper") }.tag(MainTab.circulars)

            NavigationStack(path:$schoolPath) {
                SchoolView().navigationDestination(for:SchoolRoute.self) { $0.destination.id($0) }
            }
            .modifier(TabArrival(active: tab == .school))
            .tabItem { Label("Scuola", systemImage: "building.columns") }.tag(MainTab.school)

            NavigationStack { AssistantView() }
                .modifier(TabArrival(active: tab == .assistant))
                .tabItem { Label("IA", systemImage: "sparkles") }.tag(MainTab.assistant)
        }.tint(FRBStyle.blue)
    }

    private var interactiveTabs: some View {
        tabs
        .sheet(isPresented:$cloud.openInbox) { NavigationStack { SchoolInbox() } }
        .background { WidgetPublisher(lessons:lessons,tasks:tasks,books:books) }
        .onReceive(NotificationCenter.default.publisher(for:.EKEventStoreChanged)) { _ in
            guard phase == .active, !FRBApp.testing else { return }
            Task { await agenda.reload() }
        }
        .onChange(of:open,initial:true) { _,value in if !value.isEmpty { selectedTab = .circulars } }
        .onChange(of:assistant,initial:true) { _,value in if value { selectedTab = .assistant; assistant = false } }
        .onChange(of:includeContext) { _,enabled in
            if enabled && !sync.busy { sync.prepareTexts(db,all:false) }
        }
        .onChange(of:openGmail,initial:true) { _,value in if value {
            let gmail = Gmail.shared
            let id = FRBSpace.defaults.string(forKey:"openMailbox") ?? "primary"
            gmail.select(id == "primary" ? gmail.accounts.first?.id ?? "" : id)
            todayPath = [.gmail]
            selectedTab = .today
            openGmail = false
        } }
        .onChange(of:pendingRoute,initial:true) { _,url in
            guard let url else { return }
            let host = url.host ?? ""
            if let page = StudyPage(rawValue: host) {
                // Un link deve arrivare alla sezione richiesta anche da un editor aperto.
                studyPage = page
                studyVisit += 1
                selectedTab = .study
            } else if let route = SchoolRoute(rawValue: host) {
                schoolPath = [route]
                selectedTab = .school
            } else {
                if url.host == "circolari", let source = (WidgetData.read() ?? WidgetSnapshot()).circularSource(for:url) {
                    open = source
                }
                switch host {
                case "circolari": selectedTab = .circulars
                case "assistente": selectedTab = .assistant
                case "scuola": selectedTab = .school
                default:
                    todayPath = host == "gmail" ? [.gmail] : []
                    selectedTab = .today
                }
            }
            pendingRoute = nil
        }.task(id:phase) {
            #if DEBUG
            if let reference = FRBApp.circularTestDate {
                let today = SchoolDay(date:reference)
                let day = SchoolDay(date:SchoolTime.calendar.date(byAdding:.day,value:1,to:today.date)!)
                for (id,group,time) in [(42,"triennio ITIS","11:15"),(43,"biennio ITIS","10:10"),
                                        (44,"3C Elettronica","10:35"),(45,"3C Liceo","12:05")] {
                    let sample = Bulletin(url:URL(string:"https://scuola.example/circolare/\(id)")!,
                        title:"\(id) – Orario delle lezioni",published:today.iso,description:"",
                        body:"Il \(day.label) le classi del \(group) usciranno alle ore \(time).",revision:"",attachments:[])
                    if let row = try? SavedBulletin(sample) { db.insert(row); try? db.save() }
                }
                sync.rebuildIndex(db)
            }
            #endif
            guard phase == .active,!FRBApp.testing else { return }
            while !Task.isCancelled {
                _ = await Gmail.shared.checkMail()
                do { try await Task.sleep(for:.seconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 600 : 120)) } catch { return }
                if CircularSync.automatic { await sync.refresh(db,background:true) }
            }
        }
        .onChange(of:alarms,initial:true) { _,_ in scheduleAlerts() }
        .onChange(of:advance) { _,_ in scheduleAlerts() }
        .onChange(of:phase,initial:true) { _,new in
            if new == .active { Task {
                guard !FRBApp.testing else { return }
                do { try LocalData.pruneChats(db) }
                catch { sync.message = "Impossibile aggiornare la cronologia. Riprova da Privacy e assistente." }
                await PushDelegate.enableNotifications()
                await agenda.reload()
            } }
        }
    }
    func scheduleAlerts() {
        let pending = alarms, enabled = studyAlerts, minutes = advance
        Task {
            do { try await StudyAlerts.shared.reconcile(pending,enabled:enabled,minutes:minutes) }
            catch { FRBSpace.defaults.set(error.localizedDescription,forKey:"studyError") }
        }
    }
}

private struct TabArrival:ViewModifier {
    let active:Bool
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.tourStep) private var tour
    func body(content:Content) -> some View {
        let animate = !reduce && tour == nil && !ProcessInfo.processInfo.isLowPowerModeEnabled
        content.opacity(active || !animate ? 1 : 0.55)
            .offset(y:active || !animate ? 0 : 10)
            .animation(animate && active ? .smooth(duration:0.23) : nil, value:active)
    }
}

// Each card owns its transition, even when two cards open the same screen.
struct SchoolLink<Destination: View, Card: View>: View {
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tourStep) private var tour
    @ViewBuilder var destination: () -> Destination
    @ViewBuilder var label: () -> Card

    var body: some View {
        let zoom = !reduceMotion && tour == nil && !ProcessInfo.processInfo.isLowPowerModeEnabled
        NavigationLink {
            if #available(iOS 18.0, *), zoom {
                destination().navigationTransition(.zoom(sourceID: "card", in: transition))
            } else {
                destination()
            }
        } label: {
            if #available(iOS 18.0, *), zoom {
                label().matchedTransitionSource(id: "card", in: transition)
            } else {
                label()
            }
        }
    }
}

private struct KeyboardDismissal:UIViewRepresentable {
    final class Anchor:UIView,UIGestureRecognizerDelegate {
        private lazy var tap:UITapGestureRecognizer = {
            let g = UITapGestureRecognizer(target:self,action:#selector(closeKeyboard))
            g.cancelsTouchesInView = false
            g.delaysTouchesEnded = false
            g.delegate = self
            return g
        }()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            window?.addGestureRecognizer(tap)
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextInput || current is UIControl { return false }
                view = current.superview
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer) -> Bool { true }
        @objc private func closeKeyboard() { window?.endEditing(true) }
    }
    func makeUIView(context:Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView:Anchor,context:Context) {}
}

struct TalkToFRB: AppIntent {
    static var title:LocalizedStringResource = "Apri l’assistente Francesco Redi"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        FRBSpace.defaults.set(true,forKey:"openAssistant")
        return .result()
    }
}
struct FRBSiri: AppShortcutsProvider {
    static var appShortcuts:[AppShortcut] {
        AppShortcut(intent:TalkToFRB(),phrases:["Parla con \(.applicationName)"],shortTitle:"Parla con Francesco Redi",systemImageName:"bubble.left")
        AppShortcut(intent:ReadLessons(),phrases:["Leggi le prossime lezioni con \(.applicationName)"],shortTitle:"Prossime lezioni",systemImageName:"book")
    }
}

struct ReadLessons:AppIntent {
    static var title:LocalizedStringResource = "Leggi le prossime lezioni"
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard FRBSpace.available, FRBSpace.defaults.bool(forKey:"shareWeek"), !FRBSpace.defaults.bool(forKey:"lock"),
              let week = WidgetData.read()?.week, let (date,lessons) = WidgetData.next(.now,week:week) else {
            return .result(dialog:"Apri Francesco Redi per consultare o configurare l’orario.")
        }
        let day = SchoolTime.weekdays[SchoolTime.calendar.component(.weekday,from:date)-1]
        let list = lessons.map { SchoolTime.clock($0.minutes) + " " + $0.subject }.joined(separator:", ")
        return .result(dialog:"\(day): \(list)")
    }
}

