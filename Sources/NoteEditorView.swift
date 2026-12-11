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
    var HighlightMode = false
    var OnHighlightFeedback: ((String?) -> Void)? = nil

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
        context.coordinator.PdfViewRef = View
        View.document = Document.Pdf
        View.autoScales = true
        View.addGestureRecognizer(context.coordinator.PencilPan)
        View.addGestureRecognizer(context.coordinator.PencilTap)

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
        context.coordinator.OnHighlightFeedback = OnHighlightFeedback
        context.coordinator.SetHighlightMode(HighlightMode)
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
        weak var PdfViewRef: PDFView?
        var OnHighlightFeedback: ((String?) -> Void)?
        private(set) var HighlightMode = false
        private var Canvases: [Int: PageCanvasView] = [:]
        private var Observer: NSObjectProtocol?

        // Textmarkierung (nur mit dem Apple Pencil)
        private var StartPage: PDFPage?
        private var StartPoint: CGPoint = .zero
        private var PreviewAnnotations: [PDFAnnotation] = []
        private var SavedScrollTouchTypes: [NSNumber]?

        lazy var PencilPan: UIPanGestureRecognizer = {
            let Gesture = UIPanGestureRecognizer(target: self, action: #selector(HandlePencilPan(_:)))
            Gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            Gesture.maximumNumberOfTouches = 1
            Gesture.isEnabled = false
            return Gesture
        }()

        lazy var PencilTap: UITapGestureRecognizer = {
            let Gesture = UITapGestureRecognizer(target: self, action: #selector(HandlePencilTap(_:)))
            Gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            Gesture.isEnabled = false
            return Gesture
        }()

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

        // MARK: Textmarkierung

        /// Schaltet zwischen Schreiben (Zeichenflächen aktiv) und Markieren (Pencil markiert Text) um.
        func SetHighlightMode(_ Value: Bool) {
            guard Value != HighlightMode else { return }
            HighlightMode = Value
            PencilPan.isEnabled = Value
            PencilTap.isEnabled = Value
            for Canvas in Canvases.values {
                Canvas.isUserInteractionEnabled = !Value
            }
            // Beim Markieren blättert nur der Finger, der Pencil soll nicht scrollen
            if let Scroll = InnerScrollView(PdfViewRef) {
                if Value {
                    SavedScrollTouchTypes = Scroll.panGestureRecognizer.allowedTouchTypes
                    Scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                } else if let Saved = SavedScrollTouchTypes {
                    Scroll.panGestureRecognizer.allowedTouchTypes = Saved
                    SavedScrollTouchTypes = nil
                }
            }
            if Value {
                for Canvas in Canvases.values where Canvas.isFirstResponder {
                    Canvas.resignFirstResponder()
                }
            } else {
                ShowToolPicker()
            }
        }

        private func InnerScrollView(_ Root: UIView?) -> UIScrollView? {
            guard let Root else { return nil }
            for Child in Root.subviews {
                if let Scroll = Child as? UIScrollView { return Scroll }
                if let Found = InnerScrollView(Child) { return Found }
            }
            return nil
        }

        @objc private func HandlePencilPan(_ Gesture: UIPanGestureRecognizer) {
            guard let View = PdfViewRef else { return }
            let Location = Gesture.location(in: View)
            switch Gesture.state {
            case .began:
                guard let Page = View.page(for: Location, nearest: true) else { return }
                StartPage = Page
                StartPoint = View.convert(Location, to: Page)
                PreviewAnnotations = []
            case .changed, .ended:
                guard let Page = StartPage else { return }
                UpdatePreview(Page: Page, To: View.convert(Location, to: Page))
                if Gesture.state == .ended { FinishHighlight() }
            case .cancelled, .failed:
                if let Page = StartPage {
                    for Annotation in PreviewAnnotations { Page.removeAnnotation(Annotation) }
                }
                PreviewAnnotations = []
                StartPage = nil
            default:
                break
            }
        }

        /// Zeigt die Markierung schon während des Streichens an (zeilenweise am Text ausgerichtet).
        private func UpdatePreview(Page: PDFPage, To EndPoint: CGPoint) {
            for Annotation in PreviewAnnotations { Page.removeAnnotation(Annotation) }
            PreviewAnnotations = []
            guard let Selection = Page.selection(from: StartPoint, to: EndPoint),
                  let Text = Selection.string,
                  !Text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            for Line in Selection.selectionsByLine() {
                let Bounds = Line.bounds(for: Page)
                guard Bounds.width > 1, Bounds.height > 1 else { continue }
                let Annotation = Coordinator.MakeHighlight(Bounds)
                Page.addAnnotation(Annotation)
                PreviewAnnotations.append(Annotation)
            }
        }

        private func FinishHighlight() {
            let Added = !PreviewAnnotations.isEmpty
            PreviewAnnotations = []
            StartPage = nil
            if Added {
                Document?.AnnotationsChanged()
                OnHighlightFeedback?(nil)
            } else {
                OnHighlightFeedback?("Hier wurde kein Text gefunden (z. B. Scan, Foto oder Handschrift). Dafür den Marker aus der Stiftauswahl verwenden.")
            }
        }

        /// Tippen mit dem Pencil auf eine Markierung entfernt sie.
        @objc private func HandlePencilTap(_ Gesture: UITapGestureRecognizer) {
            guard let View = PdfViewRef else { return }
            let Location = Gesture.location(in: View)
            guard let Page = View.page(for: Location, nearest: false) else { return }
            let Point = View.convert(Location, to: Page)
            let Hits = Page.annotations.filter {
                Coordinator.IsHighlight($0) && $0.bounds.insetBy(dx: -2, dy: -2).contains(Point)
            }
            guard !Hits.isEmpty else { return }
            for Annotation in Hits { Page.removeAnnotation(Annotation) }
            Document?.AnnotationsChanged()
        }

        static func MakeHighlight(_ Bounds: CGRect) -> PDFAnnotation {
            let Annotation = PDFAnnotation(bounds: Bounds, forType: .highlight, withProperties: nil)
            Annotation.color = UIColor(red: 1, green: 0.88, blue: 0, alpha: 0.5)
            let Width = Bounds.width
            let Height = Bounds.height
            // Eckpunkte relativ zur Annotation: oben links, oben rechts, unten links, unten rechts
            Annotation.quadrilateralPoints = [
                NSValue(cgPoint: CGPoint(x: 0, y: Height)),
                NSValue(cgPoint: CGPoint(x: Width, y: Height)),
                NSValue(cgPoint: CGPoint(x: 0, y: 0)),
                NSValue(cgPoint: CGPoint(x: Width, y: 0))
            ]
            return Annotation
        }

        static func IsHighlight(_ Annotation: PDFAnnotation) -> Bool {
            (Annotation.type ?? "").replacingOccurrences(of: "/", with: "") == "Highlight"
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
            Canvas.isUserInteractionEnabled = !HighlightMode

            Coordinator.ToolPicker.addObserver(Canvas)
            Coordinator.ToolPicker.setVisible(true, forFirstResponder: Canvas)
            Canvases[Index] = Canvas

            // Beim ersten Anzeigen die Stiftauswahl einblenden
            if !HighlightMode, !Canvases.values.contains(where: { $0.isFirstResponder }) {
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
