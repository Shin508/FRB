import SwiftUI
import WidgetKit

struct SchoolPanel {
    let section: WidgetSection
    let items: [WidgetItem]
    let message: String
    let url: URL

    init(_ section: WidgetSection, snapshot: WidgetSnapshot, at date: Date) {
        self.section = section
        guard let rows = snapshot.items(for:section, at:date) else {
            items = []
            message = "Tocca per attivare"
            url = WidgetSection.settings
            return
        }
        items = rows
        url = section.url
        switch section {
        case .books: message = "Nessuna raccolta aperta"
        case .circulars: message = snapshot.filtered ? "Nessun avviso per il profilo" : "Aggiorna le circolari"
        case .tasks: message = "Nessuna attività da finire"
        case .week: message = "Aggiungi le tue lezioni"
        case .agenda: message = snapshot.agendaConnected ? "Nessun impegno" : "Collega la tua agenda"
        }
    }

    var firstLink: URL { items.first?.destination(in:section) ?? url }
}

struct SchoolEntry: TimelineEntry {
    let date: Date
    let theme: String
    let primary: SchoolPanel
    let secondary: SchoolPanel?
}

private struct SchoolProvider: TimelineProvider {
    let section: WidgetSection
    let combined: Bool

    private func entry(_ data: WidgetSnapshot, at date: Date) -> SchoolEntry {
        SchoolEntry(date:date, theme:data.theme, primary:SchoolPanel(section,snapshot:data,at:date),
                    secondary:combined ? SchoolPanel(.books,snapshot:data,at:date) : nil)
    }

    func placeholder(in context: Context) -> SchoolEntry { sample() }

    func getSnapshot(in context: Context, completion: @escaping (SchoolEntry) -> Void) {
        completion(context.isPreview ? sample() : entry(WidgetData.read() ?? WidgetSnapshot(),at:.now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SchoolEntry>) -> Void) {
        let data = WidgetData.read() ?? WidgetSnapshot()
        let dates = data.timelineDates(from:.now, for:combined ? .books : section)
        completion(Timeline(entries:dates.map { entry(data,at:$0) },policy:.atEnd))
    }

    // Le anteprime della galleria usano solo esempi, anche se la condivisione è attiva.
    private func sample() -> SchoolEntry {
        let now = Date.now
        let calendar = WidgetData.calendar
        let tomorrow = calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:now))!
        let day = calendar.component(.weekday,from:tomorrow)
        let morning = tomorrow.addingTimeInterval(9*3600)
        var data = WidgetSnapshot()
        data.week = ["Italiano","Matematica","Inglese","Scienze","Storia"].enumerated().map {
            WeekLesson(day:day,minutes:480 + 60 * $0.offset,subject:$0.element)
        }
        data.books = [
            WidgetItem(title:"Visita al museo",date:morning,detail:"Autorizzazioni",completed:16,total:22),
            WidgetItem(title:"Laboratorio di teatro",detail:"Quote",completed:8,total:22)
        ]
        data.circulars = [
            WidgetItem(title:"42 – Assemblea di istituto",detail:"12 novembre"),
            WidgetItem(title:"41 – Incontri scuola e famiglia",detail:"10 novembre"),
            WidgetItem(title:"40 – Laboratori pomeridiani",detail:"8 novembre")
        ]
        data.tasks = [
            WidgetItem(title:"Equazioni di secondo grado",date:morning,detail:"Matematica"),
            WidgetItem(title:"Relazione di laboratorio",date:morning.addingTimeInterval(7200),detail:"Scienze")
        ]
        data.agenda = [
            WidgetItem(title:"Corso di inglese",date:morning,end:morning.addingTimeInterval(3600)),
            WidgetItem(title:"Portare il quaderno",date:morning.addingTimeInterval(5400),reminder:true)
        ]
        return entry(data,at:now)
    }
}

@MainActor private func configuration(_ section: WidgetSection, kind: String, name: LocalizedStringKey,
                           description: LocalizedStringKey, combined: Bool = false) -> some WidgetConfiguration {
    StaticConfiguration(kind:kind,provider:SchoolProvider(section:section,combined:combined)) {
        SchoolCard(entry:$0)
    }
    .configurationDisplayName(name)
    .description(description)
    .supportedFamilies([.systemSmall,.systemMedium,.systemLarge,.accessoryRectangular])
    .contentMarginsDisabled()
}

private struct CollectionsWidget: Widget {
    var body: some WidgetConfiguration {
        configuration(.books,kind:"FRBCollections",name:"Raccolte di classe",description:"Controlla consegne e scadenze delle raccolte aperte.")
    }
}

private struct CircularsWidget: Widget {
    var body: some WidgetConfiguration {
        configuration(.circulars,kind:"FRBCirculars",name:"Ultime circolari",description:"Leggi gli ultimi avvisi della scuola o quelli per il tuo profilo.")
    }
}

private struct ClassWidget: Widget {
    var body: some WidgetConfiguration {
        configuration(.circulars,kind:"FRBClass",name:"Circolari e raccolte",description:"Tieni insieme gli avvisi e le raccolte della classe.",combined:true)
    }
}

private struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        configuration(.agenda,kind:"FRBAgenda",name:"Agenda",description:"Guarda i prossimi appuntamenti e i promemoria da completare.")
    }
}

private struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        configuration(.tasks,kind:"FRBTasks",name:"Attività",description:"Segui i compiti e le verifiche in ordine di scadenza.")
    }
}

private struct LessonsWidget: Widget {
    var body: some WidgetConfiguration {
        // Mantiene le installazioni del widget originale.
        configuration(.week,kind:"StefyWeek",name:"Prossime lezioni",description:"L’orario del prossimo giorno di scuola.")
    }
}

private struct DayWidgets: WidgetBundle {
    var body: some Widget {
        AgendaWidget()
        TasksWidget()
        LessonsWidget()
    }
}

@main struct FRBWidgets: WidgetBundle {
    var body: some Widget {
        CollectionsWidget()
        CircularsWidget()
        ClassWidget()
        DayWidgets().body
    }
}
