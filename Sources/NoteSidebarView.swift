import SwiftUI

/// Notizliste links neben dem PDF – zum schnellen Durchblättern, mit Filterfeld oben.
struct NoteSidebarView: View {
    @Environment(NoteStore.self) private var Store

    let CurrentId: String?
    let OnOpen: (NoteInfo) -> Void
    let OnDelete: (NoteInfo) -> Void

    @State private var PendingDelete: NoteInfo?
    @State private var FilterText = ""
    @AppStorage("SidebarOnlyFavorites") private var OnlyFavorites = false

    /// Notizen nach Erstellung (neueste oben), gefiltert nach Titel, Akte oder Datum.
    private var VisibleNotes: [NoteInfo] {
        var Sorted = Store.Notes.sorted { $0.Created > $1.Created }
        if OnlyFavorites { Sorted = Sorted.filter(\.IsFavorite) }
        let Filter = FilterText.trimmingCharacters(in: .whitespaces)
        guard !Filter.isEmpty else { return Sorted }
        return Sorted.filter {
            $0.DisplayTitle.localizedCaseInsensitiveContains(Filter) ||
                Formatting.Display($0.Created).localizedCaseInsensitiveContains(Filter)
        }
    }

    static let Background = Color(white: 0.92)
    private static let SelectedBackground = Color(white: 0.80)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FilterField
            if VisibleNotes.isEmpty {
                Text(Store.Notes.isEmpty ? "Noch keine Notizen." : (OnlyFavorites && FilterText.isEmpty ? "Keine Favoriten." : "Keine passende Notiz."))
                    .font(.callout)
                    .foregroundStyle(Color(white: 0.35))
                    .padding(14)
            } else {
                ScrollViewReader { Proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            // Feste Reihenfolge nach Erstellung, damit die Liste beim Schreiben nicht springt
                            ForEach(VisibleNotes) { Note in
                                Row(Note)
                                    .id(Note.Id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: CurrentId) { _, Id in
                        guard let Id else { return }
                        withAnimation { Proxy.scrollTo(Id) }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(NoteSidebarView.Background.ignoresSafeArea(edges: .bottom))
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

    private var FilterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color(white: 0.45))
            TextField("Filtern", text: $FilterText)
                .foregroundStyle(.black)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
            if !FilterText.isEmpty {
                Button {
                    FilterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(white: 0.55))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Filter löschen")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .modifier(FavoriteToggleRow(OnlyFavorites: $OnlyFavorites))
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 2)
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
                    if Note.IsFavorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                    }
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

/// Setzt rechts neben das Filterfeld einen Stern-Schalter: nur Favoriten anzeigen.
private struct FavoriteToggleRow: ViewModifier {
    @Binding var OnlyFavorites: Bool

    func body(content: Content) -> some View {
        HStack(spacing: 6) {
            content
            Button {
                OnlyFavorites.toggle()
            } label: {
                Image(systemName: OnlyFavorites ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(OnlyFavorites ? Color.yellow : Color(white: 0.5))
                    .frame(width: 32, height: 32)
                    .background(OnlyFavorites ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(OnlyFavorites ? "Alle Notizen anzeigen" : "Nur Favoriten anzeigen")
        }
    }
}
