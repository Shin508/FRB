import SwiftUI
import WidgetKit

private extension WidgetSection {
    var title: String {
        switch self {
        case .books: "Raccolte"
        case .circulars: "Circolari"
        case .agenda: "Agenda"
        case .tasks: "Attività"
        case .week: "Lezioni"
        }
    }

    var symbol: String {
        switch self {
        case .books: "person.2.fill"
        case .circulars: "doc.text.fill"
        case .agenda: "calendar"
        case .tasks: "checklist"
        case .week: "clock.fill"
        }
    }
}

struct SchoolCard: View {
    let entry: SchoolEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var scheme

    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var color: Bool { rendering == .fullColor && showsBackground }
    private var appearance: ColorScheme {
        guard color else { return scheme }
        switch entry.theme {
        case "Chiaro": return .light
        case "Scuro": return .dark
        default: return scheme
        }
    }

    var body: some View {
        Group {
            if family == .accessoryRectangular {
                accessory
            } else {
                VStack(spacing:0) {
                    header
                    if let second = entry.secondary {
                        combined(second)
                    } else {
                        PanelContent(panel:entry.primary, now:entry.date, compact:small, large:large)
                            .padding(.horizontal,small ? 13 : 16).padding(.vertical,small ? 9 : 10)
                    }
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .containerBackground(for:.widget) {
            LinearGradient(colors:[FRBStyle.surface,FRBStyle.canvas],startPoint:.topLeading,endPoint:.bottomTrailing)
        }
        .widgetURL(entry.secondary == nil ? entry.primary.firstLink : entry.primary.url)
        .environment(\.colorScheme,appearance)
        .environment(\.locale,Locale(identifier:"it_IT"))
        .environment(\.timeZone,WidgetData.calendar.timeZone)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var title: String {
        if entry.secondary != nil { return small ? "Classe" : "Circolari e raccolte" }
        if entry.primary.publicFeed { return small ? "Dal sito" : "Circolari dal sito" }
        if entry.primary.section == .week, let day = entry.primary.items.first?.date {
            return WidgetData.calendar.weekdaySymbols[WidgetData.calendar.component(.weekday,from:day)-1].capitalized
        }
        if small { return entry.primary.section.title }
        switch entry.primary.section {
        case .books: return "Raccolte di classe"
        case .circulars: return "Ultime circolari"
        default: return entry.primary.section.title
        }
    }

    private var header: some View {
        HStack(spacing:8) {
            if color {
                Image("FRB").resizable().scaledToFit().padding(2)
                    .frame(width:small ? 23 : 27,height:small ? 23 : 27)
                    .background(.white,in:Circle()).clipShape(Circle()).accessibilityHidden(true)
            } else {
                Image(systemName:entry.primary.section.symbol).widgetAccentable().accessibilityHidden(true)
            }
            Text(title).font(small ? .subheadline.bold() : .headline)
                .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            Spacer(minLength:0)
            if !small && color { SchoolTricolor().frame(width:38,height:3) }
        }
        .foregroundStyle(color ? Color.white : Color.primary)
        .padding(.horizontal,small ? 12 : 16).frame(height:small ? 40 : 45)
        .background {
            if color {
                FRBStyle.banner.overlay(alignment:.trailing) { SchoolArcs().frame(width:120) }.clipped()
            }
        }
    }

    @ViewBuilder private func combined(_ second: SchoolPanel) -> some View {
        if small {
            VStack(alignment:.leading,spacing:4) {
                summary(entry.primary)
                Divider()
                summary(second)
            }.padding(.horizontal,12).padding(.vertical,7)
        } else {
            let layout = large ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(alignment:.top,spacing:12))
            layout {
                PanelContent(panel:entry.primary,now:entry.date,compact:!large,large:false,paired:true)
                Divider()
                PanelContent(panel:second,now:entry.date,compact:!large,large:false,paired:true)
            }.padding(.horizontal,15).padding(.vertical,10)
        }
    }

    private func summary(_ panel: SchoolPanel) -> some View {
        Link(destination:panel.firstLink) {
            VStack(alignment:.leading,spacing:2) {
                Label(panel.section.title,systemImage:panel.section.symbol)
                    .font(.caption.bold()).foregroundStyle(FRBStyle.blue).widgetAccentable()
                Text(panel.items.first?.title ?? panel.message)
                    .font(.caption.weight(.medium)).foregroundStyle(FRBStyle.heading).privacySensitive()
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var accessory: some View {
        if let second = entry.secondary {
            VStack(alignment:.leading,spacing:3) {
                accessoryLine(entry.primary)
                accessoryLine(second)
            }.frame(maxHeight:.infinity)
        } else {
            let panel = entry.primary
            VStack(alignment:.leading,spacing:1) {
                Label(title,systemImage:panel.section.symbol).font(.caption.bold()).widgetAccentable()
                if let item = panel.items.first {
                    Text(item.title).font(.headline).privacySensitive()
                    Text(item.caption(for:panel.section,at:entry.date)).font(.caption).privacySensitive()
                } else {
                    Text(panel.message).font(.caption)
                }
            }.lineLimit(1).minimumScaleFactor(0.8).frame(maxHeight:.infinity)
        }
    }

    private func accessoryLine(_ panel: SchoolPanel) -> some View {
        Link(destination:panel.firstLink) {
            HStack(spacing:4) {
                Image(systemName:panel.section.symbol).widgetAccentable().accessibilityLabel(panel.section.title)
                Text(panel.items.first?.title ?? panel.message).lineLimit(1).privacySensitive()
            }.font(.caption.bold()).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}

private struct PanelContent: View {
    let panel: SchoolPanel
    let now: Date
    let compact: Bool
    let large: Bool
    var paired = false

    private var count: Int {
        if large { return WidgetSnapshot.limit }
        if panel.section == .week { return 3 }
        return compact ? 1 : 2
    }

    var body: some View {
        VStack(alignment:.leading,spacing:paired ? 4 : 6) {
            if paired {
                Link(destination:panel.url) {
                    Label(panel.section.title,systemImage:panel.section.symbol)
                        .font(.caption.bold()).foregroundStyle(FRBStyle.blue).lineLimit(1).widgetAccentable()
                }
            }
            if panel.items.isEmpty {
                Link(destination:panel.url) {
                    Label(panel.message,systemImage:panel.url == WidgetSection.settings ? "gearshape" : panel.section.symbol)
                        .font(.subheadline.weight(.medium)).foregroundStyle(FRBStyle.blue)
                        .lineLimit(3).minimumScaleFactor(0.8)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                }
            } else {
                ForEach(Array(panel.items.prefix(count).enumerated()),id:\.offset) { index, item in
                    if index != 0 && panel.section != .week { Divider() }
                    Link(destination:item.destination(in:panel.section)) {
                        row(item)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                            .contentShape(Rectangle()).privacySensitive()
                            .accessibilityElement(children:.combine)
                    }
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private func row(_ item: WidgetItem) -> some View {
        if panel.section == .week {
            HStack(spacing:7) {
                Text(item.detail).monospacedDigit().foregroundStyle(FRBStyle.blue).widgetAccentable()
                Text(item.title).foregroundStyle(FRBStyle.heading)
            }.font(compact ? .caption.bold() : .subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
        } else {
            HStack(spacing:10) {
                if !compact && !paired {
                    Image(systemName:item.reminder ? "bell.fill" : panel.section.symbol)
                        .font(.subheadline).foregroundStyle(FRBStyle.blue).widgetAccentable()
                        .frame(width:30,height:30)
                        .background(FRBStyle.blue.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                        .accessibilityHidden(true)
                }
                VStack(alignment:.leading,spacing:compact && !paired ? 5 : 2) {
                    Text(item.title)
                        .font(compact && !paired ? .headline : .subheadline.weight(.semibold))
                        .foregroundStyle(FRBStyle.heading)
                        .lineLimit(compact ? (paired ? 2 : 3) : (large ? 2 : 1))
                    Text(item.caption(for:panel.section,at:now))
                        .font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(item.isLate(for:panel.section,at:now) ? FRBStyle.missing : FRBStyle.blue)
                        .lineLimit(compact && !paired ? 2 : 1).widgetAccentable()
                    if !paired, let total = item.total, total > 0, let done = item.completed {
                        ProgressView(value:Double(done),total:Double(total)).tint(FRBStyle.success)
                            .accessibilityHidden(true)
                    }
                }.minimumScaleFactor(0.8)
            }
        }
    }
}

private extension WidgetItem {
    func isLate(for section: WidgetSection, at now: Date) -> Bool {
        guard let date, section == .books || section == .tasks || reminder else { return false }
        let calendar = WidgetData.calendar
        return allDay ? date < calendar.startOfDay(for:now) : date <= now
    }

    func caption(for section: WidgetSection, at now: Date) -> String {
        if section == .circulars || section == .week { return detail }
        var parts: [String] = []
        if let total, total > 0, let completed { parts.append("\(completed) di \(total)") }
        if reminder { parts.append("Promemoria") }
        if let date {
            let c = WidgetData.calendar
            let days = c.dateComponents([.day],from:c.startOfDay(for:now),to:c.startOfDay(for:date)).day
            let day = days == 0 ? "Oggi" : days == 1 ? "Domani" :
                "\(c.component(.day,from:date)) \(c.shortMonthSymbols[c.component(.month,from:date)-1])"
            let time = String(format:"%02d:%02d",c.component(.hour,from:date),c.component(.minute,from:date))
            if isLate(for:section,at:now) { parts.append("In ritardo") }
            if end != nil && date <= now && !allDay { parts.append("In corso") }
            else { parts.append(allDay ? day : day + " " + time) }
        }
        if !detail.isEmpty && (section != .books || date == nil) { parts.append(detail) }
        return parts.joined(separator:" · ")
    }
}
