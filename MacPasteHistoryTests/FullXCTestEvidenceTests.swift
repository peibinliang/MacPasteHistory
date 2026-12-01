import Foundation
import XCTest

final class FullXCTestEvidenceTests: XCTestCase {
    func testFullXCTestEvidence_isBoundToSourceCommitAndRunID() throws {
        let environment = ProcessInfo.processInfo.environment
        let candidate = environment["MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT"]
        let runID = environment["MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID"]
        let collectorStart = environment["MACPASTE_FULL_XCTEST_COLLECTOR_START_SHA256"]

        // Ordinary development test runs need no release attestation. A partially
        // configured release run must fail rather than silently produce no proof.
        guard candidate != nil || runID != nil || collectorStart != nil else { return }
        let candidateCommit = try XCTUnwrap(candidate)
        let evidenceRunID = try XCTUnwrap(runID)
        let collectorStartSha256 = try XCTUnwrap(collectorStart)
        XCTAssertNotNil(candidateCommit.range(of: "^[0-9a-f]{40}$", options: .regularExpression))
        XCTAssertFalse(evidenceRunID.isEmpty)
        XCTAssertNotNil(collectorStartSha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression))

        let embeddedCommit = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPCandidateSourceCommit") as? String)
        let embeddedRunID = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPEvidenceRunID") as? String)
        let embeddedCollectorStart = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "MPEvidenceCollectorStartSHA256") as? String
        )
        XCTAssertEqual(embeddedCommit, candidateCommit)
        XCTAssertEqual(embeddedRunID, evidenceRunID)
        XCTAssertEqual(embeddedCollectorStart, collectorStartSha256)

        let record: [String: Any] = [
            "schemaVersion": 2,
            "candidateCommit": candidateCommit,
            "sourceCommit": embeddedCommit,
            "collectorStartSha256": collectorStartSha256,
            "evidenceRunID": evidenceRunID,
        ]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Full XCTest source evidence"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
