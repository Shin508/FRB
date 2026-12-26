import Foundation

// Credentials never follow redirects to a different origin.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum HTTP {
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw Status(code: (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
    struct Status: LocalizedError {
        let code: Int
        var errorDescription: String? { "Il servizio ha risposto con il codice HTTP \(code)." }
    }
}

// Public feed is sufficient for discovery on a phone without a paired monitor.
final class SchoolRSS: NSObject, XMLParserDelegate {
    struct Item {
        let url: URL
        let title: String
        let published: String
        let description: String
    }
    var items: [Item] = []
    private var fields: [String:String]?
    private var element = ""
    private let formatter:DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier:"en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"; return f
    }()
    private let day:DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier:"en_US_POSIX")
        value.timeZone = WidgetData.calendar.timeZone
        value.dateFormat = "yyyy-MM-dd"
        return value
    }()
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String] = [:]) {
        if elementName == "item" { fields = [:] }
        element = elementName
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) { fields?[element,default:""] += string }
    func parser(_ parser:XMLParser,foundCDATA data:Data) { fields?[element,default:""] += String(decoding:data,as:UTF8.self) }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?) {
        element = ""
        guard elementName == "item",let f = fields else { return }
        fields = nil
        guard let u = URL(string:(f["link"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)),
              Self.isArticle(u),let title = f["title"]?.trimmingCharacters(in:.whitespacesAndNewlines), !title.isEmpty,
              let date = formatter.date(from:(f["pubDate"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)) else { return }
        let desc = (f["description"] ?? "").replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
        items.append(Item(url:u,title:title,published:day.string(from:date),description:desc))
    }
    static func isArticle(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "www.isfrancescoredi.edu.it" && url.port == nil &&
            url.user == nil && url.password == nil && url.path.hasPrefix("/circolare/") &&
            url.path.split(separator:"/").count == 2 && url.query == nil && url.fragment == nil
    }
    static func latest() async throws -> [Item] {
        let req = URLRequest(url:URL(string:"https://www.isfrancescoredi.edu.it/circolare/feed/")!,timeoutInterval:12)
        let data = try await HTTP.send(req)
        guard data.count <= 4_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        let reader = SchoolRSS(), parser = XMLParser(data:data)
        parser.delegate = reader
        guard parser.parse(),!reader.items.isEmpty else { throw URLError(.cannotParseResponse) }
        return reader.items
    }
}
