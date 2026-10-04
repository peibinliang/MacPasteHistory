import Foundation
import XCTest

final class FullXCTestEvidenceTests: XCTestCase {
    func testFullXCTestEvidence_isBoundToSourceCommitAndRunID() throws {
        let environment = ProcessInfo.processInfo.environment
        let candidate = environment["MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT"]
        let runID = environment["MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID"]

        // Ordinary development test runs need no release attestation. A partially
        // configured release run must fail rather than silently produce no proof.
        guard candidate != nil || runID != nil else { return }
        let candidateCommit = try XCTUnwrap(candidate)
        let evidenceRunID = try XCTUnwrap(runID)
        XCTAssertNotNil(candidateCommit.range(of: "^[0-9a-f]{40}$", options: .regularExpression))
        XCTAssertFalse(evidenceRunID.isEmpty)

        let sourceCommit = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPCandidateSourceCommit") as? String)
        let embeddedRunID = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPEvidenceRunID") as? String)
        XCTAssertEqual(sourceCommit, candidateCommit)
        XCTAssertEqual(embeddedRunID, evidenceRunID)

        let record: [String: Any] = [
            "schemaVersion": 1,
            "candidateCommit": candidateCommit,
            "sourceCommit": sourceCommit,
            "evidenceRunID": evidenceRunID,
        ]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Full XCTest source evidence"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
