import WidgetKit
import SwiftUI

struct DayEntry: TimelineEntry {
    var date:Date
    var next:Date?
    var lessons:[WeekLesson]
}
struct Provider: TimelineProvider {
    func placeholder(in context:Context) -> DayEntry { DayEntry(date:.now,next:nil,lessons:[]) }
    func entry() -> DayEntry {
        let next = WidgetData.next(.now)
        return DayEntry(date:.now,next:next?.0,lessons:next?.1 ?? [])
    }
    func getSnapshot(in context:Context,completion:@escaping (DayEntry)->Void) { completion(entry()) }
    func getTimeline(in context:Context,completion:@escaping (Timeline<DayEntry>)->Void) {
        var c = Calendar(identifier:.gregorian); c.timeZone = TimeZone(identifier:"Europe/Rome")!
        let midnight = c.date(byAdding:.day,value:1,to:c.startOfDay(for:.now))!
        completion(Timeline(entries:[entry()],policy:.after(midnight)))
    }
}
struct DayCard: View {
    let entry:DayEntry
    @Environment(\.widgetFamily) var family
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            if family != .accessoryRectangular { Label("Francesco Redi",systemImage:"book.closed").font(.caption.bold()).foregroundStyle(.indigo) }
            if let day = entry.next {
                Text(day,format:.dateTime.weekday(.wide)).font(.headline)
                ForEach(Array(entry.lessons.prefix(family == .accessoryRectangular ? 1:3).enumerated()),id:\.offset) { _,l in
                    Text(String(format:"%02d:%02d",l.minutes/60,l.minutes%60) + "  " + l.subject).lineLimit(1).font(.caption)
                }
            } else { Text("Configura l’orario in Francesco Redi").font(.caption) }
        }.frame(maxWidth:.infinity,alignment:.leading).containerBackground(.background,for:.widget)
        .widgetURL(URL(string:"stefy://scuola")).environment(\.locale,Locale(identifier:"it_IT"))
    }
}
@main struct FRBWeek: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"StefyWeek",provider:Provider()) { DayCard(entry:$0) }
            .configurationDisplayName("Prossime lezioni").description("L’orario del prossimo giorno di scuola.")
            .supportedFamilies([.systemSmall,.systemMedium,.accessoryRectangular])
    }
}

