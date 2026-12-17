// Signs an update archive with the Ed25519 update key, writing <zip>.sig.
// Usage: HEADROOM_UPDATE_KEY=<base64> swift Scripts/sign-update.swift <zip> <Info.plist>
// With no arguments, prints only the base64 public key for Info.plist.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard let text = ProcessInfo.processInfo.environment["HEADROOM_UPDATE_KEY"],
      let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
else {
    fail("HEADROOM_UPDATE_KEY is missing or not a valid Ed25519 private key.")
}

let publicKey = key.publicKey.rawRepresentation.base64EncodedString()

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print(publicKey)
    exit(0)
}

let zipPath = arguments[1]
let plistPath = arguments[2]

guard NSDictionary(contentsOfFile: plistPath)?["HeadroomUpdateKey"] as? String == publicKey else {
    fail("Key does not match HeadroomUpdateKey in \(plistPath).")
}

let archiveData = try Data(contentsOf: URL(filePath: zipPath))
let signature = try key.signature(for: archiveData)
try Data(signature.base64EncodedString().utf8).write(to: URL(filePath: zipPath + ".sig"))
print("Signed \(zipPath)")
