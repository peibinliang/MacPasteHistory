import Foundation
import XCTest

final class FullXCTestEvidenceTests: XCTestCase {
    private enum SourceEvidenceError: Error {
        case gitCommandFailed
    }

    private func gitOutput(_ arguments: [String], sourceRoot: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", sourceRoot.path] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let value = String(data: data, encoding: .utf8) else {
            throw SourceEvidenceError.gitCommandFailed
        }
        return value
    }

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

        let embeddedCommit = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPCandidateSourceCommit") as? String)
        let embeddedRunID = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPEvidenceRunID") as? String)
        XCTAssertEqual(embeddedCommit, candidateCommit)
        XCTAssertEqual(embeddedRunID, evidenceRunID)

        // #filePath points to the test source compiled into this bundle, not a
        // caller-supplied repository path. Check its Git state during XCTest.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
        let observedRoot = try gitOutput(["rev-parse", "--show-toplevel"], sourceRoot: sourceRoot)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceCommit = try gitOutput(["rev-parse", "HEAD"], sourceRoot: sourceRoot)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceStatus = try gitOutput(["status", "--porcelain", "--untracked-files=all"],
                                         sourceRoot: sourceRoot)
        let sourceTreeClean = sourceStatus.isEmpty
        guard observedRoot == sourceRoot.path,
              sourceCommit == candidateCommit,
              sourceTreeClean else {
            XCTFail("Full XCTest source checkout must match the clean candidate at test time")
            return
        }

        let record: [String: Any] = [
            "schemaVersion": 2,
            "candidateCommit": candidateCommit,
            "sourceCommit": sourceCommit,
            "sourceTreeClean": sourceTreeClean,
            "evidenceRunID": evidenceRunID,
        ]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Full XCTest source evidence"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
