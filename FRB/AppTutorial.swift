import SwiftUI

struct AppTutorial: View {
    private struct Step {
        let section: String
        let title: String
        let symbol: String
        let tips: [(symbol: String, text: String)]

        init(_ section: String, _ title: String, _ symbol: String, _ tips: [(String, String)]) {
            self.section = section
            self.title = title
            self.symbol = symbol
            self.tips = tips
        }
    }

    private static let steps = [
        Step("Oggi", "La tua giornata", "house.fill", [
            ("clock.fill", "Tocca la scheda in alto per inserire le lezioni. Qui vedrai quella in corso e quanto manca alla fine."),
            ("checkmark.circle", "Apri Attività o Raccolte per controllare le scadenze. Tocca il cerchio accanto a un compito per completarlo."),
            ("slider.horizontal.3", "Usa i cursori in alto a destra per scegliere e riordinare i riquadri di Oggi.")
        ]),
        Step("Circolari", "Dalla scuola alla classe", "doc.text.fill", [
            ("magnifyingglass", "Cerca per numero o titolo. Apri una circolare e tocca un allegato per salvarlo in Documenti."),
            ("bubble.left.fill", "Con Sintesi leggi i punti chiave. Con Messaggio prepari una bozza da controllare e condividere con la classe."),
            ("ellipsis.circle", "Apri Altre azioni per creare un’attività o una raccolta, fare una domanda o consultare l’originale.")
        ]),
        Step("Gmail", "La posta della scuola", "envelope.fill", [
            ("person.crop.circle", "Tocca Accedi con Google per collegare la posta. Dal menu della casella puoi aggiungere, cambiare o scollegare account."),
            ("line.3.horizontal.decrease.circle", "Usa Da leggere per filtrare la posta o cerca tra i messaggi già caricati."),
            ("square.and.pencil", "Tocca la matita per scrivere un’email. Se hai più caselle, controlla il mittente nel campo Da.")
        ]),
        Step("Scuola", "Organizza la settimana", "books.vertical.fill", [
            ("clock", "In Orario scegli Aggiungi lezione e indica giorno, materia e orari. Ritrovi le lezioni anche nel widget e con Siri."),
            ("checklist", "In Attività tocca Nuova attività per segnare un compito o una verifica. Disattiva Mostra tutte le attività per scegliere un giorno."),
            ("calendar", "In Agenda collega Calendario o Promemoria di Apple. Scegli la sezione e tocca + per aggiungere una voce.")
        ]),
        Step("Scuola", "Raccolte e documenti", "folder.fill", [
            ("person.2.fill", "Apri Raccolte di classe e tocca Nuova raccolta. Scegli se seguire quote, autorizzazioni o entrambe."),
            ("eurosign.circle", "Registra i totali oppure aggiungi le sigle dei partecipanti e aggiorna chi ha pagato o consegnato il modulo."),
            ("square.and.arrow.down", "In Documenti tocca Importa per aggiungere un file. Aprilo per assegnare una categoria, esportarlo o riassumerne il testo.")
        ]),
        Step("IA", "Chiedi a Francesco Redi", "bubble.left.and.bubble.right.fill", [
            ("text.bubble", "Prova a scrivere «Ricordami domani alle 8 di portare il modulo». Controlla la proposta e salvala anche senza scaricare il modello."),
            ("arrow.down.circle", "Per le risposte libere e le sintesi, scarica Qwen dalla scheda IA. Usa le opzioni del messaggio per allegare un PDF o un testo."),
            ("clock.arrow.circlepath", "Apri Cronologia per riprendere una chat. Attiva Consulta i dati scolastici per fare domande sul tuo archivio.")
        ]),
        Step("Scuola · Impostazioni", "Preferenze e privacy", "gearshape.fill", [
            ("bell.fill", "In Notifiche imposta l’anticipo degli avvisi per le scadenze e configura le notifiche per circolari e Gmail."),
            ("hand.raised.fill", "In Privacy e assistente scegli quanto conservare le chat, abilita la ricerca web su conferma o attiva il blocco dell’app."),
            ("externaldrive.fill", "Cambia tema da Aspetto. In Archivio ed esportazione puoi salvare una copia dei dati in File o cancellare l’archivio.")
        ]),
        Step("Profilo", "Il tuo spazio personale", "person.crop.circle.fill", [
            ("person.crop.circle", "Tocca la foto o le iniziali in alto a sinistra su Oggi per aprire il profilo e rivedere questa guida."),
            ("camera.fill", "Modifica nome, cognome, classe o foto e tocca Salva modifiche. L’email rimane quella della registrazione."),
            ("rectangle.portrait.and.arrow.right", "Esci dall’account per creare un nuovo profilo. L’archivio e le caselle Gmail restano disponibili sul dispositivo.")
        ])
    ]

    let firstName: String
    let save: (Int?) throws -> Void
    @State private var index: Int
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var readingTitle: Bool

    init(firstName: String, start: Int, save: @escaping (Int?) throws -> Void) {
        self.firstName = firstName
        self.save = save
        _index = State(initialValue: Self.steps.indices.contains(start) ? start : 0)
    }

    var body: some View {
        let step = Self.steps[index]
        let last = index == Self.steps.count - 1
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Text(step.section).font(.headline)
                    Spacer()
                    Text("\(index + 1) di \(Self.steps.count)").monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: Double(index + 1), total: Double(Self.steps.count))
            }.padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image(systemName: step.symbol)
                        .font(.system(size: 38, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 82, height: 82)
                        .background(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 24))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        if index == 0 { Text("Ciao, \(firstName)!").font(.title3.bold()).foregroundStyle(.indigo) }
                        Text(step.title).font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .accessibilityAddTraits(.isHeader).accessibilityFocused($readingTitle)
                    }
                    VStack(spacing: 16) {
                        ForEach(step.tips.indices, id: \.self) { i in
                            let tip = step.tips[i]
                            if i > 0 { Divider() }
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: tip.symbol).foregroundStyle(.indigo)
                                    .frame(width: 26).accessibilityHidden(true)
                                Text(tip.text).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.padding(18).modifier(HomeSurface())
                }.padding(20)
            }
            .id(index)
            HStack(spacing: 16) {
                if index > 0 {
                    Button { move(to: index - 1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("Indietro")
                }
                Button { move(to: last ? nil : index + 1) } label: {
                    Text(last ? "Inizia" : "Avanti").font(.headline).frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }.padding(20)
        }
        .frame(maxWidth: 580).frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground)).tint(.indigo)
        .alert("Impossibile salvare i progressi", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Controlla lo spazio disponibile e riprova.") }
    }

    private func move(to next: Int?) {
        do {
            try save(next)
            if let next {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { index = next }
                readingTitle = true
            }
        } catch { failed = true }
    }
}
