import CryptoKit
import Foundation
import XCTest

final class SupportedMacOSEvidenceTests: XCTestCase {
    func testSupportedMacOSEvidence_isBoundToHostAndCandidate() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let candidateCommit = environment["MACPASTE_SUPPORTED_MACOS_CANDIDATE_COMMIT"],
              let evidenceRunID = environment["MACPASTE_SUPPORTED_MACOS_EVIDENCE_RUN_ID"],
              let runner = environment["MACPASTE_SUPPORTED_MACOS_RUNNER"],
              let rawPath = environment["MACPASTE_SUPPORTED_MACOS_SW_VERS_OUTPUT"] else {
            throw XCTSkip("Supported-macOS evidence is emitted only by the manual matrix workflow.")
        }

        XCTAssertEqual(candidateCommit.count, 40)
        let sourceCommit = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPCandidateSourceCommit") as? String)
        XCTAssertEqual(sourceCommit, candidateCommit, "Test host must embed its checked-out source commit.")
        let embeddedRunID = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "MPEvidenceRunID") as? String)
        XCTAssertEqual(embeddedRunID, evidenceRunID, "Test host must embed its evidence run ID.")

        let retainedRaw = try Data(contentsOf: URL(fileURLWithPath: rawPath))
        let liveRaw = try commandData("/usr/bin/sw_vers")
        XCTAssertEqual(retainedRaw, liveRaw, "Retained sw_vers output must come from this test host.")
        let architecture = try commandOutput("/usr/bin/uname", arguments: ["-m"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(architecture, "arm64")
        let rawText = try XCTUnwrap(String(data: retainedRaw, encoding: .utf8))
        let productVersion = try XCTUnwrap(rawText.split(separator: "\n")
            .first(where: { $0.hasPrefix("ProductVersion:") })?
            .split(separator: ":", maxSplits: 1).last?
            .trimmingCharacters(in: .whitespacesAndNewlines))
        let runnerVersion = try XCTUnwrap(runner.split(separator: "-", maxSplits: 1).last)
        XCTAssertTrue(productVersion.hasPrefix("\(runnerVersion)."))

        let rawDigest = SHA256.hash(data: retainedRaw)
            .map { String(format: "%02x", $0) }
            .joined()
        let record: [String: Any] = [
            "schemaVersion": 1,
            "candidateCommit": candidateCommit,
            "sourceCommit": sourceCommit,
            "evidenceRunID": evidenceRunID,
            "runner": runner,
            "hostname": ProcessInfo.processInfo.hostName,
            "architecture": architecture,
            "swVersOutput": rawText,
            "swVersOutputSha256": rawDigest
        ]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Supported macOS host evidence"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func commandData(_ executable: String, arguments: [String] = []) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errorText = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NSError(
                domain: "SupportedMacOSEvidenceTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Host identity command failed: \(executable) \(errorText)"]
            )
        }
        return data
    }

    private func commandOutput(_ executable: String, arguments: [String] = []) throws -> String {
        let data = try commandData(executable, arguments: arguments)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}
