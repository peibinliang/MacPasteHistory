import XCTest

@testable import MacPasteHistory

final class FTSScaleFixtureTests: XCTestCase {
    func testManifest_isDeterministicAndKeepsOldAndRecentMatchesAtEveryReleaseTier() {
        let generator = FTSScaleFixtureGenerator()

        for tier in FTSScaleTier.allCases {
            let first = generator.expectedManifest(rowCount: tier.rawValue)
            let second = generator.expectedManifest(rowCount: tier.rawValue)

            XCTAssertEqual(first, second)
            XCTAssertEqual(first.seed, FTSScaleFixtureGenerator.seed)
            XCTAssertTrue(first.selectiveMatchIDs.contains(4_094))
            XCTAssertTrue(first.selectiveMatchIDs.contains(Int64(((tier.rawValue - 1) / 4_093) * 4_093 + 1)))
            XCTAssertFalse(first.deletedIDs.isDisjoint(with: Set(1...Int64(tier.rawValue))))
            XCTAssertFalse(first.ocrMatchIDs.isEmpty)
            XCTAssertFalse(first.derivedMatchIDs.isEmpty)
            XCTAssertFalse(first.taggedFavoriteTerminalIDs.isEmpty)
        }
    }

    func testTierSelection_defaultsOffAndRequiresExplicitEnvironmentGateForEveryTier() {
        XCTAssertNil(FTSScaleTier.requested(environment: [:]))
        XCTAssertEqual(FTSScaleTier.requested(environment: [FTSScaleTier.environmentKey: "10k"]), .tenThousand)
        XCTAssertEqual(FTSScaleTier.requested(environment: [FTSScaleTier.environmentKey: "50k"]), .fiftyThousand)
        XCTAssertEqual(
            FTSScaleTier.requested(environment: [FTSScaleTier.environmentKey: "100000"]),
            .oneHundredThousand
        )
        XCTAssertNil(FTSScaleTier.requested(environment: [FTSScaleTier.environmentKey: "off"]))
        XCTAssertNil(FTSScaleTier.requested(environment: [FTSScaleTier.environmentKey: "invalid"]))
    }

    func testReleaseGateScript_shouldMeasureOptimizedReleaseBuild() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptURL = repositoryRoot.appendingPathComponent("scripts/run-fts-scale-matrix.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)

        XCTAssertTrue(script.contains("-configuration Release"))
        XCTAssertTrue(script.contains("ENABLE_TESTABILITY=YES"))
    }

    func testManifest_filteredExpectationIsSubsetOfIndexedFilterMarkerAndRetainedRows() {
        let manifest = FTSScaleFixtureGenerator().expectedManifest(rowCount: 100_000)

        XCTAssertTrue(manifest.taggedFavoriteTerminalIDs.isDisjoint(with: manifest.deletedIDs))
        XCTAssertTrue(manifest.taggedFavoriteTerminalIDs.allSatisfy { ($0 - 1).isMultiple(of: 887) })
        XCTAssertTrue(manifest.taggedFavoriteTerminalIDs.contains(888))
        XCTAssertFalse(manifest.taggedFavoriteTerminalIDs.contains(1))
    }

    func testManifest_rankedExpectationsApplyFavoriteContractWithoutCallingSearchRanker() {
        let manifest = FTSScaleFixtureGenerator().expectedManifest(rowCount: 50_000)
        let favoriteCommonIDs = manifest.commonMatchIDs
            .intersection(manifest.taggedFavoriteTerminalIDs)
            .sorted(by: >)
        let ordinaryCommonIDs = manifest.commonMatchIDs
            .subtracting(manifest.taggedFavoriteTerminalIDs)
            .sorted(by: >)

        XCTAssertEqual(favoriteCommonIDs, [45_238, 30_159, 15_080])
        XCTAssertEqual(manifest.commonRankedIDs, favoriteCommonIDs + ordinaryCommonIDs)
        XCTAssertEqual(manifest.selectiveRankedIDs, manifest.selectiveMatchIDs.sorted(by: >))
    }
}
