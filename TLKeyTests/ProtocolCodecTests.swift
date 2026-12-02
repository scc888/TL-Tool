import XCTest
@testable import TLKey

final class ProtocolCodecTests: XCTestCase {
    private let syntheticKey = "00112233445566778899AABBCCDDEEFF"

    // MARK: - 85 帧 Golden 测试向量（对齐安卓 Protocol85Test）

    func testProtocol85GoldenVectors() throws {
        let proto = try Protocol85(aesKeyHex: syntheticKey)
        let cred = BleCredential(password: "123456789", uid: "12345")

        XCTAssertEqual(
            HexCodec.encode(try proto.buildTokenRequest()),
            "555C8BE1FF98A171D2BF19178F9832E0"
        )

        let loginCipher = try XCTUnwrap(try proto.buildLogin(token: "AABBCCDD", credential: cred))
        XCTAssertEqual(
            try AES128ECB.decryptHex(keyHex: syntheticKey, cipherData: loginCipher),
            "850A4A11075BCD1500003039AABBCCDD"
        )
        XCTAssertEqual(
            HexCodec.encode(loginCipher),
            "D3297B0D05E7B6E9309B11AAFE541FA6"
        )

        let unlockCipher = try proto.buildCommand(action: .unlock, token: "AABBCCDD")
        XCTAssertEqual(
            HexCodec.encode(unlockCipher),
            "8ADE72D615F4EC1DF7C250D468B75FED"
        )

        let tokenFrame = try AES128ECB.encryptHex(keyHex: syntheticKey, plainHex: "85000000112233445566778899AABBCC")
        XCTAssertEqual(try proto.parseIncoming(data: tokenFrame), .token("11223344"))

        let authOkFrame = try AES128ECB.encryptHex(keyHex: syntheticKey, plainHex: "8503B511010000000000000000000000")
        XCTAssertEqual(try proto.parseIncoming(data: authOkFrame), .authSuccess)

        let unlockAckFrame = try AES128ECB.encryptHex(keyHex: syntheticKey, plainHex: "8503B521010000000000000000000000")
        if case .ack(let action, let ok, _) = try proto.parseIncoming(data: unlockAckFrame) {
            XCTAssertEqual(action, .unlock)
            XCTAssertTrue(ok)
        } else {
            XCTFail("未能解析 85 帧开锁 ACK")
        }
    }

    // MARK: - 78 帧 Golden 测试向量（对齐安卓 Protocol78Test）

    func testProtocol78GoldenVectors() throws {
        let proto = try Protocol78(aesKeyHex: syntheticKey)

        XCTAssertEqual(
            HexCodec.encode(try proto.buildTokenRequest()),
            "82F9B5794443E0B28E53DD9751D701E0"
        )

        let unlockCipher = try proto.buildCommand(action: .unlock, token: "AABBCCDD")
        XCTAssertEqual(
            HexCodec.encode(unlockCipher),
            "1299DC7940917C2655D5528844A2489B"
        )

        // 验证 07FF0B02 断电成功优先于 07FF 失败前缀
        let powerOffOk = try AES128ECB.encryptHex(keyHex: syntheticKey, plainHex: "07FF0B02000000000000000000000000")
        if case .ack(let action, let ok, _) = try proto.parseIncoming(data: powerOffOk) {
            XCTAssertEqual(action, .powerOff)
            XCTAssertTrue(ok)
        } else {
            XCTFail("未能正确解析 78 帧断电成功 ACK")
        }
    }

    // MARK: - QGJ 帧测试向量（对齐安卓 QgjCodecTest）

    func testQgjCodecVectors() throws {
        let v1LoginFrame = QgjCodec.frame(variant: .v1, commandId: QgjCodec.cmdV1Login, payload: Data())
        XCTAssertEqual([UInt8](v1LoginFrame), [0xA5, 0x00, 0x00, 0x06, 0x10, 0x02])

        let v2LoginFrame = QgjCodec.frame(
            variant: .v2,
            commandId: QgjCodec.cmdV2Login,
            payload: Data([0x00, 0x00, 0x30, 0x39])
        )
        XCTAssertEqual([UInt8](v2LoginFrame), [0xA7, 0x00, 0x00, 0x06, 0x10, 0x01, 0x00, 0x00, 0x30, 0x39])

        let parsed = try XCTUnwrap(QgjCodec.parse(v2LoginFrame))
        XCTAssertEqual(parsed.variant, .v2)
        XCTAssertEqual(parsed.commandId, QgjCodec.cmdV2Login)
        XCTAssertEqual([UInt8](parsed.payload), [0x00, 0x00, 0x30, 0x39])
        XCTAssertNil(parsed.errorCode)

        // 验证 32 位无符号大密码位截断一致
        let maxU32Payload = try QgjCodec.loginPayload(password: "4294967295", uid: "0", variant: .v1)
        XCTAssertEqual([UInt8](maxU32Payload), [0xFF, 0xFF, 0xFF, 0xFF])

        // 验证广播 ManufacturerData 提取身份 MAC
        let mfg8 = Data([0x80, 0x00, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        XCTAssertTrue(QgjCodec.extractIdentityMacCandidates(manufacturerData: mfg8).contains("AABBCCDDEEFF"))
    }

    func testBuiltInProtocolKeysReadyOutOfBox() throws {
        let supportedTypes = [1, 2, 3, 8, 10, 14, 283, 401, 928, 1501, 1601, 1701, 2103, 2201]
        for modelType in supportedTypes {
            XCTAssertNoThrow(try ProtocolSelector.create(for: modelType), "modelType=\(modelType) 应已内置有效密钥并可直接实例化")
        }
    }
}
