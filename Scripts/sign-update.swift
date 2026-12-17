// Signs an update archive with the Ed25519 update key, writing <zip>.sig.
// Usage: <base64 private key on stdin> | swift Scripts/sign-update.swift <zip> <Info.plist>
// With no arguments, prints only the base64 public key for Info.plist.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

// stdin, not the environment, so other processes can't read the key from ours.
guard let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8),
      let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
else {
    fail("No valid Ed25519 private key on stdin.")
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
