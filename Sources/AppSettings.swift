import Foundation
import Observation

enum NextcloudModeKind: String, CaseIterable, Identifiable {
    case Share
    case User

    var id: String { rawValue }

    var DisplayName: String {
        switch self {
        case .Share: return "Öffentlicher Upload-Link"
        case .User: return "Benutzerkonto"
        }
    }
}

/// Alle Einstellungen der App. Werden automatisch gespeichert, Passwörter im Schlüsselbund.
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let Store = UserDefaults.standard

    var EmailAddress: String { didSet { Store.set(EmailAddress, forKey: "EmailAddress") } }
    var EmailSubject: String { didSet { Store.set(EmailSubject, forKey: "EmailSubject") } }
    var EmailBody: String { didSet { Store.set(EmailBody, forKey: "EmailBody") } }
    var NextcloudMode: NextcloudModeKind { didSet { Store.set(NextcloudMode.rawValue, forKey: "NextcloudMode") } }
    var ShareLink: String { didSet { Store.set(ShareLink, forKey: "ShareLink") } }
    var SharePassword: String { didSet { KeychainStore.Save(SharePassword, Key: "SharePassword") } }
    var NextcloudUrl: String { didSet { Store.set(NextcloudUrl, forKey: "NextcloudUrl") } }
    var NextcloudUser: String { didSet { Store.set(NextcloudUser, forKey: "NextcloudUser") } }
    var NextcloudPassword: String { didSet { KeychainStore.Save(NextcloudPassword, Key: "NextcloudPassword") } }
    var FingerDrawing: Bool { didSet { Store.set(FingerDrawing, forKey: "FingerDrawing") } }

    init() {
        let Defaults = UserDefaults.standard
        EmailAddress = Defaults.string(forKey: "EmailAddress") ?? ""
        EmailSubject = Defaults.string(forKey: "EmailSubject") ?? "Notiz"
        EmailBody = Defaults.string(forKey: "EmailBody") ?? "Anbei die Notiz."
        NextcloudMode = NextcloudModeKind(rawValue: Defaults.string(forKey: "NextcloudMode") ?? "") ?? .Share
        ShareLink = Defaults.string(forKey: "ShareLink") ?? ""
        SharePassword = KeychainStore.Load("SharePassword")
        NextcloudUrl = Defaults.string(forKey: "NextcloudUrl") ?? ""
        NextcloudUser = Defaults.string(forKey: "NextcloudUser") ?? ""
        NextcloudPassword = KeychainStore.Load("NextcloudPassword")
        FingerDrawing = Defaults.bool(forKey: "FingerDrawing")
    }
}
