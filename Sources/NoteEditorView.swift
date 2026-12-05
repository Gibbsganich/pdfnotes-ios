import PDFKit
import PencilKit
import SwiftUI
import UIKit

extension Notification.Name {
    /// Blendet die Stiftauswahl (Werkzeugpalette) wieder ein.
    static let ShowToolPicker = Notification.Name("ShowToolPicker")
}

/// Zeigt das PDF an und legt über jede Seite eine Zeichenfläche für den Apple Pencil.
struct NoteEditorView: UIViewRepresentable {
    let Document: NoteDocument
    let FingerDrawing: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PDFView {
        let View = PDFView()
        View.displayMode = .singlePageContinuous
        View.displayDirection = .vertical
        View.pageShadowsEnabled = true
        View.backgroundColor = .systemGray5
        View.pageOverlayViewProvider = context.coordinator
        View.isInMarkupMode = true

        context.coordinator.Document = Document
        context.coordinator.FingerDrawing = FingerDrawing
        View.document = Document.Pdf
        View.autoScales = true

        // Nach dem Anfügen einer Seite zu dieser springen
        if let Target = Document.ScrollTarget {
            Document.ScrollTarget = nil
            DispatchQueue.main.async {
                if let Page = Document.Pdf.page(at: Target) {
                    View.go(to: Page)
                }
            }
        }
        return View
    }

    func updateUIView(_ View: PDFView, context: Context) {
        context.coordinator.SetFingerDrawing(FingerDrawing)
    }

    static func dismantleUIView(_ View: PDFView, coordinator: Coordinator) {
        coordinator.Detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, @preconcurrency PDFPageOverlayViewProvider, PKCanvasViewDelegate {
        /// Gemeinsame Stiftauswahl für alle Seiten und Notizen (gewählter Stift bleibt erhalten).
        static let ToolPicker: PKToolPicker = {
            let Picker = PKToolPicker()
            Picker.colorUserInterfaceStyle = .light
            return Picker
        }()

        var Document: NoteDocument?
        var FingerDrawing = false
        private var Canvases: [Int: PageCanvasView] = [:]
        private var Observer: NSObjectProtocol?

        override init() {
            super.init()
            Observer = NotificationCenter.default.addObserver(forName: .ShowToolPicker, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.ShowToolPicker() }
            }
        }

        func SetFingerDrawing(_ Value: Bool) {
            guard Value != FingerDrawing else { return }
            FingerDrawing = Value
            for Canvas in Canvases.values {
                Canvas.drawingPolicy = Value ? .anyInput : .pencilOnly
            }
        }

        func Detach() {
            if let Observer { NotificationCenter.default.removeObserver(Observer) }
            Observer = nil
            for Canvas in Canvases.values {
                Coordinator.ToolPicker.removeObserver(Canvas)
                Canvas.delegate = nil
            }
            Canvases.removeAll()
        }

        /// Macht eine sichtbare Zeichenfläche zum Ziel der Stiftauswahl und blendet diese ein.
        func ShowToolPicker() {
            let Visible = Canvases.values.first { $0.window != nil } ?? Canvases.values.first
            guard let Canvas = Visible else { return }
            Coordinator.ToolPicker.setVisible(true, forFirstResponder: Canvas)
            Canvas.becomeFirstResponder()
        }

        // PDFPageOverlayViewProvider: liefert die Zeichenfläche für eine Seite
        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
            guard let Document else { return nil }
            let Index = Document.Pdf.index(for: page)
            guard Index != NSNotFound else { return nil }

            if let Existing = Canvases[Index] {
                return Existing
            }

            let Canvas = PageCanvasView()
            Canvas.PageIndex = Index
            Canvas.PageSize = Document.PageSize(Index)
            Canvas.InitialDrawing = Document.Drawings[Index] ?? PKDrawing()
            Canvas.backgroundColor = .clear
            Canvas.isOpaque = false
            Canvas.isScrollEnabled = false
            Canvas.overrideUserInterfaceStyle = .light
            Canvas.drawingPolicy = FingerDrawing ? .anyInput : .pencilOnly
            Canvas.delegate = self
            Canvas.tool = Coordinator.ToolPicker.selectedTool

            Coordinator.ToolPicker.addObserver(Canvas)
            Coordinator.ToolPicker.setVisible(true, forFirstResponder: Canvas)
            Canvases[Index] = Canvas

            // Beim ersten Anzeigen die Stiftauswahl einblenden
            if !Canvases.values.contains(where: { $0.isFirstResponder }) {
                DispatchQueue.main.async {
                    Canvas.becomeFirstResponder()
                }
            }
            return Canvas
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            // Zeichenfläche bleibt im Speicher und wird bei erneuter Anzeige wiederverwendet.
        }

        // PKCanvasViewDelegate: nach jedem Strich speichern
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard let Canvas = canvasView as? PageCanvasView, Canvas.IsReady, !Canvas.IsLoading else { return }
            Document?.DrawingChanged(Page: Canvas.PageIndex, Drawing: Canvas.PageDrawing)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            // Die Seite, auf der gerade geschrieben wird, übernimmt die Stiftauswahl (für Rückgängig usw.)
            if !canvasView.isFirstResponder {
                canvasView.becomeFirstResponder()
            }
        }
    }
}

/// Zeichenfläche für eine PDF-Seite.
/// Die Handschrift wird in PDF-Punkten gespeichert und beim Anzeigen auf die Größe der Fläche umgerechnet.
final class PageCanvasView: PKCanvasView {
    var PageIndex = 0
    var PageSize: CGSize = .zero
    var InitialDrawing = PKDrawing()

    private(set) var IsReady = false
    private(set) var IsLoading = false
    private var Factor: CGFloat = 1

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !IsReady, bounds.width > 0, PageSize.width > 0 else { return }
        Factor = bounds.width / PageSize.width
        IsLoading = true
        drawing = InitialDrawing.transformed(using: CGAffineTransform(scaleX: Factor, y: Factor))
        IsLoading = false
        IsReady = true
    }

    /// Aktuelle Handschrift in PDF-Punkten.
    var PageDrawing: PKDrawing {
        guard IsReady, Factor > 0 else { return InitialDrawing }
        return drawing.transformed(using: CGAffineTransform(scaleX: 1 / Factor, y: 1 / Factor))
    }
}
