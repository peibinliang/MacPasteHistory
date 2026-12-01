import CryptoKit
import Foundation

guard CommandLine.arguments.count == 4 else {
    fputs("Usage: verify-sparkle-ed-signature.swift ARCHIVE PUBLIC_KEY SIGNATURE\n", stderr)
    exit(2)
}

let archiveURL = URL(fileURLWithPath: CommandLine.arguments[1])
guard
    let publicKeyData = Data(base64Encoded: CommandLine.arguments[2]),
    publicKeyData.count == 32,
    let signatureData = Data(base64Encoded: CommandLine.arguments[3]),
    signatureData.count == 64
else {
    fputs("Invalid Ed25519 public key or signature encoding.\n", stderr)
    exit(1)
}

do {
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
    let archiveData = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
    guard publicKey.isValidSignature(signatureData, for: archiveData) else {
        fputs("Ed25519 signature does not match archive bytes and public key.\n", stderr)
        exit(1)
    }
    print("Ed25519 archive signature verified")
} catch {
    fputs("Unable to verify Ed25519 archive signature.\n", stderr)
    exit(1)
}
