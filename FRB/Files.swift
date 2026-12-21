import SwiftUI
import SwiftData
import PDFKit
import QuickLook
import CryptoKit
import UniformTypeIdentifiers

enum Documents {
    static let maxBytes = 20 * 1024 * 1024
    static func pdfText(_ data: Data) async throws -> String {
        guard let pdf = PDFDocument(data:data), !pdf.isLocked, let text = pdf.string,
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw FRBError("PDF protetto o privo di testo selezionabile.")
        }
        return text
    }
    static func text(_ file: SchoolFile) throws -> String {
        if file.ext.lowercased() == "pdf", let pdf = PDFDocument(data:file.contents) {
            guard !pdf.isLocked, let text = pdf.string, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            else { throw FRBError("PDF protetto o privo di testo selezionabile.") }
            return text
        }
        guard ["txt","md","csv"].contains(file.ext.lowercased()), let text = String(data:file.contents,encoding:.utf8)
        else { throw FRBError("L’analisi testuale supporta PDF con testo e file di testo UTF-8.") }
        return text
    }
    @MainActor static func save(_ data:Data,name:String,ext:String,source:String,in db:ModelContext) throws -> SchoolFile {
        guard data.count <= maxBytes else { throw FRBError("Dimensione massima 20 MB.") }
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        let query = FetchDescriptor<SchoolFile>(predicate:#Predicate { $0.digest == hash })
        if let file = try db.fetch(query).first {
            if file.source.isEmpty { file.source = source; try db.save() }
            return file
        }
        let file = SchoolFile(name:name,ext:ext,data:data,digest:hash)
        file.source = source; db.insert(file); try db.save()
        return file
    }
    static func download(_ url:URL) async throws -> Data {
        guard url.scheme == "https" else { throw FRBError("È richiesto un indirizzo HTTPS.") }
        let (bytes,response) = try await HTTP.session.bytes(from:url)
        guard let r = response as? HTTPURLResponse, (200..<300).contains(r.statusCode),
              r.expectedContentLength <= maxBytes else { throw FRBError("Download non disponibile o file troppo grande.") }
        var result = Data()
        for try await byte in bytes {
            guard result.count < maxBytes else { throw FRBError("Il file supera 20 MB.") }
            result.append(byte)
        }
        return result
    }
}

struct FilesView: View {
    @Environment(\.modelContext) var db
    @Query(sort:\SchoolFile.name) var files: [SchoolFile]
    @State var importing = false
    @State var search = ""
    @State var problem = ""
    var body: some View {
        let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let visible = query.isEmpty ? files : files.filter { ($0.name + " " + $0.category).localizedCaseInsensitiveContains(query) }
        List {
            if files.isEmpty {
                ContentUnavailableView("Nessun documento",systemImage:"folder",description:Text("Tocca Importa o salva un allegato da una circolare."))
            } else if visible.isEmpty {
                ContentUnavailableView("Nessun documento trovato",systemImage:"magnifyingglass",description:Text("Prova con un altro nome o una categoria."))
            }
            ForEach(visible) { file in
                NavigationLink { FileDetail(file:file) } label: {
                    HStack(spacing:12) {
                        Image(systemName:file.ext.lowercased() == "pdf" ? "doc.richtext.fill" : "doc.fill")
                            .font(.title3).foregroundStyle(FRBStyle.blue).frame(width:38,height:44)
                            .background(FRBStyle.blue.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                            .accessibilityHidden(true)
                        VStack(alignment:.leading,spacing:4) {
                            Text(file.name).font(.headline)
                            Text([file.category,file.ext.uppercased()].filter { !$0.isEmpty }.joined(separator:" · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical,4)
                }
            }.onDelete { for i in $0 { db.delete(visible[i]) } }
            if !problem.isEmpty { Text(problem) }
        }.navigationTitle("Documenti").searchable(text:$search,prompt:"Nome o categoria")
        .toolbar { Button("Importa",systemImage:"square.and.arrow.down") { importing = true } }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.pdf,.image,.plainText,.content]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size <= Documents.maxBytes
                else { throw FRBError("Dimensione massima 20 MB.") }
                _ = try Documents.save(Data(contentsOf:url),name:url.lastPathComponent,ext:url.pathExtension,source:"",in:db)
            } catch { problem = error.localizedDescription }
        }
    }
}

struct FileDetail: View {
    @Bindable var file: SchoolFile
    @State var exported: URL?
    @State var preview: URL?
    @State var problem = ""
    @State var summary = ""
    @Environment(\.scenePhase) private var phase
    @State private var work: Task<Void,Never>?
    private var busy:Bool { work != nil }
    var body: some View {
        Form {
            TextField("Nome",text:$file.name)
            TextField("Categoria",text:$file.category)
            if let u = URL(string:file.source),u.scheme == "https" { Link("Circolare associata",destination:u) }
            if let exported {
                Button("Apri anteprima") { preview = exported }
                ShareLink(item:exported) { Label("Esporta documento",systemImage:"square.and.arrow.up") }
            }
            NavigationLink("Modello IA") { LocalModelSettings() }
            Button("Riassumi con Francesco Redi") {
                problem = ""
                work = Task {
                    defer { work = nil }
                    do {
                        let text: String
                        if file.ext.lowercased() == "pdf" { text = try await Documents.pdfText(file.contents) }
                        else { text = try Documents.text(file) }
                        guard text.count <= 120000 else { throw FRBError("Documento troppo lungo per una sola analisi.") }
                        summary = try await FRBAI.summarize(text, instructions: "Riassumi il documento " + file.name)
                    } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }.disabled(busy)
            if busy { Button("Interrompi") { work?.cancel() } }
            if !summary.isEmpty { Section("Sintesi AI") { Text(summary).textSelection(.enabled) } }
            if !problem.isEmpty { Text(problem) }
        }.navigationTitle("Documento").quickLookPreview($preview).task {
            do {
                let ext = file.ext.filter { $0.isLetter || $0.isNumber }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let safe = URL(fileURLWithPath:file.name).deletingPathExtension().lastPathComponent.filter { $0.isLetter || $0.isNumber || $0 == " " }
                let url = folder.appendingPathComponent(safe.isEmpty ? "Documento":safe).appendingPathExtension(ext)
                try file.contents.write(to:url,options:[.atomic,.completeFileProtection])
                exported = url
            } catch { problem = error.localizedDescription }
        }.onChange(of:phase) { _,value in if value == .background { work?.cancel() } }
        .onDisappear { work?.cancel(); if let exported { try? FileManager.default.removeItem(at:exported.deletingLastPathComponent()) } }
    }
}

