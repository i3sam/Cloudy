// Signs an update so Cloudy will accept it. Called by release.sh, together with Sources/CloudyCore/Update.swift.
import CryptoKit
import Foundation

let a = CommandLine.arguments
let home = FileManager.default.homeDirectoryForCurrentUser
let text = try String(contentsOf: home.appendingPathComponent(".cloudy-release/update-key"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: text)!)
// The key has to match the one inside the app, or nobody could install this.
let app = try String(contentsOfFile: "Sources/Cloudy/Updater.swift", encoding: .utf8)
let pub = key.publicKey.rawRepresentation.base64EncodedString()
guard app.contains("publicKey = \"\(pub)\"") else { print("This key doesn't match the app's"); exit(1) }
let zip = try Data(contentsOf: URL(fileURLWithPath: a[2]))
let info = UpdateInfo(version: a[1], url: URL(string: "https://cloudy.essam.biz/download/Cloudy-\(a[1]).zip")!,
                      sha256: SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined(), size: zip.count, notes: Array(a[4...]), minOS: "26.0")
let out = try UpdateFeed.sign(info, privateKey: key)
_ = try UpdateFeed.read(out, publicKey: pub)
try out.write(to: URL(fileURLWithPath: a[3]))
print("Signed Cloudy \(a[1]), \(zip.count / 1_000_000) MB")
