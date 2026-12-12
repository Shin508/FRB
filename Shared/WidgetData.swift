import Foundation
struct WeekLesson: Codable, Equatable {
    let day:Int
    let minutes:Int
    let subject:String
}
enum WidgetData {
    static var defaults: UserDefaults? {
        guard let id = Bundle.main.object(forInfoDictionaryKey:"FRBAppGroup") as? String,!id.isEmpty,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:id) != nil else { return nil }
        return UserDefaults(suiteName:id)
    }
    static func next(_ date:Date) -> (Date,[WeekLesson])? {
        guard let data = defaults?.data(forKey:"week"),let week = try? JSONDecoder().decode([WeekLesson].self,from:data) else { return nil }
        var c = Calendar(identifier:.gregorian); c.timeZone = TimeZone(identifier:"Europe/Rome")!
        for offset in 1...7 {
            let day = c.date(byAdding:.day,value:offset,to:c.startOfDay(for:date))!
            let rows = week.filter { $0.day == c.component(.weekday,from:day) }.sorted { $0.minutes < $1.minutes }
            if !rows.isEmpty { return (day,rows) }
        }
        return nil
    }
}

