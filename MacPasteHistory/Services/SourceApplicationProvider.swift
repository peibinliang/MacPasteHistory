import AppKit
import Foundation

struct SourceApplication {
    let name: String?
    let bundleID: String?
}

protocol SourceApplicationProviding {
    func currentSourceApplication() -> SourceApplication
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
        if let bundleID = ApplicationRule.normalizedBundleIdentifier(snapshot.bundleID),
           bundleID != ownBundleIdentifier {
            lastExternalApplication = SourceApplication(name: snapshot.name, bundleID: bundleID)
        }
        return snapshot
    }
}
