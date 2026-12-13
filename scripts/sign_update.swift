import CryptoKit
import Darwin
import Foundation

private let usage = """
Usage:
  swift scripts/sign_update.swift new-key /private/path/update-key
  swift scripts/sign_update.swift public-key /private/path/update-key
  swift scripts/sign_update.swift manifest KEY DMG APP URL CHANNEL EXPIRES OUTPUT
"""
private let maxArchiveBytes = 32 * 1024 * 1024

enum SigningToolError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self {
        case let .invalid(message): return message
        }
    }
}

func openPrivateKey(_ path: String, create: Bool = false) throws -> FileHandle {
    let flags = (create ? O_WRONLY | O_CREAT | O_EXCL : O_RDONLY) | O_NOFOLLOW | O_CLOEXEC
    let fd = Darwin.open(path, flags, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { throw SigningToolError.invalid("Cannot open the signing key file.") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
          (info.st_mode & 0o077) == 0, info.st_uid == getuid() else {
        throw SigningToolError.invalid("The key must be a regular file owned by you with permissions 0600.")
    }
    return handle
}

func readKey(_ path: String) throws -> Curve25519.Signing.PrivateKey {
    let file = try openPrivateKey(path)
    defer { try? file.close() }
    guard let raw = try file.read(upToCount: 33), raw.count == 32 else {
        throw SigningToolError.invalid("Invalid Ed25519 key file.")
    }
    return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments.first {
    case "new-key" where arguments.count == 2:
        let key = Curve25519.Signing.PrivateKey()
        let file = try openPrivateKey(arguments[1], create: true)
        try file.write(contentsOf: key.rawRepresentation)
        try file.close()
        print(key.publicKey.rawRepresentation.base64EncodedString())
    case "public-key" where arguments.count == 2:
        print(try readKey(arguments[1]).publicKey.rawRepresentation.base64EncodedString())
    case "manifest" where arguments.count == 8:
        let key = try readKey(arguments[1])
        let archive = try FileHandle(forReadingFrom: URL(fileURLWithPath: arguments[2]))
        guard let bytes = try archive.read(upToCount: maxArchiveBytes + 1),
              !bytes.isEmpty, bytes.count <= maxArchiveBytes else {
            throw SigningToolError.invalid("The DMG size is outside the updater limit.")
        }
        let app = URL(fileURLWithPath: arguments[3])
        let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              let buildText = info["CFBundleVersion"] as? String, let build = Int(buildText),
              (1...999_999_999).contains(build), String(build) == buildText,
              let version = info["CFBundleShortVersionString"] as? String,
              let minimumVersion = info["LSMinimumSystemVersion"] as? String else {
            throw SigningToolError.invalid("The app has incomplete release metadata.")
        }
        guard let embeddedKey = info["WLUpdatePublicKey"] as? String,
              embeddedKey == key.publicKey.rawRepresentation.base64EncodedString() else {
            throw SigningToolError.invalid("The app's WLUpdatePublicKey must match the manifest signing key.")
        }
        let timestamp = ISO8601DateFormatter()
        guard let expiration = timestamp.date(from: arguments[6]), expiration > Date(),
              timestamp.string(from: expiration) == arguments[6] else {
            throw SigningToolError.invalid("Use a future UTC expiry in YYYY-MM-DDTHH:MM:SSZ format.")
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let payload = try JSONSerialization.data(withJSONObject: [
            "schema": 1, "bundleID": bundleID, "channel": arguments[5], "build": build,
            "version": version, "minimumSystemVersion": minimumVersion,
            "archiveURL": arguments[4], "archiveBytes": bytes.count, "sha256": digest,
            "expires": arguments[6]
        ], options: [.sortedKeys])
        let envelope = try JSONSerialization.data(withJSONObject: [
            "payload": payload.base64EncodedString(),
            "signature": try key.signature(for: payload).base64EncodedString()
        ], options: [.prettyPrinted, .sortedKeys])
        try envelope.write(to: URL(fileURLWithPath: arguments[7]), options: [.atomic])
    default:
        throw SigningToolError.invalid(usage)
    }
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(EXIT_FAILURE)
}
