import XCTest
@testable import MacPasteHistory

final class SourceApplicationProviderTests: XCTestCase {
    func testCurrentSourceApplication_shouldRememberLastValidExternalApplication() {
        var snapshots = [
            SourceApplication(name: "Browser", bundleID: "com.example.browser"),
            SourceApplication(name: "粘易", bundleID: "com.peibin.MacPasteHistory")
        ]
        let provider = SourceApplicationProvider(
            ownBundleIdentifier: "com.peibin.macpastehistory",
            applicationSnapshot: { snapshots.removeFirst() }
        )

        _ = provider.currentSourceApplication()
        _ = provider.currentSourceApplication()

        XCTAssertEqual(provider.lastExternalApplication?.name, "Browser")
        XCTAssertEqual(provider.lastExternalApplication?.bundleID, "com.example.browser")
    }

    func testCurrentSourceApplication_shouldNormalizeOwnIdentityAndIgnoreInvalidSources() {
        var snapshots = [
            SourceApplication(name: "Own App", bundleID: " COM.PEIBIN.MACPASTEHISTORY "),
            SourceApplication(name: "Missing Identity", bundleID: "   ")
        ]
        let provider = SourceApplicationProvider(
            ownBundleIdentifier: "com.peibin.macpastehistory",
            applicationSnapshot: { snapshots.removeFirst() }
        )

        _ = provider.currentSourceApplication()
        _ = provider.currentSourceApplication()

        XCTAssertNil(provider.lastExternalApplication)
    }

    func testCurrentSourceApplication_whenExternalAppReturnsAfterOwnApp_shouldOfferNewestExternalApp() {
        var snapshots = [
            SourceApplication(name: "Browser", bundleID: "com.example.browser"),
            SourceApplication(name: "粘易", bundleID: "com.peibin.macpastehistory"),
            SourceApplication(name: "Editor", bundleID: "COM.EXAMPLE.EDITOR")
        ]
        let provider = SourceApplicationProvider(
            ownBundleIdentifier: "com.peibin.macpastehistory",
            applicationSnapshot: { snapshots.removeFirst() }
        )

        _ = provider.currentSourceApplication()
        _ = provider.currentSourceApplication()
        _ = provider.currentSourceApplication()

        XCTAssertEqual(provider.lastExternalApplication?.name, "Editor")
        XCTAssertEqual(provider.lastExternalApplication?.bundleID, "com.example.editor")
    }
}
