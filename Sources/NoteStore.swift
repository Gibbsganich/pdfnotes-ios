import Foundation
import Observation
import PDFKit
import PencilKit
import UIKit

/// Angaben zu einer Notiz (gespeichert als Info.json im Ordner der Notiz).
struct NoteInfo: Codable, Identifiable, Hashable {
    var Id: String          // Ordnername, z. B. Notiz_2026-12-05_14-30-12
    var Title: String       // Name der Vorlage, z. B. „Telefonnotiz“
    var Created: Date
    var Modified: Date
    var SentByMail: Date?
    var Uploaded: Date?
    var CaseFile: String?   // Akte, z. B. „10000/26 BMW“
    var Favorite: Bool?     // optional, damit ältere Info.json-Dateien lesbar bleiben

    var IsFavorite: Bool { Favorite ?? false }

    var id: String { Id }

    /// Titel mit Akte, z. B. „Telefonnotiz 10000/26 BMW“
    var DisplayTitle: String {
        guard let CaseFile, !CaseFile.isEmpty else { return Title }
        return "\(Title) \(CaseFile)"
    }

    /// Dateiname für Versand und Upload, z. B. 2026-12-05-203705 Telefonnotiz 10000-26 BMW.pdf
    var ExportFileName: String {
        "\(Formatting.FileStamp(Created)) \(Formatting.SafeFileName(DisplayTitle)).pdf"
    }
}

/// Dateinamen innerhalb eines Notiz-Ordners.
enum NoteFiles {
    static let PdfName = "Document.pdf"
    static let InfoName = "Info.json"

    static func DrawingName(_ PageIndex: Int) -> String {
        "Page-\(PageIndex).drawing"
    }
}

/// Verwaltet alle Notizen und Vorlagen im Dokumente-Ordner der App.
///
/// Aufbau:
///   Documents/Notes/<Id>/Document.pdf      Kopie der Vorlage (unverändert)
///   Documents/Notes/<Id>/Page-0.drawing    Handschrift je Seite (bleibt bearbeitbar)
///   Documents/Notes/<Id>/Info.json         Titel, Datum, Versandstatus
///   Documents/Templates/*.pdf              hinterlegte Vorlagen
@MainActor
@Observable
final class NoteStore {
    private(set) var Notes: [NoteInfo] = []
    private(set) var Templates: [URL] = []

    static let A4Size = CGSize(width: 595.2, height: 841.8)

    static var NotesFolder: URL {
        let Url = URL.documentsDirectory.appending(path: "Notes", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: Url, withIntermediateDirectories: true)
        return Url
    }

    static var TemplatesFolder: URL {
        let Url = URL.documentsDirectory.appending(path: "Templates", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: Url, withIntermediateDirectories: true)
        return Url
    }

    static func Folder(for Id: String) -> URL {
        NotesFolder.appending(path: Id, directoryHint: .isDirectory)
    }

    init() {
        Reload()
    }

    // MARK: - Notizen

    func Reload() {
        let Folders = (try? FileManager.default.contentsOfDirectory(at: NoteStore.NotesFolder, includingPropertiesForKeys: nil)) ?? []
        Notes = Folders.compactMap { Folder in
            guard let Bytes = try? Data(contentsOf: Folder.appending(path: NoteFiles.InfoName)) else { return nil }
            return try? NoteStore.MakeDecoder().decode(NoteInfo.self, from: Bytes)
        }
        SortNotes()
        ReloadTemplates()
    }

    func Note(withId Id: String) -> NoteInfo? {
        Notes.first { $0.Id == Id }
    }

    /// Legt eine neue Notiz als Kopie der Vorlage an (ohne Vorlage: leeres A4-Blatt).
    func CreateNote(Template: URL?, Title CustomTitle: String? = nil) throws -> NoteInfo {
        let Now = Date()
        let BaseId = "Notiz_" + Formatting.Stamp(Now)
        var Id = BaseId
        var Counter = 1
        while FileManager.default.fileExists(atPath: NoteStore.Folder(for: Id).path) {
            Counter += 1
            Id = "\(BaseId)_\(Counter)"
        }

        let Folder = NoteStore.Folder(for: Id)
        try FileManager.default.createDirectory(at: Folder, withIntermediateDirectories: true)
        let PdfUrl = Folder.appending(path: NoteFiles.PdfName)
        do {
            if let Template {
                try FileManager.default.copyItem(at: Template, to: PdfUrl)
            } else {
                try NoteStore.BlankPdfData(Size: NoteStore.A4Size).write(to: PdfUrl)
            }
        } catch {
            try? FileManager.default.removeItem(at: Folder)
            throw AppError.Message("Die Notiz konnte nicht angelegt werden: \(error.localizedDescription)")
        }

        let Title = CustomTitle ?? Template?.deletingPathExtension().lastPathComponent ?? "Notiz"
        let Info = NoteInfo(Id: Id, Title: Title, Created: Now, Modified: Now)
        Update(Info)
        return Info
    }

    /// Legt ein aus einer anderen App geteiltes PDF als neue Notiz an.
    /// Der Dateiname (ohne .pdf) wird zum Titel.
    func ImportNote(from Source: URL) throws -> NoteInfo {
        let Accessing = Source.startAccessingSecurityScopedResource()
        defer {
            if Accessing { Source.stopAccessingSecurityScopedResource() }
            // Kopie, die iOS beim Teilen im Ordner „Inbox“ ablegt, wieder entfernen
            if Source.pathComponents.contains("Inbox") {
                try? FileManager.default.removeItem(at: Source)
            }
        }

        guard let Pdf = PDFDocument(url: Source), Pdf.pageCount > 0 else {
            throw AppError.Message("Die Datei „\(Source.lastPathComponent)“ ist kein lesbares PDF-Dokument.")
        }
        if Pdf.isLocked {
            throw AppError.Message("Das PDF „\(Source.lastPathComponent)“ ist kennwortgeschützt und kann nicht übernommen werden.")
        }
        let Title = Source.deletingPathExtension().lastPathComponent
        return try CreateNote(Template: Source, Title: Title.isEmpty ? "Dokument" : Title)
    }

    /// Legt aus einem geteilten Bild eine neue Notiz an (A4, Hoch- oder Querformat je nach Bild).
    func ImportImage(from Source: URL) throws -> NoteInfo {
        let Accessing = Source.startAccessingSecurityScopedResource()
        defer {
            if Accessing { Source.stopAccessingSecurityScopedResource() }
            if Source.pathComponents.contains("Inbox") {
                try? FileManager.default.removeItem(at: Source)
            }
        }
        guard let Bytes = try? Data(contentsOf: Source), let Image = UIImage(data: Bytes) else {
            throw AppError.Message("Die Datei „\(Source.lastPathComponent)“ ist kein lesbares Bild.")
        }
        let Title = Source.deletingPathExtension().lastPathComponent
        return try CreateNote(Image: Image, Title: Title.isEmpty ? "Bild" : Title)
    }

    /// Erstellt aus einem Bild ein A4-PDF und legt es als neue Notiz an.
    func CreateNote(Image: UIImage, Title: String) throws -> NoteInfo {
        let TempUrl = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: TempUrl) }
        try NoteStore.ImagePdfData(Image).write(to: TempUrl)
        return try CreateNote(Template: TempUrl, Title: Title)
    }

    /// PDF mit einer A4-Seite, in die das Bild mit kleinem Rand eingepasst ist.
    /// Querformatige Bilder ergeben eine Seite im Querformat.
    static func ImagePdfData(_ Image: UIImage) -> Data {
        let Landscape = Image.size.width > Image.size.height
        let PageSize = Landscape ? CGSize(width: A4Size.height, height: A4Size.width) : A4Size
        let PageRect = CGRect(origin: .zero, size: PageSize)
        let Area = PageRect.insetBy(dx: 18, dy: 18)

        let Scale = min(Area.width / max(Image.size.width, 1), Area.height / max(Image.size.height, 1))
        let DrawSize = CGSize(width: Image.size.width * Scale, height: Image.size.height * Scale)
        let DrawRect = CGRect(x: Area.midX - DrawSize.width / 2, y: Area.midY - DrawSize.height / 2,
                              width: DrawSize.width, height: DrawSize.height)

        // Auf etwa 200 dpi verkleinern, damit das PDF nicht unnötig groß wird
        let Prepared = PrepareImage(Image, MaxPixels: CGSize(width: DrawSize.width * 200 / 72,
                                                              height: DrawSize.height * 200 / 72))
        let Renderer = UIGraphicsPDFRenderer(bounds: PageRect)
        return Renderer.pdfData { Context in
            Context.beginPage()
            Prepared.draw(in: DrawRect)
        }
    }

    /// Verkleinert das Bild bei Bedarf, richtet es aufrecht aus und speichert es als JPEG.
    private static func PrepareImage(_ Image: UIImage, MaxPixels: CGSize) -> UIImage {
        let PixelSize = CGSize(width: Image.size.width * Image.scale, height: Image.size.height * Image.scale)
        let Factor = min(1, MaxPixels.width / max(PixelSize.width, 1), MaxPixels.height / max(PixelSize.height, 1))
        let TargetSize = CGSize(width: max(1, (PixelSize.width * Factor).rounded()),
                                height: max(1, (PixelSize.height * Factor).rounded()))
        let Format = UIGraphicsImageRendererFormat()
        Format.scale = 1
        Format.opaque = true
        let Rendered = UIGraphicsImageRenderer(size: TargetSize, format: Format).image { Context in
            UIColor.white.setFill()
            Context.fill(CGRect(origin: .zero, size: TargetSize))
            Image.draw(in: CGRect(origin: .zero, size: TargetSize))
        }
        if let Jpeg = Rendered.jpegData(compressionQuality: 0.8), let Compressed = UIImage(data: Jpeg) {
            return Compressed
        }
        return Rendered
    }

    /// Speichert die Angaben zur Notiz und aktualisiert die Liste.
    func Update(_ Info: NoteInfo) {
        let Folder = NoteStore.Folder(for: Info.Id)
        // Gelöschte Notizen nicht versehentlich wieder anlegen
        guard FileManager.default.fileExists(atPath: Folder.path) else { return }
        if let Bytes = try? NoteStore.MakeEncoder().encode(Info) {
            try? Bytes.write(to: Folder.appending(path: NoteFiles.InfoName), options: .atomic)
        }
        if let Index = Notes.firstIndex(where: { $0.Id == Info.Id }) {
            Notes[Index] = Info
        } else {
            Notes.append(Info)
        }
        SortNotes()
    }

    func Delete(_ Info: NoteInfo) {
        try? FileManager.default.removeItem(at: NoteStore.Folder(for: Info.Id))
        Notes.removeAll { $0.Id == Info.Id }
    }

    private func SortNotes() {
        Notes.sort { $0.Modified > $1.Modified }
    }

    // MARK: - Vorlagen

    func ReloadTemplates() {
        let Files = (try? FileManager.default.contentsOfDirectory(at: NoteStore.TemplatesFolder, includingPropertiesForKeys: nil)) ?? []
        Templates = Files
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Übernimmt eine PDF-Datei (z. B. aus der Dateien-App) als Vorlage.
    func ImportTemplate(from Source: URL) throws {
        let Accessing = Source.startAccessingSecurityScopedResource()
        defer { if Accessing { Source.stopAccessingSecurityScopedResource() } }

        guard let Pdf = PDFDocument(url: Source), Pdf.pageCount > 0 else {
            throw AppError.Message("Die Datei ist kein lesbares PDF-Dokument.")
        }
        if Pdf.isLocked {
            throw AppError.Message("Das PDF ist kennwortgeschützt und kann nicht als Vorlage verwendet werden.")
        }
        let Name = Formatting.SafeFileName(Source.deletingPathExtension().lastPathComponent) + ".pdf"
        let Target = NoteStore.TemplatesFolder.appending(path: Name)
        try? FileManager.default.removeItem(at: Target)
        try FileManager.default.copyItem(at: Source, to: Target)
        ReloadTemplates()
    }

    func DeleteTemplate(_ Url: URL) {
        try? FileManager.default.removeItem(at: Url)
        ReloadTemplates()
    }

    // MARK: - Hilfsfunktionen

    /// Erzeugt ein PDF mit einer leeren Seite.
    static func BlankPdfData(Size: CGSize) -> Data {
        let Renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Size))
        return Renderer.pdfData { Context in
            Context.beginPage()
        }
    }

    static func MakeEncoder() -> JSONEncoder {
        let Encoder = JSONEncoder()
        Encoder.dateEncodingStrategy = .iso8601
        Encoder.outputFormatting = .prettyPrinted
        return Encoder
    }

    static func MakeDecoder() -> JSONDecoder {
        let Decoder = JSONDecoder()
        Decoder.dateDecodingStrategy = .iso8601
        return Decoder
    }
}

/// Eine geöffnete Notiz: PDF-Vorlage plus Handschrift je Seite.
/// Jede Änderung wird nach kurzer Verzögerung automatisch gespeichert.
@MainActor
@Observable
final class NoteDocument {
    private(set) var Info: NoteInfo
    @ObservationIgnored let Pdf: PDFDocument
    @ObservationIgnored let Folder: URL

    /// Handschrift je Seite, in PDF-Koordinaten (Punkte, Ursprung oben links).
    @ObservationIgnored private(set) var Drawings: [Int: PKDrawing] = [:]

    /// Wird nach jedem Speichern aufgerufen (aktualisiert die Liste).
    @ObservationIgnored var OnSaved: ((NoteInfo) -> Void)?

    /// Seite, zu der nach dem Neuaufbau der Anzeige gesprungen werden soll.
    @ObservationIgnored var ScrollTarget: Int?

    @ObservationIgnored private var DirtyPages: Set<Int> = []
    @ObservationIgnored private var SaveTask: Task<Void, Never>?
    @ObservationIgnored private var Closed = false

    private var PdfUrl: URL { Folder.appending(path: NoteFiles.PdfName) }

    init(Info: NoteInfo) throws {
        let NoteFolder = NoteStore.Folder(for: Info.Id)
        self.Info = Info
        Folder = NoteFolder

        // Über Data laden, damit die Datei später gefahrlos überschrieben werden kann
        guard let Bytes = try? Data(contentsOf: NoteFolder.appending(path: NoteFiles.PdfName)),
              let Document = PDFDocument(data: Bytes) else {
            throw AppError.Message("Die Notiz „\(Info.Title)“ konnte nicht geöffnet werden.")
        }
        Pdf = Document

        var Loaded: [Int: PKDrawing] = [:]
        for Index in 0..<Document.pageCount {
            let Url = NoteFolder.appending(path: NoteFiles.DrawingName(Index))
            if let Bytes = try? Data(contentsOf: Url), let Drawing = try? PKDrawing(data: Bytes) {
                Loaded[Index] = Drawing
            }
        }
        Drawings = Loaded
    }

    /// Angezeigte Seitengröße (sichtbarer Bereich, Drehung berücksichtigt – wichtig für geteilte Scans).
    func PageSize(_ Index: Int) -> CGSize {
        guard let Page = Pdf.page(at: Index) else { return NoteStore.A4Size }
        let Size = Page.bounds(for: .cropBox).size
        return Page.rotation % 180 == 0 ? Size : CGSize(width: Size.height, height: Size.width)
    }

    /// Wird vom Editor nach jedem Strich aufgerufen.
    func DrawingChanged(Page Index: Int, Drawing: PKDrawing) {
        guard !Closed else { return }
        Drawings[Index] = Drawing
        DirtyPages.insert(Index)
        SaveTask?.cancel()
        SaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.SaveNow()
        }
    }

    /// Schreibt alle ungespeicherten Änderungen sofort.
    func SaveNow() {
        SaveTask?.cancel()
        SaveTask = nil
        guard !Closed, !DirtyPages.isEmpty else { return }
        for Index in DirtyPages {
            let Url = Folder.appending(path: NoteFiles.DrawingName(Index))
            if let Drawing = Drawings[Index] {
                try? Drawing.dataRepresentation().write(to: Url, options: .atomic)
            }
        }
        DirtyPages.removeAll()
        Info.Modified = Date()
        OnSaved?(Info)
    }

    /// Beendet die Bearbeitung ohne weiteres Speichern (z. B. nach dem Löschen).
    func Discard() {
        SaveTask?.cancel()
        Closed = true
    }

    /// Speichert Textmarkierungen (stehen als Anmerkungen im PDF der Notiz).
    func AnnotationsChanged() {
        guard !Closed else { return }
        if Pdf.write(to: PdfUrl) {
            Info.Modified = Date()
            OnSaved?(Info)
        }
    }

    /// Hängt eine leere Seite in der Größe der letzten Seite an.
    func AddPage() throws {
        SaveNow()
        let Size = PageSize(Pdf.pageCount - 1)
        guard let Blank = PDFDocument(data: NoteStore.BlankPdfData(Size: Size)), let Page = Blank.page(at: 0) else {
            throw AppError.Message("Die Seite konnte nicht angelegt werden.")
        }
        Pdf.insert(Page, at: Pdf.pageCount)
        guard Pdf.write(to: PdfUrl) else {
            throw AppError.Message("Die Notiz konnte nicht gespeichert werden.")
        }
        ScrollTarget = Pdf.pageCount - 1
        Info.Modified = Date()
        OnSaved?(Info)
    }

    func SetCaseFile(_ Value: String?) {
        Info.CaseFile = Value
        Info.Modified = Date()
        OnSaved?(Info)
    }

    func ToggleFavorite() {
        Info.Favorite = !Info.IsFavorite
        OnSaved?(Info)
    }

    func MarkSent() {
        Info.SentByMail = Date()
        OnSaved?(Info)
    }

    func MarkUploaded() {
        Info.Uploaded = Date()
        OnSaved?(Info)
    }

    /// Erzeugt ein PDF, in dem die Handschrift fest auf die Seiten gezeichnet ist.
    func FlattenedPdfData() -> Data {
        SaveNow()
        let Renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: NoteStore.A4Size))
        return Renderer.pdfData { Context in
            for Index in 0..<Pdf.pageCount {
                guard let Page = Pdf.page(at: Index) else { continue }
                let PageRect = CGRect(origin: .zero, size: PageSize(Index))
                Context.beginPage(withBounds: PageRect, pageInfo: [:])
                let Cg = Context.cgContext

                // PDF-Seite (Ursprung unten links) in den UIKit-Kontext (Ursprung oben links) zeichnen
                Cg.saveGState()
                Cg.translateBy(x: 0, y: PageRect.height)
                Cg.scaleBy(x: 1, y: -1)
                Page.draw(with: .cropBox, to: Cg)
                Cg.restoreGState()

                // Handschrift darüber legen; immer im hellen Modus, damit schwarze Tinte schwarz bleibt
                if let Drawing = Drawings[Index], !Drawing.strokes.isEmpty {
                    var Image = UIImage()
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        Image = Drawing.image(from: PageRect, scale: 3)
                    }
                    Image.draw(in: PageRect)
                }
            }
        }
    }
}
