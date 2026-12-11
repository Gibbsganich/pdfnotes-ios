import MessageUI
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppSettings.self) private var Prefs
    @Environment(NoteStore.self) private var Store
    @Environment(\.scenePhase) private var ScenePhase
    @Environment(\.openURL) private var OpenUrl

    @State private var Current: NoteDocument?
    @State private var EditorVersion = 0
    @State private var ShowSettings = false
    @State private var ShowCaseFiles = false
    @State private var IsHighlighting = false
    @State private var HighlightHint: String?
    @State private var ShowPhotoPicker = false
    @State private var PhotoItem: PhotosPickerItem?
    @State private var ShowRecognizedText = false
    @State private var DragStartWidth: Double?
    @State private var Mail: MailPayload?
    @State private var Share: ShareFile?
    @State private var IsUploading = false
    @State private var MessageTitle = ""
    @State private var MessageText: String?

    private static let LastNoteKey = "LastNoteId"

    var body: some View {
        VStack(spacing: 0) {
            TopBar
            Divider()
            HStack(spacing: 0) {
                if Prefs.ShowNoteSidebar {
                    NoteSidebarView(
                        CurrentId: Current?.Info.Id,
                        OnOpen: { Info in Open(Info) },
                        OnDelete: { Info in DeleteNote(Info) }
                    )
                    .frame(width: CGFloat(Prefs.SidebarWidth))
                    SplitHandle
                }
                if let Current {
                    NoteEditorView(Document: Current, FingerDrawing: Prefs.FingerDrawing,
                                   HighlightMode: IsHighlighting,
                                   OnHighlightFeedback: { Hint in ShowHighlightHint(Hint) })
                        .id("\(Current.Info.Id)-\(EditorVersion)")
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .top) {
                            if IsHighlighting { HighlightBanner }
                        }
                } else {
                    EmptyState
                }
            }
        }
        .sheet(isPresented: $ShowRecognizedText) {
            if let Current {
                RecognizedTextView(Document: Current)
            }
        }
        .sheet(isPresented: $ShowCaseFiles) {
            CaseFileView(Prefs: Prefs, Selected: Current?.Info.CaseFile) { Name in
                Current?.SetCaseFile(Name)
            }
        }
        .sheet(isPresented: $ShowSettings) {
            SettingsView(Prefs: Prefs)
        }
        .sheet(item: $Mail) { Payload in
            MailComposeView(Payload: Payload) { Result in
                Mail = nil
                if Result == .sent {
                    Current?.MarkSent()
                    CloseNote()
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $Share) { File in
            ActivityView(Items: [File.Url])
                .presentationDetents([.medium, .large])
        }
        .alert(MessageTitle, isPresented: Binding(get: { MessageText != nil }, set: { if !$0 { MessageText = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(MessageText ?? "")
        }
        .onAppear(perform: OpenLastNote)
        .onOpenURL { Url in ImportSharedFile(Url) }
        .photosPicker(isPresented: $ShowPhotoPicker, selection: $PhotoItem, matching: .images)
        .onChange(of: PhotoItem) { _, Item in
            guard let Item else { return }
            PhotoItem = nil
            ImportPhoto(Item)
        }
        .onChange(of: ScenePhase) { _, Phase in
            if Phase != .active { Current?.SaveNow() }
        }
    }

    // MARK: - Oberfläche

    private var TopBar: some View {
        HStack(spacing: 6) {
            BarButton(Title: "Notizen", Symbol: Prefs.ShowNoteSidebar ? "sidebar.left" : "list.bullet",
                      IsActive: Prefs.ShowNoteSidebar,
                      Action: { withAnimation(.easeInOut(duration: 0.2)) { Prefs.ShowNoteSidebar.toggle() } })
            NewNoteButton
            BarButton(Title: "Akte", Symbol: "folder", Action: { ShowCaseFiles = true })
                .disabled(Current == nil)

            Spacer(minLength: 12)
            VStack(spacing: 1) {
                Text(Current?.Info.DisplayTitle ?? "Keine Notiz")
                    .font(.headline)
                if let Info = Current?.Info {
                    Text(Formatting.Display(Info.Created))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 12)

            Group {
                BarButton(Title: Current?.Info.IsFavorite == true ? "Favorit entfernen" : "Als Favorit markieren", ShowTitle: false,
                          Symbol: Current?.Info.IsFavorite == true ? "star.fill" : "star",
                          Tint: Current?.Info.IsFavorite == true ? .yellow : nil,
                          Action: { Current?.ToggleFavorite() })
                BarButton(Title: "Seite", ShowTitle: false, Symbol: "doc.badge.plus", Action: AddPage)
                EditMenu
                BarButton(Title: "E-Mail", ShowTitle: false, Symbol: "envelope", Action: SendEmail)
                if IsUploading {
                    ProgressView()
                        .frame(width: 44)
                } else {
                    BarButton(Title: "Nextcloud", ShowTitle: false, Symbol: "icloud.and.arrow.up", Action: UploadToNextcloud)
                }
                BarButton(Title: "Teilen", ShowTitle: false, Symbol: "square.and.arrow.up", Action: ShareNote)
            }
            .disabled(Current == nil)

            BarButton(Title: "Einstellungen", ShowTitle: false, Symbol: "gearshape", Action: { ShowSettings = true })
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// Menü mit Bearbeitungsfunktionen (links neben dem E-Mail-Symbol).
    private var EditMenu: some View {
        PopoverMenuButton(Items: [
            .Entry("Stifte anzeigen", Symbol: "pencil.tip.crop.circle") {
                NotificationCenter.default.post(name: .ShowToolPicker, object: nil)
            },
            .Entry(IsHighlighting ? "Markieren beenden" : "Text markieren", Symbol: "highlighter") {
                IsHighlighting.toggle()
                HighlightHint = nil
            },
            .Entry("Text erkennen", Symbol: "text.viewfinder") {
                ShowRecognizedText = true
            }
        ]) {
            Image(systemName: IsHighlighting ? "highlighter" : "pencil.circle")
                .font(.title3)
                .frame(minWidth: 28)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(IsHighlighting ? Color.yellow.opacity(0.35) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Bearbeiten")
        .help("Bearbeiten")
    }

    private var NewNoteButton: some View {
        var Items: [PopoverMenuItem] = Store.Templates.map { Url in
            .Entry(Url.deletingPathExtension().lastPathComponent, Symbol: "doc.text") { NewNote(Template: Url) }
        }
        if !Items.isEmpty { Items.append(.Divider) }
        Items.append(.Entry("Leeres Blatt", Symbol: "doc") { NewNote(Template: nil) })
        Items.append(.Entry("Foto aus der Mediathek …", Symbol: "photo") { ShowPhotoPicker = true })
        return PopoverMenuButton(Items: Items) {
            Label("Neu", systemImage: "plus")
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
    }

    /// Trennlinie zwischen Notizliste und PDF; mit dem Finger seitlich ziehen, um die Breite zu ändern.
    private var SplitHandle: some View {
        ZStack {
            Rectangle()
                .fill(Color(white: 0.87))
                .frame(width: 1)
            Capsule()
                .fill(Color(white: 0.83))
                .frame(width: 5, height: 40)
        }
        .frame(width: 12)
        .frame(maxHeight: .infinity)
        .background(NoteSidebarView.Background)
        .contentShape(Rectangle())
        .ignoresSafeArea(edges: .bottom)
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { Value in
                    let Start = DragStartWidth ?? Prefs.SidebarWidth
                    if DragStartWidth == nil { DragStartWidth = Start }
                    Prefs.SidebarWidth = min(max(Start + Value.translation.width, 160), 600)
                }
                .onEnded { _ in DragStartWidth = nil }
        )
        .accessibilityLabel("Breite der Notizliste ändern")
    }

    /// Hinweisleiste im Markiermodus.
    private var HighlightBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "highlighter")
                .foregroundStyle(.orange)
            Text(HighlightHint ?? "Markieren: mit dem Pencil über den Text streichen. Tippen auf eine Markierung entfernt sie.")
                .font(.callout)
                .foregroundStyle(.black)
            Spacer(minLength: 8)
            Button("Fertig") {
                IsHighlighting = false
                HighlightHint = nil
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(red: 1, green: 0.96, blue: 0.75), in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func ShowHighlightHint(_ Hint: String?) {
        HighlightHint = Hint
        guard let Hint else { return }
        // Hinweis nach einigen Sekunden wieder ausblenden
        Task {
            try? await Task.sleep(for: .seconds(5))
            if HighlightHint == Hint { HighlightHint = nil }
        }
    }

    /// Standard-Vorlage aus den Einstellungen (nil = leeres Blatt oder Vorlage nicht mehr vorhanden).
    private var DefaultTemplate: URL? {
        Store.Templates.first { $0.lastPathComponent == Prefs.DefaultTemplateName }
    }

    private var EmptyState: some View {
        ContentUnavailableView {
            Label("Keine Notiz geöffnet", systemImage: "doc.richtext")
        } description: {
            Text("Lege eine neue Notiz an oder öffne eine gespeicherte aus der Notizliste.")
        } actions: {
            Button("Neue Notiz") { NewNote(Template: DefaultTemplate) }
                .buttonStyle(.borderedProminent)
            if !Prefs.ShowNoteSidebar {
                Button("Notizliste anzeigen") { Prefs.ShowNoteSidebar = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Text("Version \(AppInfo.Version)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 12)
        }
        .background(Color(.systemGray6))
    }

    // MARK: - Notizen öffnen, anlegen, löschen

    private func OpenLastNote() {
        guard Current == nil,
              let Id = UserDefaults.standard.string(forKey: ContentView.LastNoteKey),
              let Info = Store.Note(withId: Id) else { return }
        Open(Info)
    }

    private func Open(_ Info: NoteInfo) {
        if Current?.Info.Id == Info.Id { return }
        Current?.SaveNow()
        IsHighlighting = false
        HighlightHint = nil
        do {
            let Document = try NoteDocument(Info: Info)
            Document.OnSaved = { Updated in Store.Update(Updated) }
            Current = Document
            UserDefaults.standard.set(Info.Id, forKey: ContentView.LastNoteKey)
        } catch {
            ShowMessage("Fehler", error.localizedDescription)
        }
    }

    private func NewNote(Template: URL?) {
        do {
            let Info = try Store.CreateNote(Template: Template)
            Open(Info)
        } catch {
            ShowMessage("Fehler", error.localizedDescription)
        }
    }

    /// PDF oder Bild, das über „Teilen“ aus einer anderen App kommt: als neue Notiz anlegen und öffnen.
    private func ImportSharedFile(_ Url: URL) {
        guard Url.isFileURL else { return }
        let Kind = UTType(filenameExtension: Url.pathExtension.lowercased())
        do {
            let Info: NoteInfo
            if let Kind, Kind.conforms(to: .image) {
                Info = try Store.ImportImage(from: Url)
            } else {
                Info = try Store.ImportNote(from: Url)
            }
            Open(Info)
        } catch {
            ShowMessage("Datei nicht übernommen", error.localizedDescription)
        }
    }

    /// Foto aus der Mediathek als A4-Notiz anlegen.
    private func ImportPhoto(_ Item: PhotosPickerItem) {
        Task {
            do {
                guard let Bytes = try await Item.loadTransferable(type: Data.self),
                      let Image = UIImage(data: Bytes) else {
                    throw AppError.Message("Das Foto konnte nicht geladen werden.")
                }
                let Info = try Store.CreateNote(Image: Image, Title: "Foto")
                Open(Info)
            } catch {
                ShowMessage("Foto nicht übernommen", error.localizedDescription)
            }
        }
    }

    private func DeleteNote(_ Info: NoteInfo) {
        if Current?.Info.Id == Info.Id {
            Current?.Discard()
            Current = nil
            UserDefaults.standard.removeObject(forKey: ContentView.LastNoteKey)
        }
        Store.Delete(Info)
    }

    /// Schließt die Notiz und zeigt die Startseite.
    private func CloseNote() {
        IsHighlighting = false
        Current?.SaveNow()
        Current = nil
        UserDefaults.standard.removeObject(forKey: ContentView.LastNoteKey)
    }

    private func AddPage() {
        guard let Current else { return }
        do {
            try Current.AddPage()
            EditorVersion += 1
        } catch {
            ShowMessage("Fehler", error.localizedDescription)
        }
    }

    // MARK: - Versand

    private func SendEmail() {
        guard let Current else { return }
        // Betreff wie in der Diktat-App: [Akte] [Notizart] [Datum], z. B. „10000/26 BMW Telefonnotiz 11.12.26, 08:30“
        let Kind = Current.Info.Title.isEmpty ? (Prefs.EmailSubject.isEmpty ? "Notiz" : Prefs.EmailSubject) : Current.Info.Title
        let CaseFile = Current.Info.CaseFile.flatMap { $0.isEmpty ? nil : "\($0) " } ?? ""
        let Subject = "\(CaseFile)\(Kind) \(Formatting.Display(Current.Info.Created))"
        let Attachment = Current.FlattenedPdfData()
        if MFMailComposeViewController.canSendMail() {
            Mail = MailPayload(
                Recipient: Prefs.EmailAddress,
                Subject: Subject,
                Body: Prefs.EmailBody,
                Attachment: Attachment,
                FileName: Current.Info.ExportFileName
            )
        } else {
            // Kein Konto in Apple Mail: über das Teilen-Menü an eine andere Mail-App (z. B. Outlook) geben
            ShareNote()
        }
    }

    private func UploadToNextcloud() {
        guard let Document = Current, !IsUploading else { return }
        let Content = Document.FlattenedPdfData()
        let FileName = Document.Info.ExportFileName
        IsUploading = true
        Task {
            defer { IsUploading = false }
            do {
                try await NextcloudUploader.Upload(Data: Content, FileName: FileName, ContentType: "application/pdf", Prefs: Prefs)
                Document.MarkUploaded()
                // Nur schließen, wenn während des Uploads nicht zu einer anderen Notiz gewechselt wurde
                if Current?.Info.Id == Document.Info.Id { CloseNote() }
                ShowMessage("Nextcloud", "Hochgeladen: \(FileName)")
            } catch {
                ShowMessage("Upload fehlgeschlagen", error.localizedDescription)
            }
        }
    }

    private func ShareNote() {
        guard let Current else { return }
        let Url = FileManager.default.temporaryDirectory.appending(path: Current.Info.ExportFileName)
        do {
            try Current.FlattenedPdfData().write(to: Url, options: .atomic)
            Share = ShareFile(Url: Url)
        } catch {
            ShowMessage("Fehler", "Teilen nicht möglich: \(error.localizedDescription)")
        }
    }

    private func ShowMessage(_ Title: String, _ Text: String) {
        MessageTitle = Title
        MessageText = Text
    }
}

/// Schaltfläche der oberen Leiste (Symbol mit Beschriftung).
struct BarButton: View {
    let Title: String
    var ShowTitle = true
    let Symbol: String
    var IsActive = false
    var Tint: Color? = nil
    let Action: () -> Void

    var body: some View {
        Button(action: Action) {
            Group {
                if ShowTitle {
                    Label(Title, systemImage: Symbol)
                        .labelStyle(.titleAndIcon)
                } else {
                    if let Tint {
                        Image(systemName: Symbol)
                            .font(.title3)
                            .foregroundStyle(Tint)
                            .frame(minWidth: 28)
                    } else {
                        Image(systemName: Symbol)
                            .font(.title3)
                            .frame(minWidth: 28)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(IsActive ? Color.accentColor.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Title)
        .help(Title)
    }
}

/// Eintrag eines Popover-Menüs.
enum PopoverMenuItem {
    case Entry(String, Symbol: String, Action: () -> Void)
    case Divider
}

/// Menü als Popover mit etwas größerer Schrift als die Standardmenüs von iOS.
struct PopoverMenuButton<LabelContent: View>: View {
    let Items: [PopoverMenuItem]
    @ViewBuilder let LabelView: () -> LabelContent

    @State private var IsOpen = false

    var body: some View {
        Button {
            IsOpen = true
        } label: {
            LabelView()
        }
        .popover(isPresented: $IsOpen, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Items.enumerated()), id: \.offset) { _, Item in
                    switch Item {
                    case .Divider:
                        Divider()
                            .padding(.vertical, 4)
                    case .Entry(let Title, let Symbol, let Action):
                        Button {
                            IsOpen = false
                            // Erst nach dem Schließen des Popovers ausführen (z. B. weil danach ein Fenster erscheint)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Action() }
                        } label: {
                            Label(Title, systemImage: Symbol)
                                .font(.title3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(minWidth: 280)
            .presentationCompactAdaptation(.popover)
        }
    }
}
