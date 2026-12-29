import CryptoKit
import XCTest
@testable import CloudyCore

final class UpdateTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private var pub: String { key.publicKey.rawRepresentation.base64EncodedString() }
    private let info = UpdateInfo(version: "0.3.0", url: URL(string: "https://cloudy.essam.biz/download/Cloudy-0.3.0.zip")!, sha256: "ab", size: 5, notes: ["Faster"], minOS: "26.0")

    func testReadsWhatWeSigned() throws { XCTAssertEqual(try UpdateFeed.read(UpdateFeed.sign(info, privateKey: key), publicKey: pub), info) }
    func testRefusesFakes() throws {
        let good = try UpdateFeed.sign(info, privateKey: key)
        XCTAssertThrowsError(try UpdateFeed.read(UpdateFeed.sign(info, privateKey: .init()), publicKey: pub))
        var s = try JSONDecoder().decode(UpdateFeed.Signed.self, from: good)
        s.payload = Data(String(decoding: s.payload, as: UTF8.self).replacingOccurrences(of: "0.3.0", with: "9.9.9").utf8)
        XCTAssertThrowsError(try UpdateFeed.read(JSONEncoder().encode(s), publicKey: pub))
        XCTAssertThrowsError(try UpdateFeed.read(Data("<html>".utf8), publicKey: pub))
        var plain = info; plain.url = URL(string: "http://cloudy.essam.biz/x.zip")!
        XCTAssertThrowsError(try UpdateFeed.read(UpdateFeed.sign(plain, privateKey: key), publicKey: pub))
    }
    func testVersions() {
        for (a, b) in [("0.2.0", "0.1.0"), ("0.10", "0.9.9"), ("1.0", "0.99.9"), ("0.2.1", "0.2")] { XCTAssertTrue(UpdateFeed.isNewer(a, than: b)); XCTAssertFalse(UpdateFeed.isNewer(b, than: a)) }
        for (a, b) in [("0.2", "0.2.0"), ("0.1", "0.2"), ("abc", "0.1"), ("", "0.1"), ("1..2", "0.1")] { XCTAssertFalse(UpdateFeed.isNewer(a, than: b), a) }
    }
    func testWontTouchACopyItCant() {
        for p in ["/Volumes/Cloudy/Cloudy.app", "/private/var/folders/x/AppTranslocation/A/d/Cloudy.app", "/usr/bin"] {
            XCTAssertNotNil(UpdateInstaller(app: URL(fileURLWithPath: p), bundleID: "x", support: URL(fileURLWithPath: "/tmp")).obstacle, p)
        }
    }
}
