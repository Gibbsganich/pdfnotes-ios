import SwiftUI

@main
struct PdfNotesApp: App {
    @State private var Prefs = AppSettings()
    @State private var Store = NoteStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(Prefs)
                .environment(Store)
        }
    }
}
