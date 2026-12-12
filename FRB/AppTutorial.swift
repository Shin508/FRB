import SwiftUI

enum TourStep: Int, CaseIterable {
    case today, circulars, mail, school, agenda, tasks, timetable, collections, documents, settings, assistant, profile

    var tab: Int {
        switch self {
        case .today, .profile: 0
        case .circulars: 1
        case .mail: 2
        case .assistant: 4
        default: 3
        }
    }

    var content: (title: String, symbol: String, text: String) {
        switch self {
        case .today:
            ("La tua giornata", "house.fill", "Tocca questa scheda per aggiungere le lezioni e vedere quanto manca alla fine. Sotto trovi attività e scadenze. Con i cursori in alto puoi riordinare i riquadri.")
        case .circulars:
            ("Circolari", "doc.text.fill", "Cerca per numero o titolo e apri una circolare. Con Sintesi leggi i punti chiave, con Messaggio prepari una bozza per la classe. Tocca gli allegati per salvarli o usa ••• per creare attività e raccolte.")
        case .mail:
            ("Gmail", "envelope.fill", "Collega la posta con Accedi con Google. Dal menu della casella puoi aggiungere o cambiare account. Cerca tra le email, filtra quelle da leggere o tocca la matita per scrivere.")
        case .school:
            ("Scuola", "books.vertical.fill", "Qui trovi gli strumenti per lo studio e per la classe. Vediamoli uno alla volta.")
        case .agenda:
            ("Agenda", "calendar", "Collega Calendario o Promemoria di Apple, scegli quali calendari mostrare e tocca + per aggiungere un evento o un promemoria.")
        case .tasks:
            ("Attività", "checklist", "Con Nuova attività aggiungi un compito o una verifica. Puoi filtrare per giorno e segnare un compito come completato anche da Oggi.")
        case .timetable:
            ("Orario", "clock.fill", "Scegli Aggiungi lezione, indica materia, giorno e orari. Ritrovi le lezioni della settimana in Oggi, e, se lo scegli, nel widget e con Siri.")
        case .collections:
            ("Raccolte di classe", "person.2.fill", "Crea una raccolta per quote, autorizzazioni o entrambe. Registra i totali oppure aggiungi le sigle dei partecipanti per sapere chi ha già pagato o consegnato il modulo.")
        case .documents:
            ("Documenti", "folder.fill", "Qui ritrovi gli allegati salvati. Tocca Importa per aggiungere un file, poi aprilo per assegnare una categoria, esportarlo o riassumerne il testo.")
        case .settings:
            ("Impostazioni", "gearshape.fill", "Scegli il tema e configura gli avvisi per scadenze, posta e circolari. In Privacy e assistente gestisci chat, ricerca web e blocco dell’app. Da Archivio ed esportazione puoi salvare una copia dei dati.")
        case .assistant:
            ("Assistente IA", "bubble.left.and.bubble.right.fill", "Scrivi «Ricordami domani alle 8 di portare il modulo» e conferma la proposta. Con + alleghi file o abiliti i dati scolastici. Scarica Qwen per le risposte libere e le sintesi. In Cronologia ritrovi le chat.")
        case .profile:
            ("Il tuo profilo", "person.crop.circle.fill", "Tocca la foto o le iniziali per cambiare nome, cognome, classe e foto. Puoi correggere l’email, rivedere la guida o eliminare profilo e dati.")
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

// Use the native tab button when UIKit exposes its bounds. On compacted or
// top-mounted bars the navigation title remains a measured target instead.
struct TourSectionTitle: ViewModifier {
    @Environment(\.tourStep) private var current
    let step: TourStep

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(current == nil ? .automatic : .inline)
            .toolbar {
                if current == step {
                    ToolbarItem(placement: .principal) {
                        Text(step.content.title).font(.headline).padding(.horizontal, 8)
                            .padding(.vertical, 6).tourTarget(step)
                    }
                }
            }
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
            guard let bar = findBar(window), let count = bar.items?.count, count == 5 else {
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

struct AppTutorial: View {
    let step: TourStep
    let targets: TourTargets
    @EnvironmentObject private var session: AccountSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tabFrames: [Int: CGRect] = [:]
    @State private var failed = false
    @AccessibilityFocusState private var readingTitle: Bool

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let nativeTab = [.circulars, .mail, .school].contains(step) ? tabFrames[step.tab] : nil
            let target = nativeTab ?? targets.frames[step] ?? .zero
            let local = target.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            let hole = local.insetBy(dx: -5, dy: -5)
            let above = hole.midY > bounds.height / 2
            let room = above ? hole.minY : bounds.height - hole.maxY
            let radius: CGFloat = step == .profile || nativeTab != nil ? hole.height / 2 : 22
            ZStack {
                Color.black.opacity(0.62).ignoresSafeArea()
                    .overlay {
                        if !target.isEmpty {
                            RoundedRectangle(cornerRadius: radius)
                                .frame(width: hole.width, height: hole.height)
                                .position(hole.centerPoint).blendMode(.destinationOut)
                        }
                    }
                    .compositingGroup()
                if !target.isEmpty {
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(.white, lineWidth: 2)
                        .shadow(color: .cyan, radius: 5)
                        .shadow(color: .indigo, radius: 12)
                        .frame(width: hole.width, height: hole.height)
                        .position(hole.centerPoint)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("In evidenza")
                        .accessibilityIdentifier("spotlight.\(step.rawValue)")
                }
                tip
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: min(bounds.height, max(155, room - 30)),
                           alignment: above ? .bottom : .top)
                    .frame(maxHeight: .infinity, alignment: above ? .top : .bottom)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: step)
            .background {
                TabButtonProbe { frames in
                    if tabFrames != frames { tabFrames = frames }
                }
            }
        }
        .accessibilityAddTraits(.isModal)
        .alert("Impossibile salvare i progressi", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Controlla lo spazio disponibile e riprova.") }
    }

    private var tip: some View {
        let content = step.content
        let last = step == .profile
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: content.symbol).foregroundStyle(.indigo).accessibilityHidden(true)
                Text(content.title).font(.system(.title3, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($readingTitle)
                    .accessibilityIdentifier("tourTitle")
                Spacer(minLength: 4)
                Text("\(step.rawValue + 1)/\(TourStep.allCases.count)").font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(step.rawValue + 1), total: Double(TourStep.allCases.count))
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                Text(content.text).fixedSize(horizontal: false, vertical: true)
                ScrollView { Text(content.text) }.id(step)
            }
            .font(.subheadline).lineSpacing(3)
            HStack {
                if step != .today {
                    Button { move(step.rawValue - 1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("Indietro")
                }
                Spacer()
                Button { move(step.rawValue + 1) } label: {
                    Text(last ? "Inizia" : "Avanti").font(.headline).padding(.horizontal, 14)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(18).tint(.indigo)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
        .onChange(of: step, initial: true) { _, _ in readingTitle = true }
    }

    private func move(_ index: Int) {
        do { try session.setTutorialStep(TourStep(rawValue: index)?.rawValue) }
        catch { failed = true }
    }
}
