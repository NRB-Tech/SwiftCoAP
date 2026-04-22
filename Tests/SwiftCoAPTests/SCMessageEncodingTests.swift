//
//  SCMessageEncodingTests.swift
//  SwiftCoAPTests
//

import XCTest
@testable import SwiftCoAP

final class SCMessageEncodingTests: XCTestCase {
    func testRoundTripConfirmableGet() throws {
        let message = SCMessage(
            code: SCCodeSample.get.codeValue(),
            type: .confirmable,
            payload: nil
        )
        message.messageId = 0xBEEF
        message.token = 0xCAFE
        if let pathData = "hello".data(using: .utf8) {
            message.addOption(SCOption.uriPath.rawValue, data: pathData)
        }
        if let queryData = "x=1".data(using: .utf8) {
            message.addOption(SCOption.uriQuery.rawValue, data: queryData)
        }

        let data = try XCTUnwrap(message.toData())
        let parsed = try XCTUnwrap(SCMessage.fromData(data))

        XCTAssertEqual(parsed.type, .confirmable)
        XCTAssertEqual(parsed.code, SCCodeSample.get.codeValue())
        XCTAssertEqual(parsed.messageId, 0xBEEF)
        XCTAssertEqual(parsed.token, 0xCAFE)
        XCTAssertEqual(parsed.completeUriPath(), "hello")
        XCTAssertEqual(parsed.uriQueryDictionary(), ["x": "1"])
    }

    func testRoundTripWithPayload() throws {
        let payload = Data(repeating: 0xAB, count: 64)
        let message = SCMessage(
            code: SCCodeSample.post.codeValue(),
            type: .nonConfirmable,
            payload: payload
        )
        message.messageId = 0x1234
        var contentFormat = SCContentFormat.json.rawValue.toByteArray()
        message.addOption(
            SCOption.contentFormat.rawValue,
            data: Data(bytes: &contentFormat, count: contentFormat.count)
        )

        let data = try XCTUnwrap(message.toData())
        let parsed = try XCTUnwrap(SCMessage.fromData(data))

        XCTAssertEqual(parsed.type, .nonConfirmable)
        XCTAssertEqual(parsed.payload, payload)
        XCTAssertEqual(parsed.inferredContentFormat(), .json)
    }

    func testPathAndQueryParsing() throws {
        let result = try XCTUnwrap(
            SCMessage.getPathAndQueryDataArrayFromUriString("foo/bar/baz?a=1&b=2")
        )
        XCTAssertEqual(result.pathDataArray.count, 3)
        XCTAssertEqual(result.queryDataArray.count, 2)
        XCTAssertEqual(String(data: result.pathDataArray[0], encoding: .utf8), "foo")
        XCTAssertEqual(String(data: result.queryDataArray[1], encoding: .utf8), "b=2")
    }

    func testRejectsTooShortData() {
        XCTAssertNil(SCMessage.fromData(Data([0x40])))
    }
}
