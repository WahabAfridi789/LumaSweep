// Run on the release Mac with xcrun swift Scripts/SignUpdate.swift.
import Foundation
import CryptoKit
import Darwin

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
typealias Signer = Curve25519.Signing.PrivateKey
// Stored only on the maintainer's machine. Never create a replacement implicitly.
func key(create: Bool) throws -> Signer {
    let path = ".git/lumasweep-updates.ed25519"
    if create {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if fd >= 0 {
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: Signer().rawRepresentation)
            try file.synchronize()
            try file.close()
        } else if errno != EEXIST { fail("Cannot create release key in .git (\(errno)).") }
    }
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { fail("Missing local release key. Restore from backup.") }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o600,
          info.st_mode & S_IFMT == S_IFREG, info.st_size == 32, info.st_nlink == 1 else {
        fail("Expected a private release key owned by this user with mode 0600.")
    }
    return try Signer(rawRepresentation: file.readToEnd() ?? Data())
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["initialize"] {
    print(try key(create: true).publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}
guard args.count == 4, ["sign","verify"].contains(args[0]),
      let publicData = Data(base64Encoded: args[3]) else {
    fail("Usage: SignUpdate.swift initialize | sign|verify VERSION DMG PINNED_PUBLIC_KEY")
}
let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: publicData)
let dmg = URL(fileURLWithPath: args[2])
let signature = dmg.appendingPathExtension("sig")
let name = "LumaSweep-\(args[1])-arm64.dmg"
guard dmg.lastPathComponent == name else { fail("Unexpected release filename.") }
let bytes = try Data(contentsOf: dmg, options: .mappedIfSafe)
let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
let message = Data("LumaSweep\n\(args[1])\n\(name)\n\(bytes.count)\n\(digest)\n".utf8)
if args[0] == "sign" {
    let signer = try key(create: false)
    guard signer.publicKey.rawRepresentation == publicData else { fail("Signing key mismatch.") }
    try signer.signature(for: message).write(to: signature, options: .withoutOverwriting)
}
let saved = try Data(contentsOf: signature)
guard verifier.isValidSignature(saved, for: message) else { fail("Invalid release signature.") }
print("Verified \(name) SHA-256 \(digest)")
