import SwiftUI

/// Liste aller gespeicherten Notizen: öffnen und löschen.
struct NoteListView: View {
    @Environment(NoteStore.self) private var Store
    @Environment(\.dismiss) private var Dismiss

    let CurrentId: String?
    let OnOpen: (NoteInfo) -> Void
    let OnDelete: (NoteInfo) -> Void

    @State private var PendingDelete: NoteInfo?

    var body: some View {
        NavigationStack {
            List {
                ForEach(Store.Notes) { Note in
                    Button {
                        OnOpen(Note)
                        Dismiss()
                    } label: {
                        NoteRow(Note: Note, IsCurrent: Note.Id == CurrentId)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            PendingDelete = Note
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                        .tint(.red)
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            PendingDelete = Note
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    }
                }
            }
            .overlay {
                if Store.Notes.isEmpty {
                    ContentUnavailableView("Keine Notizen",
                                           systemImage: "doc",
                                           description: Text("Neue Notizen legst du mit „Neu“ in der oberen Leiste an."))
                }
            }
            .navigationTitle("Notizen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { Dismiss() }
                }
            }
            .alert("Notiz löschen?",
                   isPresented: Binding(get: { PendingDelete != nil }, set: { if !$0 { PendingDelete = nil } }),
                   presenting: PendingDelete) { Note in
                Button("Löschen", role: .destructive) { OnDelete(Note) }
                Button("Abbrechen", role: .cancel) { }
            } message: { Note in
                Text("„\(Note.DisplayTitle)“ vom \(Formatting.Display(Note.Created)) wird endgültig gelöscht.")
            }
        }
    }
}

private struct NoteRow: View {
    let Note: NoteInfo
    let IsCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.richtext")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(Note.DisplayTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Erstellt \(Formatting.Display(Note.Created)) · geändert \(Formatting.Display(Note.Modified))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if Note.SentByMail != nil {
                Image(systemName: "envelope.fill")
                    .foregroundStyle(.secondary)
                    .help("Per E-Mail versendet")
            }
            if Note.Uploaded != nil {
                Image(systemName: "icloud.fill")
                    .foregroundStyle(.secondary)
                    .help("In Nextcloud hochgeladen")
            }
            if IsCurrent {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
