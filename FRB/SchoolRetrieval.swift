import Foundation
import PDFKit

struct SchoolPassage: Hashable {
    let title: String
    let body: String
    var link: URL? = nil
    var priority = 0
    var online = false
    var citation: String { (online ? "Web · " : "Locale · ") + title + (link.map { "\n" + $0.absoluteString } ?? "") }
}

enum SchoolRetrieval {
    static func sections(title: String, text: String, url: URL? = nil, priority: Int = 0) -> [SchoolPassage] {
        var rest = text[...]
        var result = [SchoolPassage]()
        while !rest.isEmpty {
            let chunk = rest.prefix(1000)
            result.append(SchoolPassage(title: title, body: String(chunk), link: url, priority: priority))
            if chunk.endIndex == rest.endIndex { break }
            rest = rest.dropFirst(900)
        }
        return result
    }

    static func document(name: String, ext: String, data: Data, url: URL? = nil, priority: Int = 0) throws -> [SchoolPassage] {
        if ext.lowercased() == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked else { throw FRBError("PDF protetto o illeggibile.") }
            let pages = (0..<pdf.pageCount).flatMap { page in
                sections(title: "\(name) · pag. \(page + 1)", text: pdf.page(at: page)?.string ?? "", url: url, priority: priority)
            }
            guard !pages.isEmpty else { throw FRBError("Il PDF non contiene testo selezionabile.") }
            return pages
        }
        guard ["txt","md","csv"].contains(ext.lowercased()), let text = String(data: data, encoding: .utf8) else {
            throw FRBError("Scegli un PDF con testo o un file UTF-8.")
        }
        return sections(title: name, text: text, url: url, priority: priority)
    }

    static func importFile(_ url: URL) async throws -> [SchoolPassage] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Documents.maxBytes else {
            throw FRBError("Dimensione massima 20 MB.")
        }
        let pages = try document(name: url.lastPathComponent, ext: url.pathExtension, data: Data(contentsOf: url), priority: 12)
        guard !pages.isEmpty else { throw FRBError("Documento senza testo.") }
        return pages
    }

    static func searchDocument(name: String, ext: String, data: Data, url: URL?, priority: Int, query: String) async -> [SchoolPassage] {
        let pages = (try? document(name: name, ext: ext, data: data, url: url, priority: priority)) ?? []
        return select(pages, query: query)
    }

    static func terms(_ text: String) -> Set<String> {
        let stop: Set<String> = ["che","per","come","cosa","del","dei","con","gli","sono","una","della","alla","nel","mia","devo","dice","quali"]
        let words = text.folding(options: [.diacriticInsensitive,.caseInsensitive], locale: Locale(identifier: "it_IT"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let equivalents = ["compiti":"compito", "raccolte":"raccolta", "verifiche":"verifica", "scadenza": "scadenze", "consegnare": "consegna", "autorizzazioni": "autorizzazione",
                           "circolari": "circolare", "lezioni": "lezione", "eventi": "evento", "orari": "orario",
                           "chiusa": "chiusura", "chiusure": "chiusura", "sospese": "sospensione"]
        var result = Set(words.filter { $0.count > 1 }.map { equivalents[$0] ?? $0 }).subtracting(stop)
        if result.contains("entro") { result.insert("scadenze") }
        if result.contains("domani") && result.contains("scuola") { result.formUnion(["orario", "chiusura", "sospensione"]) }
        return result
    }

    static func select(_ candidates: [SchoolPassage], query: String) -> [SchoolPassage] {
        let keys = terms(query)
        return candidates.enumerated().compactMap { i, passage -> (Int, Int, SchoolPassage)? in
            let score = passage.priority + 4 * keys.intersection(terms(passage.title)).count
                + keys.intersection(terms(passage.body)).count
            return score > 0 ? (score, i, passage) : nil
        }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.prefix(4).map { $0.2 }
    }
}

// RSS search carries only the query explicitly reviewed in the search sheet.
final class SchoolWebSearch: NSObject, XMLParserDelegate {
    private var field = "", value = "", fields = [String:String]()
    private var inside = false
    private var results = [SchoolPassage]()
    static func find(_ query: String) async throws -> [SchoolPassage] {
        var parts = URLComponents(string: "https://www.bing.com/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "rss")]
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: parts.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FRBError("Ricerca web non disponibile.") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512_000 else { throw FRBError("Risposta web troppo grande.") }
            data.append(byte)
        }
        let reader = SchoolWebSearch()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), !reader.results.isEmpty else { throw FRBError("Nessuna fonte web leggibile. Puoi continuare offline.") }
        return Array(reader.results.sorted { $0.priority > $1.priority }.prefix(3))
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String] = [:]) {
        if name == "item" { inside = true; fields = [:] }
        if inside { field = name; value = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { value += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard inside else { return }
        if name == field { fields[name] = value.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard name == "item" else { return }
        inside = false
        guard let title = fields["title"], let snippet = fields["description"], !snippet.isEmpty,
              let url = URL(string: fields["link"] ?? ""), url.scheme == "https", let host = url.host else { return }
        let official = ["gov.it", "edu.it", "europa.eu", "istruzione.it"].contains { host == $0 || host.hasSuffix("." + $0) }
        results.append(SchoolPassage(title: title, body: String(snippet.prefix(900)), link: url, priority: official ? 2 : 1, online: true))
    }
}
