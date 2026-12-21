import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import CoreText
import CoreTransferable

// The renderer and the share sheet only receive the fields selected for export.
struct CollectionReport: Hashable, Sendable {
    struct Entry: Hashable, Sendable {
        let name: String
        let states: [DeliveryStatus]
        var outstanding: Bool { states.contains(where:\.outstanding) }
    }
    let title: String
    let scope: String
    let summary: [String]
    let columns: [Requirement]
    let entries: [Entry]

    @MainActor init(book:CollectionBook, includePeople:Bool = false) {
        title = book.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Raccolta di classe" : book.title
        let items = book.kind.requirements
        columns = items
        scope = book.kind.rawValue + " · " + (book.closed ? "Chiusa" : book.isFinished ? "Completata" : "In corso")
        var lines = [String]()
        if let due = book.due {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier:"it_IT")
            formatter.timeZone = SchoolTime.calendar.timeZone
            formatter.dateFormat = "d MMMM yyyy 'alle' HH:mm"
            lines.append("Scadenza · " + formatter.string(from:due))
        }
        if book.tracksPayment {
            lines.append("Quota individuale · " + collectionMoney(book.cents))
            lines.append("Totale raccolto · " + collectionMoney(book.collected))
            if book.unassignedCents > 0 { lines.append("Di cui senza nome · " + collectionMoney(book.unassignedCents)) }
        }
        if book.tracksForm {
            lines.append("Autorizzazioni ricevute · \(book.receivedForms)")
            if book.unassignedForms > 0 { lines.append("Di cui senza nome · \(book.unassignedForms)") }
        }
        if !book.people.isEmpty {
            lines.append("Partecipanti senza pendenze · \(book.finishedCount) su \(book.people.count)")
            for item in items {
                let pending = book.people.lazy.filter { item.status(of:$0).outstanding }.count
                lines.append((item == .payment ? "Quote in sospeso" : "Autorizzazioni in sospeso") + " · \(pending)")
            }
        }
        summary = lines
        entries = includePeople ? book.orderedPeople.map { person in
            Entry(name:person.alias,states:items.map { $0.status(of:person) })
        } : []
    }

    var message: String {
        var lines = ["Raccolta di classe · \(title)", scope, ""]
        lines += summary
        if !entries.isEmpty {
            lines += ["", "Dettaglio partecipanti"]
            for entry in entries {
                let details = zip(columns,entry.states).map { item, state in
                    item.rawValue + " " + (state == .exempt ? "non richiesta" : state.label(for:item).lowercased())
                }
                lines.append("• " + entry.name + " — " + details.joined(separator:" · "))
            }
        }
        return lines.joined(separator:"\n")
    }

    func pdf() -> Data {
        let bounds = CGRect(x:0,y:0,width:595,height:842)
        let navy = UIColor(red:0.01,green:0.19,blue:0.38,alpha:1)
        let blue = UIColor(red:0,green:0.34,blue:0.69,alpha:1)
        let ink = UIColor(red:0.10,green:0.18,blue:0.26,alpha:1)
        let muted = UIColor(red:0.28,green:0.36,blue:0.44,alpha:1)
        let light = UIColor(red:0.94,green:0.97,blue:1,alpha:1)
        let red = UIColor(red:0.68,green:0.05,blue:0.12,alpha:1)
        let green = UIColor(red:0,green:0.38,blue:0.25,alpha:1)
        let body = UIFont.systemFont(ofSize:11,weight:.medium)
        let bold = UIFont.systemFont(ofSize:11,weight:.semibold)
        let heading = UIFont.systemFont(ofSize:22,weight:.bold)
        let small = UIFont.systemFont(ofSize:10,weight:.semibold)
        let columnX: [CGFloat] = columns.count == 2 ? [265,402] : [365]
        let end: CGFloat = 777
        return UIGraphicsPDFRenderer(bounds:bounds).pdfData { context in
            var page = 0
            var y: CGFloat = 0
            func box(_ rect:CGRect,_ color:UIColor) {
                color.setFill()
                context.cgContext.fill(rect)
            }
            func text(_ string:String,_ x:CGFloat,_ top:CGFloat,_ font:UIFont,_ color:UIColor) {
                (string as NSString).draw(at:CGPoint(x:x,y:top),withAttributes:[.font:font,.foregroundColor:color])
            }
            func startPage() {
                page += 1
                context.beginPage()
                box(CGRect(x:0,y:0,width:595,height:62),navy)
                box(CGRect(x:0,y:62,width:595,height:4),blue)
                text("FRB    /    FRANCESCO REDI",38,24,bold,.white)
                text("RACCOLTE DI CLASSE",433,24,small,.white)
                box(CGRect(x:38,y:792,width:519,height:1),light)
                text(entries.isEmpty ? "Riepilogo dei totali" : "Uso riservato · Include i nominativi",38,804,small,muted)
                text("Pagina \(page)",485,804,small,muted)
                y = 90
            }
            func tableHeader() {
                box(CGRect(x:38,y:y,width:519,height:30),navy)
                text("Partecipante",48,y+8,bold,.white)
                for (i,column) in columns.enumerated() {
                    text(column.rawValue,columnX[i],y+8,bold,.white)
                }
                y += 30
            }

            startPage()
            for line in Self.lines(title,width:515,font:heading) {
                if y + 30 > end { startPage() }
                text(line,38,y,heading,navy)
                y += 29
            }
            if y + 48 + CGFloat(summary.count) * 25 > end { startPage() }
            text(scope,38,y+5,bold,blue)
            y += 34
            box(CGRect(x:38,y:y,width:519,height:CGFloat(summary.count) * 25 + 14),light)
            box(CGRect(x:38,y:y,width:3,height:CGFloat(summary.count) * 25 + 14),blue)
            y += 12
            for line in summary {
                text(line,53,y,bold,ink)
                y += 25
            }
            guard !entries.isEmpty else { return }
            y += 24
            if y + 70 > end { startPage() }
            tableHeader()
            for (index,entry) in entries.enumerated() {
                let lines = Self.lines(entry.name,width:columnX[0] - 62,font:bold)
                var offset = 0
                while offset < lines.count {
                    let rest = lines.count - offset
                    let height = CGFloat(rest) * 16 + 14
                    // Keep a normal row intact. Very long aliases continue on the next page.
                    if y + 30 > end || (y + height > end && height <= end - 120) {
                        startPage()
                        tableHeader()
                    }
                    let n = min(rest,max(1,Int((end - y - 14) / 16)))
                    let rowHeight = CGFloat(n) * 16 + 14
                    if index.isMultiple(of:2) { box(CGRect(x:38,y:y,width:519,height:rowHeight),light) }
                    for line in 0..<n {
                        text(lines[offset+line],48,y+7+CGFloat(line)*16,bold,entry.outstanding ? red : ink)
                    }
                    for (i,state) in entry.states.enumerated() {
                        let color = state.outstanding ? red : state == .received ? green : muted
                        text(state.label(for:columns[i]),columnX[i],y+7,body,color)
                    }
                    offset += n
                    y += rowHeight
                }
            }
        }
    }

    private static func lines(_ string:String,width:CGFloat,font:UIFont) -> [String] {
        let source = NSAttributedString(string:string,attributes:[.font:font])
        let typesetter = CTTypesetterCreateWithAttributedString(source as CFAttributedString)
        var lines = [String]()
        var offset = 0
        while offset < source.length {
            let count = max(1,CTTypesetterSuggestLineBreak(typesetter,offset,Double(width)))
            lines.append(source.attributedSubstring(from:NSRange(location:offset,length:count)).string)
            offset += count
        }
        return lines.isEmpty ? ["—"] : lines
    }
}

struct CollectionExport: View {
    private enum Format: String, CaseIterable {
        case message = "Messaggio", pdf = "PDF"
    }
    let book: CollectionBook
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var format = Format.message
    @State private var includePeople = false
    @State private var copied = false

    var body: some View {
        let report = CollectionReport(book:book,includePeople:includePeople)
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text("Formato del resoconto").font(.headline).foregroundStyle(FRBStyle.heading)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:12)) : AnyLayout(HStackLayout(spacing:12))
                layout {
                    ForEach(Format.allCases,id:\.self) { option in
                        formatChoice(option)
                    }
                }
                if !book.people.isEmpty {
                    VStack(alignment:.leading,spacing:8) {
                        Toggle("Includi partecipanti e stati",isOn:$includePeople)
                            .accessibilityIdentifier("reportPeople")
                        Label(includePeople ? "Condividi solo con persone autorizzate. Le note restano private." :
                                "Solo i totali. Nomi, sigle e note restano privati.",systemImage:"lock")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding(16).modifier(HomeSurface())
                }
                if format == .message {
                    let message = report.message
                    ShareLink(item:message) {
                        Label("Condividi messaggio",systemImage:"square.and.arrow.up").modifier(PrimaryAction())
                    }.buttonStyle(SchoolPressStyle())
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:message]],
                                                     options:[.localOnly:true,.expirationDate:Date.now.addingTimeInterval(300)])
                        copied = true
                    } label: {
                        Label(copied ? "Copiato per 5 minuti" : "Copia messaggio",systemImage:copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }
                    Text("Anteprima").font(.headline).foregroundStyle(FRBStyle.heading)
                    Text(verbatim:message).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(18).modifier(HomeSurface())
                        .accessibilityIdentifier("messagePreview")
                } else {
                    PDFOutput(report:report).id(report)
                }
            }.padding(18).frame(maxWidth:720).frame(maxWidth:.infinity)
        }.background(FRBStyle.canvas).navigationTitle("Esporta resoconto")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of:report) { _,_ in copied = false }
        .onChange(of:format) { _,_ in copied = false }
        .toolbar { Button("Fine") { dismiss() } }
    }

    private func formatChoice(_ option:Format) -> some View {
        let selected = format == option
        return Button {
            format = option
        } label: {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Image(systemName:option == .message ? "text.bubble" : "doc.richtext").font(.title2)
                    Spacer()
                    Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                }
                Text(option.rawValue).font(.headline)
            }.foregroundStyle(selected ? FRBStyle.blue : FRBStyle.heading)
                .padding(14).modifier(HomeSurface())
                .overlay { RoundedRectangle(cornerRadius:12).strokeBorder(selected ? FRBStyle.blue : Color.clear,lineWidth:2) }
        }.buttonStyle(SchoolPressStyle()).accessibilityLabel(option.rawValue)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ReportPDF: FileDocument, Transferable {
    let data: Data
    static var readableContentTypes: [UTType] { [.pdf] }
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw FRBError("PDF non disponibile.") }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:data)
    }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:.pdf) { (file:ReportPDF) in file.data }
            .suggestedFileName("Raccolta-FRB.pdf")
    }
}

private struct PDFOutput: View {
    let report: CollectionReport
    @State private var document: ReportPDF?
    @State private var saving = false
    @State private var feedback = ""

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if let document {
                ShareLink(item:document,preview:SharePreview("Raccolta di classe",image:Image(systemName:"doc.richtext"))) {
                    Label("Condividi PDF",systemImage:"square.and.arrow.up").modifier(PrimaryAction())
                }.buttonStyle(SchoolPressStyle())
                Button { saving = true } label: {
                    Label("Salva PDF in File",systemImage:"folder").frame(maxWidth:.infinity,minHeight:44)
                }
                .fileExporter(isPresented:$saving,document:document,contentType:.pdf,defaultFilename:"Raccolta-FRB") { result in
                    switch result {
                    case .success: feedback = "PDF salvato."
                    case .failure(let error): feedback = error.localizedDescription
                    }
                }
                NavigationLink {
                    ReportPreview(data:document.data).navigationTitle("Anteprima PDF")
                } label: {
                    Label("Apri anteprima PDF",systemImage:"doc.text.magnifyingglass")
                        .frame(maxWidth:.infinity,minHeight:44)
                }
            } else if feedback.isEmpty {
                ProgressView("Preparo il PDF…").frame(maxWidth:.infinity)
            }
            if !feedback.isEmpty { Text(feedback).font(.subheadline) }
        }.task {
            guard document == nil else { return }
            let snapshot = report
            let data = await Task.detached(priority:.userInitiated) { snapshot.pdf() }.value
            guard !Task.isCancelled else { return }
            guard let pdf = PDFDocument(data:data), pdf.pageCount > 0 else {
                feedback = "Non riesco a preparare il PDF. Riprova o scegli Messaggio."
                return
            }
            document = ReportPDF(data:data)
        }
    }
}

private struct ReportPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context:Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data:data)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }
    func updateUIView(_ uiView:PDFView,context:Context) {}
}
