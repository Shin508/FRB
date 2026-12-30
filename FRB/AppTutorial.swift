import SwiftUI

enum TourStep: Int, CaseIterable {
    case today, circulars, mail, school, agenda, tasks, timetable, collections, documents, settings, assistant, profile

    var tab: MainTab {
        switch self {
        case .today, .profile, .mail: .today
        case .tasks, .timetable, .agenda: .study
        case .circulars: .circulars
        case .assistant: .assistant
        case .school, .collections, .documents, .settings: .school
        }
    }

    var content: (title: String, symbol: String, text: String) {
        switch self {
        case .today:
            ("La tua giornata", "sun.max.fill", "Tocca la lezione per provare l’orario senza salvare dati. In Oggi vedrai quanto manca alla fine della lezione. Con i cursori in alto riordini la pagina.")
        case .circulars:
            ("Circolari", "newspaper.fill", "FRB filtra gli avvisi in base a classe, indirizzo e sede. Cerca per numero o titolo. In Tutte trovi l’archivio completo.")
        case .mail:
            ("Gmail", "envelope.fill", "Apri la busta in alto su Oggi. Accedi con Google e scegli se vuoi anche inviare email. Dal menu cambi casella. Il filtro usa i messaggi già caricati.")
        case .school:
            ("Scuola", "building.columns.fill", "Qui trovi raccolte, documenti, impostazioni e i servizi del tuo istituto. Per compiti, orario e agenda passa a Studio.")
        case .agenda:
            ("Agenda", "calendar", "In Studio scegli Agenda. Collega Calendario o Promemoria di Apple e scegli gli elenchi da mostrare. Con il + prepari un evento o un promemoria.")
        case .tasks:
            ("Attività", "checklist", "Con Nuova attività aggiungi compiti e verifiche. Per spuntare un compito direttamente da Oggi, tocca il cerchio accanto al titolo.")
        case .timetable:
            ("Orario", "clock.fill", "Aggiungi materia, giorno e orari della lezione. Puoi indicare anche aula e docente. Le lezioni si ripetono ogni settimana.")
        case .collections:
            ("Raccolte di classe", "person.2.fill", "Tocca una sigla per registrare quote e moduli. In rosso trovi le consegne mancanti. Esporta il resoconto in PDF o come messaggio.")
        case .documents:
            ("Documenti", "folder.fill", "Qui trovi gli allegati salvati e i file che importi. Apri un documento per dargli una categoria, condividerlo o riassumerlo.")
        case .settings:
            ("Impostazioni", "gearshape.fill", "Cambia aspetto e avvisi. In Privacy e assistente gestisci chat e blocco. In Archivio ed esportazione gestisci i dati locali.")
        case .assistant:
            ("Assistente IA", "sparkles", "Scrivi cosa vuoi ricordare e controlla la proposta prima di salvarla. Puoi anche cercare circolari e verificare variazioni di orario in FRB.")
        case .profile:
            ("Il tuo profilo", "person.crop.circle.fill", "Da Oggi tocca la foto o le iniziali per cambiare i tuoi dati. Qui trovi anche Rivedi il tutorial. Quando vuoi, premi Inizia.")
        }
    }

    // A single school trip connects the exercises. None of the samples are saved.
    var example: (prompt: String, action: String, result: String, symbol: String) {
        switch self {
        case .today:
            ("Scienze · 18 min alla fine", "Apri l’orario", "Scienze · 9–10\nStoria · 10–11", "clock.fill")
        case .circulars:
            ("Uscita al museo", "Cerca il titolo", "N. 24 · Uscita al museo", "doc.text.magnifyingglass")
        case .mail:
            ("3 messaggi in arrivo", "Filtra da leggere", "1 da leggere · Modulo per il museo", "envelope.badge.fill")
        case .school:
            ("Dove trovi il modulo?", "Trova lo strumento", "Documenti · File e allegati", "folder.fill")
        case .agenda:
            ("Visita al museo · Venerdì", "Aggiungi evento", "Venerdì · 9–12\nVisita al museo", "calendar.badge.checkmark")
        case .tasks:
            ("Portare il modulo", "Completa l’attività", "Portare il modulo", "checkmark.circle.fill")
        case .timetable:
            ("Lunedì · 9–10", "Aggiungi Scienze", "Scienze · Aula 4\nOgni lunedì alle 9", "calendar")
        case .collections:
            ("2 moduli su 3 · Manca AR", "Segna la consegna di AR", "3 moduli su 3 · Tutti consegnati", "person.3.fill")
        case .documents:
            ("Autorizzazione.pdf", "Assegna a Uscite", "Uscite / Autorizzazione.pdf", "folder.badge.plus")
        case .settings:
            ("Aspetto chiaro", "Prova il tema scuro", "Aspetto scuro", "moon.stars.fill")
        case .assistant:
            ("Ricordami domani alle 8 di portare il modulo", "Prepara il promemoria", "Domani alle 8 · Portare il modulo", "bell.badge.fill")
        case .profile:
            ("Anna Rossi · 3B", "Mostra le iniziali", "AR · Anna Rossi", "person.crop.circle.fill")
        }
    }
}

extension EnvironmentValues {
    @Entry var tourStep: TourStep? = nil
}

@Observable final class TourTargets {
    var frames: [TourStep: CGRect] = [:]
}

// Record the live control bounds, including changes in scroll position and text size.
private struct TourTarget: ViewModifier {
    @Environment(TourTargets.self) private var targets: TourTargets?
    @Environment(\.tourStep) private var current
    let step: TourStep

    func body(content: Content) -> some View {
        content.background {
            if current == step {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    targets?.frames[step] = frame
                }
            }
        }
    }
}

extension View {
    func tourTarget(_ step: TourStep) -> some View {
        modifier(TourTarget(step: step))
    }
}

private struct TabButtonProbe: UIViewRepresentable {
    let report: ([Int: CGRect]) -> Void

    final class Probe: UIView {
        var report: (([Int: CGRect]) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            DispatchQueue.main.async { [weak self] in self?.measure() }
        }

        private func measure() {
            guard let window else { return }
            func findBar(_ view: UIView) -> UITabBar? {
                if let bar = view as? UITabBar, !bar.isHidden, bar.alpha > 0 { return bar }
                for child in view.subviews {
                    if let bar = findBar(child) { return bar }
                }
                return nil
            }
            func buttons(_ view: UIView) -> [CGRect] {
                if view.isHidden || view.alpha == 0 { return [] }
                if view is UIControl, view.bounds.width > 30, view.bounds.height > 25 {
                    return [view.convert(view.bounds, to: window)]
                }
                return view.subviews.flatMap { buttons($0) }
            }
            guard let bar = findBar(window), let count = bar.items?.count, count == MainTab.allCases.count else {
                report?([:])
                return
            }
            var frames = buttons(bar).filter { window.bounds.contains($0.centerPoint) }.sorted { $0.minX < $1.minX }
            if bar.effectiveUserInterfaceLayoutDirection == .rightToLeft { frames.reverse() }
            report?(frames.count == count ? Dictionary(uniqueKeysWithValues: frames.enumerated().map { ($0.offset, $0.element) }) : [:])
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = report
        view.setNeedsLayout()
    }
}

private extension CGRect {
    var centerPoint: CGPoint { CGPoint(x: midX, y: midY) }
}

// Work in the overlay's coordinate space. A tab may briefly be offscreen as
// UIKit changes sections, and split view can move the origin of the window.
struct TourLayout {
    let hole: CGRect
    let above: Bool
    let height: CGFloat

    init(bounds: CGRect, target: CGRect?) {
        let local = (target ?? .null).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let visible = local.intersection(CGRect(origin: .zero, size: bounds.size))
        hole = visible.isEmpty ? .zero : visible.insetBy(dx: -4, dy: -4)
        above = hole.midY > bounds.height / 2
        let space = above ? hole.minY : bounds.height - hole.maxY
        height = min(bounds.height, max(220, space - 14))
    }
}

struct AppTutorial: View {
    let step: TourStep
    let targets: TourTargets
    @EnvironmentObject private var session: AccountSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tabFrames: [Int: CGRect] = [:]
    @State private var failed = false
    @State private var tried: Set<TourStep> = []
    @AccessibilityFocusState private var readingTitle: Bool

    private var animate: Bool { !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var done: Bool { tried.contains(step) }
    private var motion: Animation? { animate ? .smooth(duration: 0.23) : nil }

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let nativeTab = [.circulars, .school].contains(step) ? tabFrames[step.tab.rawValue] : nil
            let layout = TourLayout(bounds: bounds, target: nativeTab ?? targets.frames[step])
            ZStack {
                spotlight(layout.hole, round: step == .profile || nativeTab != nil)
                card
                    .frame(maxWidth: 430)
                    .padding(.horizontal, 14)
                    .frame(maxHeight: layout.height, alignment: layout.above ? .bottom : .top)
                    .frame(maxHeight: .infinity, alignment: layout.above ? .top : .bottom)
                    .animation(motion, value: layout.above)
            }
            .background {
                TabButtonProbe { frames in
                    if tabFrames != frames { tabFrames = frames }
                }
            }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { move(nil) }
        .sensoryFeedback(.success, trigger: tried) { before, after in after.count > before.count }
        .alert("Impossibile salvare i progressi", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Controlla lo spazio disponibile e riprova.") }
    }

    private func spotlight(_ hole: CGRect, round: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: round ? hole.height / 2 : 18, style: .continuous)
        let tint = done ? Color.mint : Color.cyan
        return ZStack {
            Color.black.opacity(0.64).ignoresSafeArea()
                .overlay {
                    if !hole.isEmpty {
                        shape.frame(width: hole.width, height: hole.height)
                            .position(hole.centerPoint).blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            if !hole.isEmpty {
                Button(action: practice) {
                    shape.strokeBorder(LinearGradient(colors: [.white, tint, .white],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2.5)
                        .shadow(color: tint.opacity(0.65), radius: 7)
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .frame(width: hole.width, height: hole.height)
                .position(hole.centerPoint)
                .accessibilityLabel(done ? "Ripeti la prova" : step.example.action)
                .accessibilityHint("Esempio senza salvataggio")
                .accessibilityIdentifier("spotlight.\(step.rawValue)")
            }
        }
        .animation(motion, value: hole)
    }

    private var card: some View {
        ViewThatFits(in: .vertical) {
            contents.fixedSize(horizontal: false, vertical: true)
            ScrollView { contents }.id(step)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            shape.fill(FRBStyle.surface)
                .overlay {
                    shape.fill(LinearGradient(colors: [FRBStyle.blue.opacity(0.10), .clear, .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay { shape.strokeBorder(FRBStyle.line, lineWidth: 1) }
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        }
        .onChange(of: step, initial: true) { _, _ in readingTitle = true }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            navigation
            HStack(spacing: 4) {
                ForEach(TourStep.allCases, id: \.self) { item in
                    Capsule().fill(item.rawValue <= step.rawValue ? FRBStyle.blue : FRBStyle.line)
                        .frame(height: 4)
                        .scaleEffect(y: item == step ? 1.5 : 1)
                }
            }.animation(motion, value: step).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(step.content.title).font(.title2.bold()).foregroundStyle(FRBStyle.heading)
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($readingTitle)
                    .accessibilityIdentifier("tourTitle")
                Text(step.content.text).font(.subheadline).lineSpacing(2)
                TourExercise(step: step, done: done, animate: animate, practice: practice)
            }
            .fixedSize(horizontal: false, vertical: true)
            .id(step)
            .transition(animate ? .opacity.combined(with: .offset(y: 8)) : .identity)
            HStack(spacing: 12) {
                if step != .today {
                    Button { move(TourStep(rawValue: step.rawValue - 1)) } label: {
                        Image(systemName: "chevron.left").font(.headline)
                            .frame(width: 48, height: 48)
                            .background(FRBStyle.blue.opacity(0.10), in: Circle())
                    }.accessibilityLabel("Indietro")
                }
                Button { move(TourStep(rawValue: step.rawValue + 1)) } label: {
                    HStack {
                        Text(step == .profile ? "Inizia" : "Avanti")
                        Image(systemName: step == .profile ? "checkmark" : "arrow.right")
                            .accessibilityHidden(true)
                    }
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(FRBStyle.banner, in: Capsule())
                }
            }.buttonStyle(SchoolPressStyle())
        }.tint(FRBStyle.blue)
        .animation(motion, value: step)
    }

    private var navigation: some View {
        HStack {
            Menu {
                ForEach(TourStep.allCases, id: \.self) { item in
                    Button { move(item) } label: {
                        Label(item.content.title, systemImage: item == step ? "checkmark" : item.content.symbol)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                    Text("\(step.rawValue + 1) di \(TourStep.allCases.count)").monospacedDigit()
                        .contentTransition(animate ? .numericText() : .identity)
                        .animation(motion, value: step)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }.font(.subheadline.bold()).frame(minHeight: 44)
            }.accessibilityLabel("Indice della guida")
                .accessibilityValue("Tappa \(step.rawValue + 1) di \(TourStep.allCases.count)")
            Spacer(minLength: 4)
            Button("Salta") { move(nil) }
                .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                .accessibilityHint("Chiude la guida. Puoi riaprirla dal profilo.")
        }
    }

    private func practice() {
        withAnimation(animate ? .spring(duration: 0.42, bounce: 0.12) : nil) {
            if done { tried.remove(step) } else { tried.insert(step) }
        }
    }

    private func move(_ destination: TourStep?) {
        do { try session.setTutorialStep(destination?.rawValue) }
        catch { failed = true }
    }
}

// Both the highlighted control and the example use this same reversible action.
private struct TourExercise: View {
    let step: TourStep
    let done: Bool
    let animate: Bool
    let practice: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var caption: String {
        if done, step == .assistant, let draft = AgendaDraft.parse(step.example.prompt, now: .now) {
            let clock = SchoolTime.calendar.dateComponents([.hour, .minute], from: draft.date)
            let time = SchoolTime.clock((clock.hour ?? 0) * 60 + (clock.minute ?? 0))
            return "\(draft.title) · Domani alle \(time)"
        }
        return done ? step.example.result : step.example.prompt
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return Button(action: practice) {
            layout {
                badge
                VStack(alignment: .leading, spacing: 4) {
                    Text(done ? "Prova completata" : "Esempio").font(.caption.weight(.medium))
                        .foregroundStyle(done ? FRBStyle.success : Color.secondary)
                    Text(caption).font(.subheadline.bold()).foregroundStyle(FRBStyle.heading)
                        .strikethrough(done && step == .tasks)
                        .contentTransition(animate ? .numericText() : .identity)
                    if step == .collections {
                        ProgressView(value: done ? 3.0 : 2.0, total: 3)
                            .tint(done ? FRBStyle.success : FRBStyle.blue)
                            .padding(.vertical, 3)
                    }
                    Label(done ? "Riprova" : step.example.action,
                          systemImage: done ? "arrow.counterclockwise" : "hand.tap.fill")
                        .font(.footnote.bold()).foregroundStyle(FRBStyle.blue)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading).padding(12)
            .background(FRBStyle.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(SchoolPressStyle())
        .transformEnvironment(\.colorScheme) { scheme in
            if step == .settings { scheme = done ? .dark : .light }
        }
        .accessibilityLabel("Esempio. " + (done ? "Riprova" : step.example.action))
        .accessibilityValue(done ? "Prova completata. " + caption : caption)
        .accessibilityHint("Questa prova non salva dati.")
        .accessibilityIdentifier("tourPractice")
    }

    private var badge: some View {
        ZStack {
            Circle().fill((done ? FRBStyle.success : FRBStyle.blue).opacity(0.13))
            if step == .profile && done {
                Text("AR").font(.headline)
            } else {
                Image(systemName: done ? step.example.symbol : step.content.symbol)
                    .font(.title2.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .id(done).transition(animate ? .scale(scale: 0.92).combined(with: .opacity) : .identity)
            }
            if done {
                Image(systemName: "checkmark.circle.fill").font(.body.bold())
                    .background(FRBStyle.surface, in: Circle()).offset(x: 17, y: 17)
                    .transition(animate ? .scale(scale: 0.9).combined(with: .opacity) : .identity)
            }
        }
        .overlay {
            if done && animate {
                TourSparkles()
            }
        }
        .foregroundStyle(done ? FRBStyle.success : FRBStyle.blue)
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}

// A single burst on completion. No timers or repeating animation in the guide.
private struct TourSparkles: View {
    @State private var expanded = false

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                Capsule().fill(i.isMultiple(of: 2) ? FRBStyle.blue : FRBStyle.success)
                    .frame(width: 3, height: 7)
                    .offset(y: expanded ? -34 : -16)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
        }
        .opacity(expanded ? 0 : 1)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: 0.42)) { expanded = true } }
    }
}

#Preview("Guida · consegne") {
    TourExercise(step: .collections, done: false, animate: true) {}.padding()
}

#Preview("Guida · testo grande") {
    TourExercise(step: .assistant, done: true, animate: false) {}
        .dynamicTypeSize(.accessibility2).preferredColorScheme(.dark).padding()
}
