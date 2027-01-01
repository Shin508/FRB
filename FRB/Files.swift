import SwiftUI
import SwiftData
import PDFKit
import QuickLook
import QuickLookThumbnailing
import PhotosUI
import CoreTransferable
import ImageIO
import CryptoKit
import UniformTypeIdentifiers

enum Documents {
    static let maxBytes = 20 * 1024 * 1024
    static let unsupportedText = FRBError("L’analisi testuale supporta PDF con testo e file di testo UTF-8.")

    static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes else {
            throw FRBError("Dimensione massima 20 MB.")
        }
        try Task.checkCancellation()
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else { throw FRBError("Dimensione massima 20 MB.") }
        return data
    }

    static func isPlainText(_ ext: String) -> Bool {
        ["txt", "md", "csv"].contains(ext.lowercased())
    }

    static func canAnalyze(_ ext: String) -> Bool {
        ext.lowercased() == "pdf" || isPlainText(ext)
    }

    static func pdfText(_ data: Data) async throws -> String {
        guard let pdf = PDFDocument(data:data), !pdf.isLocked, let text = pdf.string,
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw FRBError("PDF protetto o privo di testo selezionabile.")
        }
        return text
    }
    static func text(_ data: Data, ext: String) async throws -> String {
        if ext.lowercased() == "pdf" { return try await pdfText(data) }
        guard isPlainText(ext), let text = String(data:data,encoding:.utf8)
        else { throw unsupportedText }
        return text
    }
    @MainActor static func save(_ data:Data,name:String,ext:String,source:String,in db:ModelContext) throws -> SchoolFile {
        guard data.count <= maxBytes else { throw FRBError("Dimensione massima 20 MB.") }
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        let query = FetchDescriptor<SchoolFile>(predicate:#Predicate { $0.digest == hash })
        if let file = try db.fetch(query).first {
            if file.source.isEmpty && !source.isEmpty { file.source = source; try db.save() }
            return file
        }
        let file = SchoolFile(name:name,ext:ext,data:data,digest:hash)
        file.source = source
        db.insert(file)
        do { try db.save() }
        catch { db.delete(file); throw error }
        return file
    }

    static func temporaryCopy(_ data: Data, name: String, ext: String) async throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent("FRB-" + UUID().uuidString)
        let stem = URL(fileURLWithPath:name).deletingPathExtension().lastPathComponent
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
        let suffix = ext.filter { $0.isLetter || $0.isNumber }
        var url = folder.appendingPathComponent(stem.isEmpty || stem.utf8.count > 220 ? "Documento" : stem)
        if !suffix.isEmpty { url.appendPathExtension(suffix) }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        do {
            try data.write(to:url,options:[.atomic,.completeFileProtection])
            return url
        } catch {
            removeCopy(url)
            throw error
        }
    }

    static func removeCopy(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("FRB-"),
              folder.deletingLastPathComponent().standardizedFileURL.path == URL.temporaryDirectory.standardizedFileURL.path
        else { return }
        try? FileManager.default.removeItem(at:folder)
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

struct DocumentPhoto: Transferable {
    let data: Data
    let ext: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let data = try await Documents.read(received.file)
            return try DocumentPhoto(data: data, filename: received.file.lastPathComponent)
        }
    }

    init(data: Data, filename: String) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              let ext = type.preferredFilenameExtension, CGImageSourceGetCount(source) > 0 else {
            throw FRBError("Immagine non leggibile. Scegli un’altra foto.")
        }
        let stem = ((filename as NSString).lastPathComponent as NSString).deletingPathExtension
        let title = stem.isEmpty || UUID(uuidString: stem) != nil ? "Foto " + String(UUID().uuidString.prefix(6)) : stem
        self.data = data
        self.ext = ext
        self.name = title + "." + ext
    }
}

enum DocumentPreview {
    case image(UIImage), text(String), unavailable

    static func make(data: Data, ext: String, side: CGFloat, scale: CGFloat) async -> Self {
        guard !Task.isCancelled else { return .unavailable }
        if ext.lowercased() == "pdf" {
            guard let pdf = PDFDocument(data:data), !pdf.isLocked, pdf.pageCount > 0,
                  let page = pdf.page(at:0) else { return .unavailable }
            return .image(page.thumbnail(of:CGSize(width:side,height:side), for:.cropBox))
        }
        if Documents.isPlainText(ext) {
            let excerpt = String(decoding:data.prefix(2048), as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            return excerpt.isEmpty ? .unavailable : .text(excerpt)
        }
        guard let image = ImageThumbnail.make(from:data, maxPixels:Int(side * scale)) else { return .unavailable }
        return .image(UIImage(cgImage:image))
    }

    static func quickLook(_ url: URL, side: CGFloat, scale: CGFloat) async -> Self {
        let request = QLThumbnailGenerator.Request(fileAt:url, size:CGSize(width:side,height:side),
                                                  scale:scale, representationTypes:.thumbnail)
        guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request)
        else { return .unavailable }
        return .image(result.uiImage)
    }
}

private struct DocumentThumbnail: View {
    let file: SchoolFile
    var exported: URL?
    @Environment(\.displayScale) private var scale
    @State private var content: DocumentPreview?

    var body: some View {
        let compact = exported == nil
        let side: CGFloat = compact ? 56 : 320
        Group {
            switch content {
            case .image(let image):
                Image(uiImage:image).resizable().scaledToFit()
            case .text(let excerpt):
                Text(excerpt)
                    .font(compact ? .system(size:5) : .callout)
                    .lineLimit(compact ? 7 : 6)
                    .multilineTextAlignment(.leading)
                    .padding(compact ? 5 : 14)
            case .unavailable:
                Image(systemName:file.ext.lowercased() == "pdf" ? "doc.richtext.fill" : "doc.fill")
                    .font(compact ? .title3 : .largeTitle).foregroundStyle(FRBStyle.blue)
            case nil:
                ProgressView()
            }
        }
        .frame(maxWidth:.infinity)
        .frame(width:compact ? 50 : nil, height:compact ? 56 : 212)
        .background(FRBStyle.blue.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).stroke(FRBStyle.line, lineWidth:0.5))
        .accessibilityHidden(true)
        .task(id:file.digest) {
            guard content == nil, !Task.isCancelled else { return }
            let ext = file.ext
            let result: DocumentPreview
            if Documents.canAnalyze(ext) || UTType(filenameExtension:ext)?.conforms(to:.image) == true {
                result = await DocumentPreview.make(data:file.contents, ext:ext, side:side, scale:scale)
            } else if let exported {
                result = await DocumentPreview.quickLook(exported, side:side, scale:scale)
            } else {
                result = .unavailable
            }
            if !Task.isCancelled { content = result }
        }
        .onDisappear { content = nil }
    }
}

struct FilesView: View {
    @Environment(\.modelContext) var db
    @Query(sort:\SchoolFile.name) var files: [SchoolFile]
    @State private var pickingFile = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var imported: SchoolFile?
    @State private var recent = Set<String>()
    @State private var search = ""
    @State private var problem = ""
    @State private var loading: Task<Void,Never>?
    @State private var progress = ""

    var body: some View {
        let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let visible = query.isEmpty ? files : files.filter { ($0.name + " " + $0.category).localizedCaseInsensitiveContains(query) }
        List {
            if loading != nil {
                HStack {
                    ProgressView()
                    Text(progress)
                    Spacer()
                    Button("Interrompi") { loading?.cancel() }
                }
            }
            if !problem.isEmpty {
                Label(problem, systemImage:"exclamationmark.triangle").foregroundStyle(FRBStyle.missing)
            }
            if visible.isEmpty {
                if loading == nil && files.isEmpty {
                    ContentUnavailableView("Nessun documento",systemImage:"folder",
                        description:Text("Tocca Importa per scegliere un file o una foto, oppure salva un allegato da una circolare."))
                } else if loading == nil {
                    ContentUnavailableView("Nessun documento trovato",systemImage:"magnifyingglass",description:Text("Cerca un altro nome o scegli una categoria."))
                }
            } else if query.isEmpty && !recent.isEmpty {
                Section("Ultima importazione") { rows(files.filter { recent.contains($0.digest) }) }
                rows(files.filter { !recent.contains($0.digest) })
            } else {
                rows(visible)
            }
        }.navigationTitle("Documenti").searchable(text:$search,prompt:"Nome o categoria")
        .navigationDestination(item:$imported) { FileDetail(file:$0) }
        .toolbar {
            Menu("Importa", systemImage:"square.and.arrow.down") {
                Button("Da File", systemImage:"folder") { pickingFile = true }
                Button("Dalla galleria", systemImage:"photo.on.rectangle") { pickingPhotos = true }
            }.disabled(loading != nil).accessibilityIdentifier("documents.import")
        }
        .fileImporter(isPresented:$pickingFile,allowedContentTypes:[.pdf,.image,.plainText,.content]) { result in
            switch result {
            case .success(let url): startImport([.file(url)])
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .photosPicker(isPresented:$pickingPhotos, selection:$photos, matching:.images, preferredItemEncoding:.current)
        .onChange(of:photos) { _, selection in
            guard !selection.isEmpty else { return }
            photos = []
            startImport(selection.map(Input.photo))
        }
        .onDisappear { loading?.cancel() }
        #if DEBUG
        .task {
            guard FRBApp.testing, ProcessInfo.processInfo.arguments.contains("-FRBDocumentTest"),
                  files.isEmpty, let data = UIImage(named:"Brand")?.pngData() else { return }
            do {
                let photo = try DocumentPhoto(data:data, filename:"Appunti.png")
                _ = try Documents.save(photo.data,name:photo.name,ext:photo.ext,source:"",in:db)
            } catch { problem = error.localizedDescription }
        }
        #endif
    }

    private func rows(_ items: [SchoolFile]) -> some View {
        ForEach(items) { file in
            NavigationLink { FileDetail(file:file) } label: {
                HStack(spacing:12) {
                    DocumentThumbnail(file:file)
                    VStack(alignment:.leading,spacing:4) {
                        Text(file.name).font(.headline)
                        Text([file.category,file.ext.uppercased()].filter { !$0.isEmpty }.joined(separator:" · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical,4)
            }.accessibilityIdentifier("documents.row").disabled(loading != nil)
        }.onDelete { indices in
            for index in indices {
                recent.remove(items[index].digest)
                db.delete(items[index])
            }
        }
    }

    private enum Input {
        case file(URL), photo(PhotosPickerItem)

        func read() async throws -> (data: Data, name: String, ext: String) {
            switch self {
            case .file(let url):
                return (try await Documents.read(url), url.lastPathComponent, url.pathExtension)
            case .photo(let item):
                guard let photo = try await item.loadTransferable(type:DocumentPhoto.self) else {
                    throw FRBError("Foto non disponibile. Riprova dalla galleria.")
                }
                return (photo.data, photo.name, photo.ext)
            }
        }
    }

    private func startImport(_ inputs: [Input]) {
        guard loading == nil else { return }
        problem = ""
        search = ""
        recent.removeAll()
        let generation = CircularSync.shared.generation
        loading = Task {
            defer { loading = nil }
            var failures = 0
            for (index, input) in inputs.enumerated() {
                guard !Task.isCancelled else { return }
                progress = "Importazione \(index + 1) di \(inputs.count)…"
                do {
                    let value = try await input.read()
                    guard !Task.isCancelled, generation == CircularSync.shared.generation else { return }
                    let file = try Documents.save(value.data,name:value.name,ext:value.ext,source:"",in:db)
                    if inputs.count == 1 { imported = file }
                    else { recent.insert(file.digest) }
                } catch {
                    guard !Task.isCancelled else { return }
                    failures += 1
                    problem = inputs.count == 1 ? error.localizedDescription
                        : "Foto non importate: \(failures). \(error.localizedDescription)"
                }
            }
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
            if let exported {
                Button { preview = exported } label: {
                    VStack(spacing:12) {
                        DocumentThumbnail(file:file,exported:exported)
                        Label("Apri anteprima",systemImage:"arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(FRBStyle.blue)
                    }.padding(.vertical,4).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Apri anteprima")
                    .accessibilityIdentifier("documents.preview")
            } else if problem.isEmpty {
                ProgressView("Preparo l’anteprima…")
            }
            TextField("Nome",text:$file.name).accessibilityIdentifier("documents.name")
            TextField("Categoria",text:$file.category)
            if let u = URL(string:file.source),u.scheme == "https" { Link("Circolare associata",destination:u) }
            if let exported {
                ShareLink(item:exported) { Label("Esporta documento",systemImage:"square.and.arrow.up") }
                    .schoolAction(.secondary).accessibilityIdentifier("documents.export")
            }
            Button("Riassumi con Francesco Redi", systemImage: "sparkles") {
                problem = ""
                work = Task {
                    defer { work = nil }
                    do {
                        try SchoolAssistant.requireAccess()
                        guard Documents.canAnalyze(file.ext) else { throw Documents.unsupportedText }
                        let text = try await Documents.text(file.contents, ext:file.ext)
                        guard text.count <= 120000 else { throw FRBError("Documento troppo lungo per una sola analisi.") }
                        summary = try await SchoolAssistant.summarize(text)
                    } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }.schoolAction().disabled(busy)
            if busy { Button("Interrompi") { work?.cancel() } }
            if !summary.isEmpty { Section("Sintesi locale") { Text(summary).textSelection(.enabled) } }
            if !problem.isEmpty { Text(problem) }
        }.navigationTitle("Documento").quickLookPreview($preview).task {
            do {
                guard exported == nil else { return }
                let url = try await Documents.temporaryCopy(file.contents, name:file.name, ext:file.ext)
                guard !Task.isCancelled else { Documents.removeCopy(url); return }
                exported = url
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }.onChange(of:phase) { _,value in if value == .background { work?.cancel() } }
        .onDisappear {
            work?.cancel()
            if let exported { Documents.removeCopy(exported); self.exported = nil }
        }
    }
}

#if DEBUG
#Preview("Documenti vuoti") {
    NavigationStack { FilesView() }.modelContainer(for:SchoolFile.self, inMemory:true)
}

#Preview("Anteprima documento") {
    NavigationStack {
        FileDetail(file:SchoolFile(name:"Lezione.txt",ext:"txt",data:Data("Materiale per la prossima lezione".utf8),digest:"demo"))
    }
}
#endif

