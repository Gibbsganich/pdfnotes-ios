import PencilKit
import SwiftUI
import UIKit
import Vision

/// Erkennt handschriftlichen Text mit der in iOS eingebauten Texterkennung (Vision).
/// Läuft vollständig auf dem iPad, ohne Internet.
enum TextRecognizer {
    /// Ergebnis für eine Seite.
    struct PageText: Identifiable {
        let PageIndex: Int
        let Text: String
        var id: Int { PageIndex }
    }

    /// Erkennt den Text aller Seiten. Nur die Handschrift wird gelesen, nicht der gedruckte Text der Vorlage.
    @MainActor
    static func Recognize(_ Document: NoteDocument) async throws -> [PageText] {
        var Results: [PageText] = []
        for Index in 0..<Document.Pdf.pageCount {
            guard let Drawing = Document.Drawings[Index],
                  let Image = InkImage(Drawing, PageSize: Document.PageSize(Index)) else { continue }
            let Text = try await RecognizeImage(Image)
            Results.append(PageText(PageIndex: Index, Text: Text))
        }
        return Results
    }

    /// Zeichnet nur die Handschrift einer Seite auf weißen Grund.
    @MainActor
    private static func InkImage(_ Drawing: PKDrawing, PageSize: CGSize) -> CGImage? {
        guard !Drawing.strokes.isEmpty else { return nil }
        let Rect = CGRect(origin: .zero, size: PageSize)
        var Ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            Ink = Drawing.image(from: Rect, scale: 2)
        }
        let Format = UIGraphicsImageRendererFormat()
        Format.scale = 2
        Format.opaque = true
        let Image = UIGraphicsImageRenderer(size: PageSize, format: Format).image { Context in
            UIColor.white.setFill()
            Context.fill(Rect)
            Ink.draw(in: Rect)
        }
        return Image.cgImage
    }

    /// Führt die Texterkennung im Hintergrund aus und liefert die Zeilen von oben nach unten.
    private static func RecognizeImage(_ Image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let Request = VNRecognizeTextRequest()
            Request.recognitionLevel = .accurate
            Request.recognitionLanguages = ["de-DE"]
            Request.usesLanguageCorrection = true

            let Handler = VNImageRequestHandler(cgImage: Image, options: [:])
            try Handler.perform([Request])

            let Observations = Request.results ?? []
            // Vision-Koordinaten: Ursprung unten links, Werte 0…1
            let Sorted = Observations.sorted { First, Second in
                let FirstY = First.boundingBox.midY
                let SecondY = Second.boundingBox.midY
                if abs(FirstY - SecondY) > 0.012 { return FirstY > SecondY }
                return First.boundingBox.minX < Second.boundingBox.minX
            }
            return Sorted
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
    }
}

/// Zeigt den erkannten Text der geöffneten Notiz an (Testfunktion).
struct RecognizedTextView: View {
    let Document: NoteDocument

    @Environment(\.dismiss) private var Dismiss
    @State private var Pages: [TextRecognizer.PageText] = []
    @State private var IsRunning = true
    @State private var ErrorMessage: String?
    @State private var Duration: TimeInterval = 0
    @State private var Copied = false

    private var AllText: String {
        Pages.map(\.Text).joined(separator: "\n\n")
    }

    var body: some View {
        NavigationStack {
            Group {
                if IsRunning {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Handschrift wird erkannt …")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let ErrorMessage {
                    ContentUnavailableView("Erkennung fehlgeschlagen",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(ErrorMessage))
                } else if Pages.allSatisfy({ $0.Text.isEmpty }) {
                    ContentUnavailableView("Kein Text erkannt",
                                           systemImage: "text.viewfinder",
                                           description: Text(Pages.isEmpty
                                                             ? "Die Notiz enthält noch keine Handschrift."
                                                             : "In der Handschrift wurde kein lesbarer Text gefunden."))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(Pages) { Page in
                                VStack(alignment: .leading, spacing: 6) {
                                    if Pages.count > 1 || Document.Pdf.pageCount > 1 {
                                        Text("Seite \(Page.PageIndex + 1)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(Page.Text.isEmpty ? "(kein Text erkannt)" : Page.Text)
                                        .font(.body)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            Text("Erkannt in \(Duration.formatted(.number.precision(.fractionLength(1)))) s")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(20)
                    }
                }
            }
            .navigationTitle("Erkannter Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Copied ? "Kopiert" : "Kopieren") {
                        UIPasteboard.general.string = AllText
                        Copied = true
                    }
                    .disabled(IsRunning || AllText.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { Dismiss() }
                }
            }
            .task {
                let Start = Date()
                do {
                    Pages = try await TextRecognizer.Recognize(Document)
                } catch {
                    ErrorMessage = error.localizedDescription
                }
                Duration = Date().timeIntervalSince(Start)
                IsRunning = false
            }
        }
    }
}
