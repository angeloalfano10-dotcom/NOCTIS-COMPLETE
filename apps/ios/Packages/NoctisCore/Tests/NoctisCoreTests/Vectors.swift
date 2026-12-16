import Foundation
import XCTest
@testable import NoctisCore

/// test-vectors.json, made with the real bridge (server/noctis_bridge.py). The app has to match it byte for byte
/// before anything touches the network.
struct Vectors {
    struct Box {
        let iv: Data
        let aad: String
        let plaintext: String
        let boxBase64: String
    }

    let code: String
    let pairTopic: String
    let nonce: String
    let appPrivate: Data
    let appPublicDER: Data
    let bridgePrivate: Data
    let bridgePublicDER: Data
    let sharedSecret: Data
    let channelKey: Data
    let pairReply: Box
    let request: Box
    let reply: Box

    static let shared: Vectors = {
        let url = Bundle.module.url(forResource: "test-vectors", withExtension: "json", subdirectory: "Resources")
            ?? Bundle.module.url(forResource: "test-vectors", withExtension: "json")!
        let j = JSON.parse(try! Data(contentsOf: url))!
        func box(_ k: String) -> Box {
            Box(iv: Data(hex: j[k]["iv_hex"].stringValue)!, aad: j[k]["aad"].stringValue,
                plaintext: j[k]["plaintext"].stringValue, boxBase64: j[k]["box_base64"].stringValue)
        }
        return Vectors(
            code: j["pair_topic"]["code"].stringValue, pairTopic: j["pair_topic"]["topic"].stringValue,
            nonce: j["nonce"].stringValue,
            appPrivate: Data(hex: j["app_private_key_raw_hex"].stringValue)!,
            appPublicDER: Data(base64Encoded: j["app_public_key_spki_der_base64"].stringValue)!,
            bridgePrivate: Data(hex: j["bridge_private_key_raw_hex"].stringValue)!,
            bridgePublicDER: Data(base64Encoded: j["bridge_public_key_spki_der_base64"].stringValue)!,
            sharedSecret: Data(hex: j["ecdh_shared_secret_hex"].stringValue)!,
            channelKey: Data(hex: j["channel_key_hex"].stringValue)!,
            pairReply: box("pair_reply_box"), request: box("request_box"), reply: box("reply_box"))
    }()
}

final class VectorTests: XCTestCase {
    let v = Vectors.shared

    func testPairTopicFromCode() {
        XCTAssertEqual(Topics.pair(code: v.code), v.pairTopic)
    }

    func testAppPublicKeyIsTheVectorsDER() throws {
        let kp = try AppKeyPair(rawRepresentation: v.appPrivate)
        XCTAssertEqual(kp.publicDER, v.appPublicDER)
    }

    func testSharedSecret() throws {
        let kp = try AppKeyPair(rawRepresentation: v.appPrivate)
        XCTAssertEqual(try Seal.sharedSecret(mine: kp, theirDER: v.bridgePublicDER), v.sharedSecret)
        // and from the bridge's side, the same secret
        let bridge = try AppKeyPair(rawRepresentation: v.bridgePrivate)
        XCTAssertEqual(try Seal.sharedSecret(mine: bridge, theirDER: v.appPublicDER), v.sharedSecret)
    }

    func testChannelKey() throws {
        let kp = try AppKeyPair(rawRepresentation: v.appPrivate)
        XCTAssertEqual(try Seal.deriveKey(mine: kp, theirDER: v.bridgePublicDER, nonce: v.nonce), v.channelKey)
    }

    func testOpensTheThreeBoxes() {
        XCTAssertEqual(Seal.open(key: v.channelKey, box: v.pairReply.boxBase64, aad: v.pairReply.aad), v.pairReply.plaintext)
        XCTAssertEqual(Seal.open(key: v.channelKey, box: v.request.boxBase64, aad: v.request.aad), v.request.plaintext)
        XCTAssertEqual(Seal.open(key: v.channelKey, box: v.reply.boxBase64, aad: v.reply.aad), v.reply.plaintext)
    }

    func testSealingWithTheVectorsIVGivesTheVectorsBoxes() throws {
        for b in [v.pairReply, v.request, v.reply] {
            XCTAssertEqual(try Seal.seal(key: v.channelKey, plain: b.plaintext, aad: b.aad, iv: b.iv), b.boxBase64)
        }
    }

    func testWrongAssociatedDataFails() {
        // the same box under another topic, or another purpose, must not open
        XCTAssertNil(Seal.open(key: v.channelKey, box: v.request.boxBase64, aad: v.reply.aad))
        XCTAssertNil(Seal.open(key: v.channelKey, box: v.reply.boxBase64, aad: v.request.aad))
        XCTAssertNil(Seal.open(key: v.channelKey, box: v.pairReply.boxBase64, aad: "pair:ffffffffffffffffffffffff"))
        XCTAssertNil(Seal.open(key: v.channelKey, box: v.pairReply.boxBase64, aad: ""))
    }

    func testWrongKeyOrDamagedBoxFails() {
        var other = v.channelKey
        other[0] ^= 1
        XCTAssertNil(Seal.open(key: other, box: v.request.boxBase64, aad: v.request.aad))
        var raw = Data(base64Encoded: v.request.boxBase64)!
        raw[raw.count - 1] ^= 1
        XCTAssertNil(Seal.open(key: v.channelKey, box: raw.base64EncodedString(), aad: v.request.aad))
        XCTAssertNil(Seal.open(key: v.channelKey, box: "not base64 at all", aad: v.request.aad))
        XCTAssertNil(Seal.open(key: v.channelKey, box: "", aad: v.request.aad))
        XCTAssertNil(Seal.open(key: v.channelKey, box: Data(count: 20).base64EncodedString(), aad: v.request.aad))
    }

    func testRoundTripWithARandomIV() throws {
        let a = try Seal.seal(key: v.channelKey, plain: "Café, 21:14 ☾", aad: "topic")
        let b = try Seal.seal(key: v.channelKey, plain: "Café, 21:14 ☾", aad: "topic")
        XCTAssertNotEqual(a, b, "every box has its own IV")
        XCTAssertEqual(Seal.open(key: v.channelKey, box: a, aad: "topic"), "Café, 21:14 ☾")
        XCTAssertEqual(Seal.open(key: v.channelKey, box: b, aad: "topic"), "Café, 21:14 ☾")
    }

    func testAFreshKeyPairAgreesWithItsPeer() throws {
        let a = AppKeyPair(), b = AppKeyPair()
        let nonce = Topics.nonce()
        XCTAssertEqual(try Seal.deriveKey(mine: a, theirDER: b.publicDER, nonce: nonce),
                       try Seal.deriveKey(mine: b, theirDER: a.publicDER, nonce: nonce))
        XCTAssertNotEqual(try Seal.deriveKey(mine: a, theirDER: b.publicDER, nonce: nonce),
                          try Seal.deriveKey(mine: a, theirDER: b.publicDER, nonce: Topics.nonce()))
    }

    func testRejectsAPublicKeyThatIsNotP256() {
        let kp = AppKeyPair()
        XCTAssertThrowsError(try Seal.deriveKey(mine: kp, theirDER: Data([1, 2, 3]), nonce: "x"))
    }

    func testNonceAndChannelShapes() {
        let n = Topics.nonce()
        XCTAssertEqual(n.count, 24)
        XCTAssertTrue(n.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertNotEqual(n, Topics.nonce())
        XCTAssertTrue(Topics.isPlausibleChannel("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(Topics.isPlausibleChannel("../x"))
        XCTAssertFalse(Topics.isPlausibleChannel("abc"))
        XCTAssertFalse(Topics.isPlausibleChannel("a/b/c/d/e/f/g/h"))
        XCTAssertEqual(Topics.up(channel: "c"), "noctis-app-c-up")
        XCTAssertEqual(Topics.down(channel: "c"), "noctis-app-c-dn")
    }
}

final class JSONTests: XCTestCase {
    func testReadsLeniently() {
        let j = JSON.parse(#"{"a":"x","b":true,"c":3,"d":[1,2],"e":null,"f":{"g":"h"}}"#)!
        XCTAssertEqual(j["a"].stringValue, "x")
        XCTAssertEqual(j["b"].boolValue, true)
        XCTAssertEqual(j["c"].int, 3)
        XCTAssertEqual(j["d"].arrayValue.count, 2)
        XCTAssertEqual(j["d"][1].int, 2)
        XCTAssertTrue(j["e"].isNull)
        XCTAssertEqual(j["f"]["g"].stringValue, "h")
        // wrong or missing things are empty, never a crash
        XCTAssertEqual(j["missing"].stringValue, "")
        XCTAssertEqual(j["a"].boolValue, false)
        XCTAssertEqual(j["b"].stringValue, "")
        XCTAssertEqual(j["d"][9], .null)
        XCTAssertEqual(j["a"]["deeper"]["still"].stringValue, "")
        XCTAssertNil(j["a"].int)
    }

    func testWritesCompactSortedText() {
        let j: JSON = ["id": "r1", "op": "hello", "args": [:], "n": 3, "ok": true, "list": [1, "a", .null]]
        XCTAssertEqual(j.text, #"{"args":{},"id":"r1","list":[1,"a",null],"n":3,"ok":true,"op":"hello"}"#)
    }

    func testUnicodeAndSlashes() {
        let j: JSON = ["t": "Café ☾ a/b \"q\" \n"]
        let back = JSON.parse(j.text)!
        XCTAssertEqual(back["t"].stringValue, "Café ☾ a/b \"q\" \n")
        XCTAssertTrue(j.text.contains("a/b"), "slashes are not escaped")
        XCTAssertEqual(JSON.parse(#"{"s":"é🌙"}"#)!["s"].stringValue, "é🌙")
    }

    func testNotJSON() {
        XCTAssertNil(JSON.parse("nope"))
        XCTAssertNil(JSON.parse(""))
    }

    func testPythonStyleSpacingParses() {
        // the bridge writes `{"channel": "…", "board": "NOCTIS"}` with spaces
        let j = JSON.parse(#"{"channel": "0123456789abcdef0123456789abcdef", "board": "NOCTIS"}"#)!
        XCTAssertEqual(j["board"].stringValue, "NOCTIS")
    }

    func testHexRoundTrip() {
        XCTAssertEqual(Data(hex: "00ff10")?.hex, "00ff10")
        XCTAssertEqual(Data(hex: "00FF10")?.hex, "00ff10")
        XCTAssertNil(Data(hex: "0"))
        XCTAssertNil(Data(hex: "zz"))
    }
}
