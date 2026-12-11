import Foundation
import MessageUI
import Security
import SwiftUI
import UIKit

/// Fehler mit verständlicher deutscher Meldung.
enum AppError: LocalizedError {
    case Message(String)

    var errorDescription: String? {
        switch self {
        case .Message(let Text): return Text
        }
    }
}

enum AppInfo {
    static var Version: String {
        let Short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let Build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        // Build-Nummer nur anzeigen, wenn sie gesetzt wurde (z. B. bei TestFlight)
        return Build == "1" ? Short : "\(Short) (\(Build))"
    }
}

enum Formatting {
    /// Zeitstempel für Datei- und Ordnernamen, z. B. 2026-12-05_14-30-12
    static func Stamp(_ Value: Date = Date()) -> String {
        let Formatter = DateFormatter()
        Formatter.locale = Locale(identifier: "en_US_POSIX")
        Formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return Formatter.string(from: Value)
    }

    /// Zeitstempel am Anfang von Export-Dateinamen, z. B. 2026-12-05-203705
    static func FileStamp(_ Value: Date) -> String {
        let Formatter = DateFormatter()
        Formatter.locale = Locale(identifier: "en_US_POSIX")
        Formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return Formatter.string(from: Value)
    }

    /// Anzeige, z. B. 05.12.2026, 14:30
    static func Display(_ Value: Date) -> String {
        Value.formatted(date: .numeric, time: .shortened)
    }

    /// Entfernt Zeichen, die in Dateinamen nicht erlaubt sind.
    static func SafeFileName(_ Value: String) -> String {
        let Invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let Cleaned = Value.components(separatedBy: Invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return Cleaned.isEmpty ? "Notiz" : Cleaned
    }
}

/// Speichert Passwörter im Schlüsselbund statt in den normalen Einstellungen.
enum KeychainStore {
    private static let Service = "PdfNotes"

    private static func BaseQuery(_ Key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Service,
            kSecAttrAccount as String: Key
        ]
    }

    static func Save(_ Value: String, Key: String) {
        SecItemDelete(BaseQuery(Key) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "Fallback." + Key)
        guard !Value.isEmpty else { return }
        var Query = BaseQuery(Key)
        Query[kSecValueData as String] = Data(Value.utf8)
        Query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(Query as CFDictionary, nil) != errSecSuccess {
            // Falls der Schlüsselbund nicht verfügbar ist (z. B. bei bestimmten Signaturen)
            UserDefaults.standard.set(Value, forKey: "Fallback." + Key)
        }
    }

    static func Load(_ Key: String) -> String {
        var Query = BaseQuery(Key)
        Query[kSecReturnData as String] = true
        Query[kSecMatchLimit as String] = kSecMatchLimitOne
        var Item: CFTypeRef?
        if SecItemCopyMatching(Query as CFDictionary, &Item) == errSecSuccess, let Data = Item as? Data {
            return String(decoding: Data, as: UTF8.self)
        }
        return UserDefaults.standard.string(forKey: "Fallback." + Key) ?? ""
    }
}

/// Daten für das E-Mail-Fenster.
struct MailPayload: Identifiable {
    let id = UUID()
    let Recipient: String
    let Subject: String
    let Body: String
    let Attachment: Data
    let FileName: String
}

/// Datei für das Teilen-Menü.
struct ShareFile: Identifiable {
    let id = UUID()
    let Url: URL
}

/// Apple-Mail-Fenster mit PDF-Anhang.
struct MailComposeView: UIViewControllerRepresentable {
    let Payload: MailPayload
    let OnFinish: (MFMailComposeResult) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(OnFinish: OnFinish)
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let Controller = MFMailComposeViewController()
        Controller.mailComposeDelegate = context.coordinator
        if !Payload.Recipient.isEmpty {
            Controller.setToRecipients([Payload.Recipient])
        }
        Controller.setSubject(Payload.Subject)
        Controller.setMessageBody(Payload.Body, isHTML: false)
        Controller.addAttachmentData(Payload.Attachment, mimeType: "application/pdf", fileName: Payload.FileName)
        return Controller
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) { }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let OnFinish: (MFMailComposeResult) -> Void

        init(OnFinish: @escaping (MFMailComposeResult) -> Void) {
            self.OnFinish = OnFinish
        }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            OnFinish(result)
        }
    }
}

/// Systemeigenes Teilen-Menü (AirDrop, Dateien, andere Apps).
struct ActivityView: UIViewControllerRepresentable {
    let Items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: Items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) { }
}
