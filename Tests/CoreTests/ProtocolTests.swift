import XCTest
@testable import ScrcpyCore
import Security

final class ProtocolTests: XCTestCase {
    func testAdbPacketRoundTripAndCorruption() throws {
        let packet = AdbPacket("WRTE", 1, 2, Data([1,2,255])), bytes = packet.encoded()
        let decoded = try AdbPacket.decode(header: bytes.prefix(24), payload: bytes.suffix(3))
        XCTAssertEqual(decoded.arg1, 2); XCTAssertEqual(decoded.payload, Data([1,2,255]))
        XCTAssertThrowsError(try AdbPacket.decode(header: bytes.prefix(24), payload: Data([1,2,0])))
        var badMagic = Data(bytes.prefix(24)); badMagic[20] ^= 1
        XCTAssertThrowsError(try AdbPacket.decode(header: badMagic, payload: bytes.suffix(3)))
        XCTAssertThrowsError(try AdbPacket.decode(header: bytes.prefix(24), payload: Data([1,2])))
    }
    func testAdbPacketAcceptsOmittedChecksum() throws {
        // altdb and adbd with A_VERSION_SKIP_CHECKSUM send data_check = 0; AOSP adb never verifies it.
        var header = Data(AdbPacket("CNXN", 0x01000001, 4096, Data("device::\0".utf8)).encoded().prefix(24))
        header.replaceSubrange(16..<20, with: Data(count: 4))
        let decoded = try AdbPacket.decode(header: header, payload: Data("device::\0".utf8))
        XCTAssertEqual(decoded.command, AdbPacket.code("CNXN")); XCTAssertEqual(decoded.arg1, 4096)
    }
    func testForwardHandshake() throws {
        let stream = AdbStream(id: 1, connection: nil)
        XCTAssertThrowsError(try stream.readForwardHandshake(timeout: 0.01))
        stream.enqueue(Data([0, 42]))
        XCTAssertTrue(try stream.readForwardHandshake(timeout: 1))
        XCTAssertEqual(try stream.read(1), Data([42]))
        stream.enqueue(Data([1]))
        XCTAssertThrowsError(try stream.readForwardHandshake(timeout: 1))
        stream.close()
        XCTAssertFalse(try stream.readForwardHandshake(timeout: 1))
        XCTAssertThrowsError(try stream.flush())
    }

    func testControlBatchPreservesTouchSequenceAcrossAcknowledgements() throws {
        var batch = ControlBatch(), expected = Data(), sent = Data()
        for i in 0...121 {
            let message = Control.touch(action: i == 0 ? 0 : i == 121 ? 1 : 2, pointer: 7,
                                        x: i, y: 20, width: 1080, height: 2340, pressure: 1)
            expected.append(message)
            XCTAssertEqual(try batch.append(message), i % 5 == 0)
            if i % 5 == 4 { sent.append(batch.take()) }
        }
        sent.append(batch.take())
        XCTAssertEqual(sent, expected)
        for _ in 0..<256 { _ = try batch.append(Data([5])) }
        XCTAssertThrowsError(try batch.append(Data([5])))
        XCTAssertEqual(batch.take().count, 256)
        XCTAssertTrue(try batch.append(Data([5])))
    }

    func testTouchWireFormat() {
        let bytes = Control.touch(action: 0, pointer: 42, x: 10, y: 20, width: 1080, height: 2340, pressure: 1)
        XCTAssertEqual(bytes.count, 32); XCTAssertEqual(bytes.uint64BE(2), 42); XCTAssertEqual(bytes.uint32BE(10), 10)
        XCTAssertEqual(bytes.uint16BE(18), 1080); XCTAssertEqual(bytes.uint16BE(22), 65535)
    }
    func testDisplayPowerUsesBooleanNotLegacyPowerMode() {
        XCTAssertEqual(Control.displayPower(false), Data([10,0]))
        XCTAssertEqual(Control.displayPower(true), Data([10,1]))
    }
    func testWakeAndPowerKeyClearForcedDisplayOffBeforeKeyEvents() {
        for (bytes, code) in [(Control.wakeDisplay(), UInt32(224)), (Control.powerKey(), UInt32(26))] {
            XCTAssertEqual(bytes.count, 30)
            XCTAssertEqual(bytes.prefix(2), Data([10,1]))
            XCTAssertEqual(bytes[2], 0); XCTAssertEqual(bytes[3], 0)
            XCTAssertEqual(bytes.uint32BE(4), code)
            XCTAssertEqual(bytes[16], 0); XCTAssertEqual(bytes[17], 1)
            XCTAssertEqual(bytes.uint32BE(18), code)
        }
    }
    func testChordModifierReleaseOrder() {
        let bytes = Control.chord(36, meta: 0x33053)
        XCTAssertEqual(bytes.count, 14 * 10)
        XCTAssertEqual(bytes.uint32BE(2), 113)
        XCTAssertEqual(bytes.uint32BE(14 * 6 + 2), 117)
        XCTAssertEqual(bytes[14 * 9 + 1], 1)
    }
    func testClipboardByteLimit() throws {
        let text = String(repeating: "你", count: 21845)
        XCTAssertEqual(try Control.paste(text).uint32BE(10), 65535)
        XCTAssertThrowsError(try Control.paste(text + "你"))
    }
    func testAnnexBAndLengthPrefix() {
        let units = AnnexB.units(Data([0,0,0,1,0x67,1,2,0,0,1,0x68,3]))
        XCTAssertEqual(units, [Data([0x67,1,2]), Data([0x68,3])]); XCTAssertEqual(AnnexB.lengthPrefixed(units).uint32BE(), 3)
    }
    func testKeyMapping() {
        XCTAssertEqual(KeyStroke.character("A")?.code, 29); XCTAssertEqual(KeyStroke.character("A")?.meta, 0x41)
        XCTAssertEqual(KeyStroke.character("@")?.code, 9); XCTAssertEqual(KeyStroke.character("@")?.meta, 0x41)
        XCTAssertEqual(KeyStroke.character("0")?.code, 7); XCTAssertNil(KeyStroke.character("你"))
    }
    func testProfileValidation() throws {
        var profile = Profile(); XCTAssertThrowsError(try profile.validate()); profile.host = "device.example"; try profile.validate()
        profile.port = 65536; XCTAssertThrowsError(try profile.validate())
    }
    func testOldProfileDefaults() throws {
        let value = try JSONDecoder().decode(Profile.self, from: Data(#"{"host":"device.example","port":5555}"#.utf8))
        XCTAssertFalse(value.forwardMic); XCTAssertTrue(value.forwardAudio); XCTAssertTrue(value.showNavigation); XCTAssertTrue(value.edgeGestures)
    }
    func testAndroidPublicKeyAndSignature() throws {
        let identity = try AdbIdentity(persistent: false), publicBytes = try identity.adbPublicKey()
        let base64 = String(decoding: publicBytes, as: UTF8.self).split(separator: " ")[0]
        let structure = try XCTUnwrap(Data(base64Encoded: String(base64)))
        XCTAssertEqual(structure.count, 524); XCTAssertEqual(structure.uint32LE(), 64); XCTAssertEqual(structure.uint32LE(520), 65537)
        XCTAssertEqual(structure.uint32LE(4) &* structure.uint32LE(8), UInt32.max)
        let digest = Data(repeating: 0x42, count: 20), signature = try identity.sign(digest)
        var error: Unmanaged<CFError>?
        XCTAssertTrue(SecKeyVerifySignature(identity.publicKey, .rsaSignatureDigestPKCS1v15SHA1, digest as CFData, signature as CFData, &error))
        XCTAssertThrowsError(try identity.sign(Data(repeating: 0, count: 21)))
    }
    func testPairingQRChallengeAndFreshSecrets() throws {
        let a=try PairingChallenge(), b=try PairingChallenge()
        XCTAssertTrue(a.serviceName.hasPrefix("studio-"))
        XCTAssertTrue(a.qrPayload.hasPrefix("WIFI:T:ADB;S:studio-")); XCTAssertTrue(a.qrPayload.hasSuffix(";;"))
        XCTAssertFalse(a.password.contains(";")); XCTAssertGreaterThanOrEqual(a.password.count,16)
        XCTAssertNotEqual(a.serviceName,b.serviceName); XCTAssertNotEqual(a.password,b.password)
    }
    func testPairingDeviceNamePreservesWordsAndRejectsInvalidNames() throws {
        let identity=try AdbIdentity(persistent:false)
        let bytes=try identity.adbPublicKey(name:"My iPad 中文")
        let text=String(decoding:bytes.dropLast(),as:UTF8.self)
        let fields=text.split(whereSeparator:{$0 == " " || $0 == "\t" || $0 == "\n"})
        XCTAssertEqual(fields.count,2)
        XCTAssertEqual(String(fields[1]),"My_iPad_中文")
        XCTAssertThrowsError(try identity.adbPublicKey(name:" "))
        XCTAssertThrowsError(try identity.adbPublicKey(name:String(repeating:"x",count:121)))
    }

}
