import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var Prefs: AppSettings
    @Environment(NoteStore.self) private var Store
    @Environment(\.dismiss) private var Dismiss

    @State private var ShowImporter = false
    @State private var ErrorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Store.Templates, id: \.self) { Url in
                        Label(Url.deletingPathExtension().lastPathComponent, systemImage: "doc.text")
                    }
                    .onDelete { Offsets in
                        let Selected = Offsets.map { Store.Templates[$0] }
                        for Url in Selected {
                            if Url.lastPathComponent == Prefs.DefaultTemplateName { Prefs.DefaultTemplateName = "" }
                            Store.DeleteTemplate(Url)
                        }
                    }
                    Button {
                        ShowImporter = true
                    } label: {
                        Label("PDF-Vorlage hinzufügen", systemImage: "plus.circle")
                    }
                    Picker("Standard-Vorlage", selection: $Prefs.DefaultTemplateName) {
                        Text("Leeres Blatt").tag("")
                        ForEach(Store.Templates, id: \.self) { Url in
                            Text(Url.deletingPathExtension().lastPathComponent).tag(Url.lastPathComponent)
                        }
                    }
                } header: {
                    Text("Vorlagen")
                } footer: {
                    Text("Neue Notizen werden als Kopie einer Vorlage angelegt, z. B. eines Formulars für Telefon- oder Besprechungsnotizen. Der Dateiname der Vorlage wird als Titel verwendet. Ohne Vorlage entsteht ein leeres A4-Blatt. Die Standard-Vorlage wird für „Neue Notiz“ auf der Startseite verwendet. Zum Löschen nach links wischen.")
                }

                Section {
                    Toggle("Mit dem Finger schreiben", isOn: $Prefs.FingerDrawing)
                } header: {
                    Text("Eingabe")
                } footer: {
                    Text("Aus: nur der Apple Pencil schreibt, mit dem Finger wird geblättert und gezoomt. An: auch der Finger schreibt; geblättert wird dann mit zwei Fingern.")
                }

                Section("E-Mail") {
                    TextField("Empfänger", text: $Prefs.EmailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Betreff (Präfix)", text: $Prefs.EmailSubject)
                    TextField("Nachricht", text: $Prefs.EmailBody, axis: .vertical)
                }

                Section {
                    Picker("Zugang", selection: $Prefs.NextcloudMode) {
                        ForEach(NextcloudModeKind.allCases) { Kind in
                            Text(Kind.DisplayName).tag(Kind)
                        }
                    }
                    if Prefs.NextcloudMode == .Share {
                        TextField("Freigabe-Link", text: $Prefs.ShareLink)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Passwort der Freigabe (falls gesetzt)", text: $Prefs.SharePassword)
                    } else {
                        TextField("Ordner-Adresse (WebDAV)", text: $Prefs.NextcloudUrl, axis: .vertical)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Benutzername", text: $Prefs.NextcloudUser)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("App-Passwort", text: $Prefs.NextcloudPassword)
                    }
                } header: {
                    Text("Nextcloud")
                } footer: {
                    Text(Prefs.NextcloudMode == .Share
                         ? "Ordner in Nextcloud per Link freigeben mit der Berechtigung „Dateiablage (nur Hochladen)“."
                         : "Vollständige WebDAV-Adresse des Zielordners, z. B. https://cloud.kanzlei.de/remote.php/dav/files/Name/Ordner. App-Passwort unter Nextcloud → Persönliche Einstellungen → Sicherheit erzeugen.")
                }

                Section {
                    LabeledContent("Version", value: AppInfo.Version)
                } footer: {
                    Text("Notizen werden nur auf diesem iPad gespeichert. Passwörter liegen im Schlüsselbund.")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { Dismiss() }
                }
            }
            .fileImporter(isPresented: $ShowImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { Result in
                switch Result {
                case .success(let Urls):
                    for Url in Urls {
                        do {
                            try Store.ImportTemplate(from: Url)
                        } catch {
                            ErrorMessage = error.localizedDescription
                        }
                    }
                case .failure(let Failure):
                    ErrorMessage = Failure.localizedDescription
                }
            }
            .alert("Hinweis", isPresented: Binding(get: { ErrorMessage != nil }, set: { if !$0 { ErrorMessage = nil } })) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(ErrorMessage ?? "")
            }
        }
    }
}
