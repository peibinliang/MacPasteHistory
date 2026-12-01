import CryptoKit
import Foundation
import XCTest

final class V11CleanupOwnershipEvidenceTests: XCTestCase {
    func testUpgradeEvidenceCleanupRace_rejectsReplacementStage() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("macpaste-cleanup-race-\(UUID().uuidString)", isDirectory: true)
        let stage = root.appendingPathComponent(".macpastehistory-v11-evidence.stage", isDirectory: true)
        let ownedPath = root.appendingPathComponent(".macpastehistory-v11-evidence.owned-moved", isDirectory: true)
        let ownedMarker = stage.appendingPathComponent("owned-marker.txt")
        let replacementMarker = stage.appendingPathComponent("replacement-marker.txt")
        try fileManager.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data("synthetic owned stage".utf8).write(to: ownedMarker)

        let attributes = try fileManager.attributesOfItem(atPath: stage.path)
        let device = try XCTUnwrap(attributes[.systemNumber] as? NSNumber).uint64Value
        let inode = try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
        let expectedIdentity = "\(device):\(inode)"
        let marker = Data("synthetic replacement stage \(UUID().uuidString)".utf8)
        let markerDigest = SHA256.hash(data: marker).map { String(format: "%02x", $0) }.joined()

        try fileManager.moveItem(at: stage, to: ownedPath)
        try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        try marker.write(to: replacementMarker)

        let rejected = try runCleanup(path: stage, expectedIdentity: expectedIdentity)
        XCTAssertNotEqual(rejected.status, 0, "Replacement stage must be rejected")
        XCTAssertTrue(fileManager.fileExists(atPath: ownedPath.path), "Owned moved directory must remain")
        XCTAssertEqual(try Data(contentsOf: replacementMarker), marker, "Replacement marker must survive")
        XCTAssertTrue(fileManager.fileExists(atPath: ownedPath.appendingPathComponent("owned-marker.txt").path))

        let removed = try runCleanup(path: ownedPath, expectedIdentity: expectedIdentity)
        XCTAssertEqual(removed.status, 0, "Only the original owned directory may be removed: \(removed.error)")
        XCTAssertFalse(fileManager.fileExists(atPath: ownedPath.path))
        XCTAssertEqual(try Data(contentsOf: replacementMarker), marker)
        guard rejected.status != 0, removed.status == 0,
              fileManager.fileExists(atPath: ownedPath.path) == false,
              try Data(contentsOf: replacementMarker) == marker else {
            return
        }

        try attachEvidence(
            stage: stage,
            device: device,
            inode: inode,
            markerDigest: markerDigest
        )
    }

    private func runCleanup(path: URL, expectedIdentity: String) throws -> (status: Int32, error: String) {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/cleanup-owned-directory.py")
        let developerDirectory = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
            ?? "/Applications/Xcode.app/Contents/Developer"
        let python = URL(fileURLWithPath: developerDirectory)
            .appendingPathComponent("Library/Frameworks/Python3.framework/Versions/Current/bin/python3")
        let process = Process()
        process.executableURL = python
        process.arguments = [script.path, path.path, expectedIdentity]
        process.standardOutput = Pipe()
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(decoding: errorData, as: UTF8.self))
    }

    private func attachEvidence(stage: URL, device: UInt64, inode: UInt64, markerDigest: String) throws {
        let environment = ProcessInfo.processInfo.environment
        let runID = environment["MACPASTE_UPGRADE_EVIDENCE_RUN_ID"]
            ?? environment["MACPASTE_HISTORY_UPGRADE_EVIDENCE_RUN_ID"]
            ?? Bundle(for: Self.self).object(forInfoDictionaryKey: "MACPASTEUpgradeEvidenceRunID") as? String
        let candidateCommit = environment["MACPASTE_UPGRADE_EVIDENCE_COMMIT"]
            ?? environment["MACPASTE_HISTORY_CANDIDATE_COMMIT"]
            ?? Bundle(for: Self.self).object(forInfoDictionaryKey: "MACPASTEUpgradeEvidenceCommit") as? String
        let isEvidenceCollection = environment.keys.contains { key in
            key.hasPrefix("MACPASTE_UPGRADE_EVIDENCE_") || key == "MACPASTE_HISTORY_CANDIDATE_COMMIT"
                || key == "MACPASTE_HISTORY_UPGRADE_EVIDENCE_RUN_ID"
        }
        if isEvidenceCollection {
            guard let runID, runID.isEmpty == false,
                  let candidateCommit,
                  candidateCommit.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
                throw NSError(
                    domain: "V11CleanupOwnershipEvidenceTests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Evidence collection requires a run ID and 40-hex candidate commit"]
                )
            }
        }
        let fields: [String: Any] = [
            "testIdentifier": "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()",
            "candidateCommit": candidateCommit ?? "standalone-unbound",
            "evidenceRunID": runID ?? "standalone-unbound",
            "stagePath": stage.path,
            "stageDevice": device,
            "createdInode": inode,
            "removedOnlyOwnedPath": true,
            "replacementRejected": true,
            "replacementFixtureSha256": markerDigest,
            "owner": "V11CleanupOwnershipEvidenceTests"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.apple.property-list")
        attachment.name = "cleanup-race.plist"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
