import SwiftUI
import SwiftData
import LocalAuthentication
import WidgetKit
import AppIntents

@main struct FRBApp: App {
    static var testing:Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-FRBUITest")
        #else
        false
        #endif
    }
    @UIApplicationDelegateAdaptor(PushDelegate.self) var delegate
    @StateObject private var account = AccountSession.start()
    @StateObject var agenda = Agenda()
    @StateObject var sync = CircularSync.shared
    @AppStorage("theme") var theme = "Automatico"
    init() {
        if !Self.testing { LegacyDownloads.retire() }
        UserDefaults.standard.register(defaults:["quietStart":0,"quietEnd":0])
    }
    var body: some Scene {
        WindowGroup {
            AppGate()
                .background(KeyboardDismissal())
                .tint(FRBStyle.blue)
                .scrollDismissesKeyboard(.interactively)
                .environmentObject(agenda).environmentObject(sync).environmentObject(account)
                .environment(\.locale,Locale(identifier:"it_IT")).environment(\.timeZone,SchoolTime.calendar.timeZone)
                .preferredColorScheme(theme == "Automatico" ? nil : (theme == "Scuro" ? .dark:.light))
        }.modelContainer(for:[SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,Participant.self,SchoolFile.self,ChatLine.self],inMemory:Self.testing)
    }
}
extension Notification.Name {
    static let lockFRB = Notification.Name("FRBLock")
}
struct AppGate: View {
    @EnvironmentObject private var session: AccountSession
    @Environment(\.scenePhase) var phase
    @AppStorage("lock") var lock = false
    @AppStorage("privacyNotice") private var notice = 0
    @AppStorage("welcomeShown") private var welcomeShown = false
    static func needsWelcome(shown: Bool, notice: Int, state: AccountSession.State) -> Bool {
        !shown && notice == 0 && state == .registration
    }
    private var showingBrand: Bool {
        !FRBApp.testing && Self.needsWelcome(shown:welcomeShown,notice:notice,state:session.state)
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
                            if notice == 0, case .active = session.state, UserDefaults.standard.object(forKey: "retain") == nil {
                                UserDefaults.standard.set(7, forKey: "retain")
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
                    }.buttonStyle(.borderedProminent)
                    if !error.isEmpty { Text(error) }
                }
            }
            if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onAppear {
            if !UserDefaults.standard.bool(forKey: "shareWeek"), WidgetData.defaults?.data(forKey: "week") != nil {
                WidgetData.defaults?.removeObject(forKey: "week")
                WidgetCenter.shared.reloadAllTimelines()
            }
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
                WelcomeAnimation { welcomeShown = true }
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .onChange(of:phase) { _,new in
            if new == .background {
                unlocked = false
                PushDelegate.scheduleIfNeeded()
            }
        }
        .onChange(of:lock) { _,value in
            if value { WidgetData.defaults?.removeObject(forKey:"week"); WidgetCenter.shared.reloadAllTimelines() }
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
                Button("Riprova") { session.reload() }
            }
        case .registration:
            AccountForm(account: nil)
        case .active(let account):
            RootTabs(pendingRoute: $pendingRoute, tour: account.tutorialStep.map { TourStep(rawValue: $0) ?? .today })
                .id(account.tutorialStep != nil)
        case .signingOut:
            ProgressView("Disconnessione in corso…")
                .tint(FRBStyle.blue)
                .task {
                    pendingRoute = nil
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    session.finishSignOut()
                }
        }
    }
}
private struct WelcomeAnimation: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moved = false
    @State private var revealed = false
    let finish: () -> Void

    var body: some View {
        GeometryReader { geometry in
            // Stesso centro, sfondo e marchio da 112 pt del LaunchScreen.
            let width = min(410, max(0, geometry.size.width - 32))
            let logo = min(112, width * 0.30)
            let travel = (width - logo) / 2
            let still = reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
            ZStack {
                Color.white
                Text("\(Text("Francesco").foregroundStyle(FRBStyle.action)) \(Text("Redi").foregroundStyle(FRBStyle.wine))")
                    .font(.system(size:36,weight:.bold,design:.rounded))
                    .lineLimit(1).minimumScaleFactor(0.35)
                    .frame(width:max(0, width - logo - 12),alignment:.leading)
                    .offset(x:(logo + 12) / 2 + (revealed || still ? 0 : 10))
                    .opacity(revealed ? 1 : 0)
                Image("Brand").resizable().scaledToFit()
                    .frame(width:112,height:112)
                    .scaleEffect(moved || still ? logo / 112 : 1)
                    .offset(x:moved || still ? -travel : 0)
            }
        }
        .task(id:phase) {
            guard phase == .active else { moved = false; revealed = false; return }
            do {
                if !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled {
                    try await Task.sleep(for:.milliseconds(180))
                    withAnimation(.timingCurve(0.77,0,0.175,1,duration:0.5)) { moved = true }
                    try await Task.sleep(for:.milliseconds(420))
                }
                withAnimation(.timingCurve(0.23,1,0.32,1,duration:0.25)) { revealed = true }
                try await Task.sleep(for:.milliseconds(750))
                try Task.checkCancellation()
                withAnimation(.timingCurve(0.23,1,0.32,1,duration:0.2)) { finish() }
            } catch { return }
        }
    }
}

struct RootTabs: View {
    @Binding var pendingRoute: URL?
    let tour: TourStep?
    @State private var targets = TourTargets()
    @State private var selectedTab = 0
    private var tab: Int { tour?.tab ?? selectedTab }
    @State private var schoolPath: [String] = []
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
    @AppStorage("lock") var privateMode = false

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
    @AppStorage("shareWeek") private var shareWeek = false
    var snapshot: [WeekLesson] { privateMode || !shareWeek ? [] : lessons.map { WeekLesson(day:$0.day,minutes:$0.start,subject:$0.subject) } }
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
            NavigationStack { Dashboard() }.modifier(TabArrival(active:tab == 0)).tabItem { Label("Oggi",systemImage:"house.fill") }.tag(0)
            NavigationStack { CircularsView() }.modifier(TabArrival(active:tab == 1)).tabItem { Label("Circolari",systemImage:"doc.text.fill") }.tag(1)
            NavigationStack { GmailView() }.modifier(TabArrival(active:tab == 2)).tabItem { Label("Gmail",systemImage:"envelope.fill") }.tag(2)
            NavigationStack(path:$schoolPath) { SchoolView().navigationDestination(for:String.self) { _ in AgendaView() } }.modifier(TabArrival(active:tab == 3)).tabItem { Label("Scuola",systemImage:"books.vertical.fill") }.tag(3)
            NavigationStack { AssistantView() }.modifier(TabArrival(active:tab == 4)).tabItem { Label("IA",systemImage:"bubble.left.and.bubble.right.fill") }.tag(4)
        }.tint(FRBStyle.blue)
    }

    private var interactiveTabs: some View {
        tabs
        .onChange(of:open,initial:true) { _,value in if !value.isEmpty { selectedTab = 1 } }
        .onChange(of:assistant,initial:true) { _,value in if value { selectedTab = 4; assistant = false } }
        .onChange(of:includeContext) { _,enabled in
            if enabled && !sync.busy { sync.prepareTexts(db,all:false) }
        }
        .onChange(of:openGmail,initial:true) { _,value in if value {
            let gmail = Gmail.shared
            let id = UserDefaults.standard.string(forKey:"openMailbox") ?? "primary"
            gmail.select(id == "primary" ? gmail.accounts.first?.id ?? "" : id)
            selectedTab = 2
            openGmail = false
        } }
        .onChange(of:pendingRoute,initial:true) { _,url in
            guard let url else { return }
            if url.host == "agenda" { schoolPath = ["agenda"]; selectedTab = 3 }
            else { selectedTab = ["oggi":0,"circolari":1,"gmail":2,"scuola":3,"assistente":4][url.host ?? ""] ?? 0 }
            pendingRoute = nil
        }.onChange(of:snapshot,initial:true) { _,value in
            if let shared = WidgetData.defaults, let data = try? JSONEncoder().encode(value), shared.data(forKey:"week") != data {
                shared.set(data,forKey:"week"); WidgetCenter.shared.reloadTimelines(ofKind:"StefyWeek")
            }
        }.task(id:phase) {
            #if DEBUG
            if FRBApp.testing && ProcessInfo.processInfo.arguments.contains("-FRBCircularTest") {
                let today = SchoolDay(date:.now)
                let day = SchoolDay(date:SchoolTime.calendar.date(byAdding:.day,value:1,to:today.date)!)
                for (id,group,time) in [(42,"triennio ITIS","11:15"),(43,"biennio ITIS","10:10")] {
                    let sample = Bulletin(url:URL(string:"https://scuola.example/circolare/\(id)")!,
                        title:"\(id) – Orario delle lezioni",published:today.iso,description:"",
                        body:"Il \(day.label) le classi del \(group) usciranno alle ore \(time).",revision:"",attachments:[])
                    if let row = try? SavedBulletin(sample) { db.insert(row); try? db.save() }
                }
            }
            #endif
            guard phase == .active,!FRBApp.testing else { return }
            while !Task.isCancelled {
                _ = await Gmail.shared.checkMail()
                do { try await Task.sleep(for:.seconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 600 : 120)) } catch { return }
                if CircularSync.automatic { await sync.refresh(db,background:true) }
            }
        }.onChange(of:phase) { _, value in if value == .background { sync.stopPreparing() } }
        .onChange(of:alarms,initial:true) { _,_ in scheduleAlerts() }
        .onChange(of:advance) { _,_ in scheduleAlerts() }
        .onChange(of:phase,initial:true) { _,new in
            if new == .active { Task {
                guard !FRBApp.testing else { return }
                do { try LocalData.pruneChats(db) }
                catch { sync.message = "Impossibile aggiornare la cronologia. Riprova da Privacy e assistente." }
                await PushDelegate.enableNotifications()
                await agenda.reload()
                let last = UserDefaults.standard.double(forKey:"lastAttempt")
                if CircularSync.automatic && Date.now.timeIntervalSince1970-last > 900 {
                    UserDefaults.standard.set(Date.now.timeIntervalSince1970,forKey:"lastAttempt")
                    await sync.refresh(db)
                }
            } }
        }
    }
    func scheduleAlerts() {
        let pending = alarms, enabled = studyAlerts, minutes = advance
        Task {
            do { try await StudyAlerts.shared.reconcile(pending,enabled:enabled,minutes:minutes) }
            catch { UserDefaults.standard.set(error.localizedDescription,forKey:"studyError") }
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
        UserDefaults.standard.set(true,forKey:"openAssistant")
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
        guard UserDefaults.standard.bool(forKey:"shareWeek"), !UserDefaults.standard.bool(forKey:"lock"),let (date,lessons) = WidgetData.next(.now) else {
            return .result(dialog:"Apri Francesco Redi per consultare o configurare l’orario.")
        }
        let day = SchoolTime.weekdays[SchoolTime.calendar.component(.weekday,from:date)-1]
        let list = lessons.map { SchoolTime.clock($0.minutes) + " " + $0.subject }.joined(separator:", ")
        return .result(dialog:"\(day): \(list)")
    }
}

