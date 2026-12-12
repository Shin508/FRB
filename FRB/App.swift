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
    @StateObject var agenda = Agenda()
    @StateObject var sync = CircularSync.shared
    @AppStorage("theme") var theme = "Automatico"
    init() {
        UserDefaults.standard.register(defaults:["attempts":4,"timeout":40.0,"temperature":0.3,"quietStart":0,"quietEnd":0])
    }
    var body: some Scene {
        WindowGroup {
            AppGate()
                .background(KeyboardDismissal())
                .scrollDismissesKeyboard(.interactively)
                .environmentObject(agenda).environmentObject(sync)
                .environment(\.locale,Locale(identifier:"it_IT")).environment(\.timeZone,SchoolTime.calendar.timeZone)
                .preferredColorScheme(theme == "Automatico" ? nil : (theme == "Scuro" ? .dark:.light))
        }.modelContainer(for:[SavedBulletin.self,Lesson.self,Assignment.self,CollectionBook.self,Participant.self,SchoolFile.self,ChatLine.self],inMemory:Self.testing)
    }
}
struct AppGate: View {
    @Environment(\.scenePhase) var phase
    @AppStorage("lock") var lock = false
    @State private var showingBrand = !FRBApp.testing
    @State private var pendingRoute: URL?
    @State var unlocked = false
    @State var error = ""
    var body: some View {
        ZStack {
            if !lock || unlocked { RootTabs(pendingRoute: $pendingRoute) }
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
            if phase != .active && lock { Color(uiColor:.systemBackground).ignoresSafeArea() }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onOpenURL { url in
            if url.scheme == "stefy" { pendingRoute = url }
        }
        .allowsHitTesting(!showingBrand)
        .overlay {
            if showingBrand {
                WelcomeAnimation {
                    showingBrand = false
                }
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
}
private struct WelcomeAnimation: View {
    private enum Beat { case still, lift, greeting }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var beat = Beat.still
    let finish: () -> Void

    var body: some View {
        ZStack {
            Color.white
            Image("Brand")
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                .scaleEffect(beat == .lift ? 1.12 : 1)
                .rotationEffect(.degrees(beat == .lift ? -6 : 0))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "sparkles")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.indigo)
                        .scaleEffect(beat == .still ? 0.9 : 1)
                        .offset(x: beat == .still ? 6 : 18, y: beat == .greeting ? -18 : -8)
                        .opacity(beat == .lift ? 1 : 0)
                }
                .overlay(alignment: .bottom) {
                    Text("Ciao!")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.indigo)
                        .alignmentGuide(.bottom) { $0[.top] - 10 }
                        .offset(y: beat == .greeting ? 0 : 8)
                        .opacity(beat == .greeting ? 1 : 0)
                }
                .offset(y: beat == .still ? 0 : -18)
        }
        .task(id: reduceMotion) {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.18)) { finish() }
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(100))
                withAnimation(.spring(duration: 0.5, bounce: 0.2)) { beat = .lift }
                try await Task.sleep(for: .milliseconds(520))
                withAnimation(.spring(duration: 0.5, bounce: 0.15)) { beat = .greeting }
                try await Task.sleep(for: .milliseconds(1580))
                withAnimation(.easeOut(duration: 0.3)) { finish() }
            } catch { return }
        }
    }
}

struct RootTabs: View {
    @Binding var pendingRoute: URL?
    @State var tab = 0
    @State private var schoolPath: [String] = []
    @AppStorage("openGmail") private var openGmail = false
    @AppStorage("openCircular") var open = ""
    @AppStorage("openAssistant") var assistant = false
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

    init(pendingRoute: Binding<URL?>) {
        _pendingRoute = pendingRoute
    }

    var alarms:[StudyAlert] {
        guard studyAlerts else { return [] }
        let taskAlarms = tasks.filter { !$0.done }.map { StudyAlert(id:$0.alertID,title:$0.title,date:$0.due) }
        return taskAlarms + books.compactMap { book in
            guard !book.isFinished, let date = book.due else { return nil }
            return StudyAlert(id:book.alertID,title:book.title,date:date)
        }
    }
    var snapshot: [WeekLesson] { privateMode ? [] : lessons.map { WeekLesson(day:$0.day,minutes:$0.start,subject:$0.subject) } }
    var body: some View {
        TabView(selection:$tab) {
            NavigationStack { Dashboard() }.modifier(TabArrival(active:tab == 0)).tabItem { Label("Oggi",systemImage:"house") }.tag(0)
            NavigationStack { CircularsView() }.modifier(TabArrival(active:tab == 1)).tabItem { Label("Circolari",systemImage:"doc.text") }.tag(1)
            NavigationStack { GmailView() }.modifier(TabArrival(active:tab == 2)).tabItem { Label("Gmail",systemImage:"envelope") }.tag(2)
            NavigationStack(path:$schoolPath) { SchoolView().navigationDestination(for:String.self) { _ in AgendaView() } }.modifier(TabArrival(active:tab == 3)).tabItem { Label("Scuola",systemImage:"books.vertical") }.tag(3)
            NavigationStack { AssistantView() }.modifier(TabArrival(active:tab == 4)).tabItem { Label("IA",systemImage:"bubble.left.and.bubble.right") }.tag(4)
        }.tint(.indigo)
        .onChange(of:open,initial:true) { _,value in if !value.isEmpty { tab = 1 } }
        .onChange(of:assistant,initial:true) { _,value in if value { tab = 4; assistant = false } }
        .onChange(of:openGmail,initial:true) { _,value in if value { tab = 2; openGmail = false } }
        .onChange(of:pendingRoute,initial:true) { _,url in
            guard let url else { return }
            if url.host == "agenda" { schoolPath = ["agenda"]; tab = 3 }
            else { tab = ["oggi":0,"circolari":1,"gmail":2,"scuola":3,"assistente":4][url.host ?? ""] ?? 0 }
            pendingRoute = nil
        }.onChange(of:snapshot,initial:true) { _,value in
            if let shared = WidgetData.defaults, let data = try? JSONEncoder().encode(value), shared.data(forKey:"week") != data {
                shared.set(data,forKey:"week"); WidgetCenter.shared.reloadTimelines(ofKind:"StefyWeek")
            }
        }.task(id:phase) {
            guard phase == .active,!FRBApp.testing else { return }
            while !Task.isCancelled {
                _ = await Gmail.shared.checkMail()
                do { try await Task.sleep(nanoseconds:120_000_000_000) } catch { return }
                await sync.refresh(db)
            }
        }.onChange(of:alarms,initial:true) { _,_ in scheduleAlerts() }
        .onChange(of:advance) { _,_ in scheduleAlerts() }
        .onChange(of:phase,initial:true) { _,new in
            if new == .active { Task {
                await PushDelegate.enableNotifications()
                await agenda.reload()
                let last = UserDefaults.standard.double(forKey:"lastAttempt")
                if Date.now.timeIntervalSince1970-last > 900 {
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
    func body(content:Content) -> some View {
        content.opacity(active || reduce ? 1 : 0.6)
            .offset(y:active || reduce ? 0 : 7)
            .animation(reduce ? nil : .easeOut(duration:0.19),value:active)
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
        guard !UserDefaults.standard.bool(forKey:"lock"),let (date,lessons) = WidgetData.next(.now) else {
            return .result(dialog:"Apri Francesco Redi per consultare o configurare l’orario.")
        }
        let day = SchoolTime.weekdays[SchoolTime.calendar.component(.weekday,from:date)-1]
        let list = lessons.map { SchoolTime.clock($0.minutes) + " " + $0.subject }.joined(separator:", ")
        return .result(dialog:"\(day): \(list)")
    }
}

