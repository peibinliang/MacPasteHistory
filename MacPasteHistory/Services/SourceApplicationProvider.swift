import AppKit
import Foundation

struct SourceApplication: Sendable {
    let name: String?
    let bundleID: String?
}

protocol SourceApplicationProviding {
    var lastExternalApplication: SourceApplication? { get }
    func currentSourceApplication() -> SourceApplication
}

extension SourceApplicationProviding {
    var lastExternalApplication: SourceApplication? { nil }
}

final class SourceApplicationProvider: SourceApplicationProviding {
    private let ownBundleIdentifier: String?
    private let applicationSnapshot: () -> SourceApplication
    private(set) var lastExternalApplication: SourceApplication?

    init(
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        applicationSnapshot: (() -> SourceApplication)? = nil
    ) {
        self.ownBundleIdentifier = ApplicationRule.normalizedBundleIdentifier(ownBundleIdentifier)
        self.applicationSnapshot = applicationSnapshot ?? {
            let application = NSWorkspace.shared.frontmostApplication
            return SourceApplication(
                name: application?.localizedName,
                bundleID: application?.bundleIdentifier
            )
        }
    }

    func currentSourceApplication() -> SourceApplication {
        let snapshot = applicationSnapshot()
        rememberExternalApplication(snapshot)
        return snapshot
    }

    func rememberExternalApplication(_ application: SourceApplication) {
        guard let bundleID = ApplicationRule.normalizedBundleIdentifier(application.bundleID),
              bundleID != ownBundleIdentifier else {
            return
        }
        lastExternalApplication = SourceApplication(name: application.name, bundleID: bundleID)
    }
}
