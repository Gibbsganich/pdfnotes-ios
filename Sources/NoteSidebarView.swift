import SwiftUI

/// Dauerhafte Notizliste links neben dem PDF – zum schnellen Durchblättern.
struct NoteSidebarView: View {
    @Environment(NoteStore.self) private var Store

    let CurrentId: String?
    let OnOpen: (NoteInfo) -> Void
    let OnDelete: (NoteInfo) -> Void

    @State private var PendingDelete: NoteInfo?

    private static let Background = Color(white: 0.92)
    private static let SelectedBackground = Color(white: 0.80)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Notizen")
                .font(.headline)
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 8)

            if Store.Notes.isEmpty {
                Text("Noch keine Notizen.")
                    .font(.callout)
                    .foregroundStyle(Color(white: 0.35))
                    .padding(14)
            } else {
                ScrollViewReader { Proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            // Feste Reihenfolge nach Erstellung, damit die Liste beim Schreiben nicht springt
                            ForEach(Store.Notes.sorted { $0.Created > $1.Created }) { Note in
                                Row(Note)
                                    .id(Note.Id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 20)
                    }
                    .onChange(of: CurrentId) { _, Id in
                        guard let Id else { return }
                        withAnimation { Proxy.scrollTo(Id) }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(NoteSidebarView.Background.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .alert("Notiz löschen?",
               isPresented: Binding(get: { PendingDelete != nil }, set: { if !$0 { PendingDelete = nil } }),
               presenting: PendingDelete) { Note in
            Button("Löschen", role: .destructive) { OnDelete(Note) }
            Button("Abbrechen", role: .cancel) { }
        } message: { Note in
            Text("„\(Note.DisplayTitle)“ vom \(Formatting.Display(Note.Created)) wird endgültig gelöscht.")
        }
    }

    private func Row(_ Note: NoteInfo) -> some View {
        let IsCurrent = Note.Id == CurrentId
        return Button {
            OnOpen(Note)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(Note.DisplayTitle)
                    .font(.subheadline.weight(IsCurrent ? .semibold : .regular))
                    .foregroundStyle(.black)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(Formatting.Display(Note.Created))
                    if Note.SentByMail != nil { Image(systemName: "envelope.fill") }
                    if Note.Uploaded != nil { Image(systemName: "icloud.fill") }
                }
                .font(.caption)
                .foregroundStyle(Color(white: 0.35))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(IsCurrent ? NoteSidebarView.SelectedBackground : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                PendingDelete = Note
            } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }
}
