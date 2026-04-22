//
//  SCMessage.swift
//  SwiftCoAP
//
//  Created by Wojtek Kordylewski on 22.04.15.
//  Copyright (c) 2015 Wojtek Kordylewski. All rights reserved.
//

import Foundation

// MARK: - SCType

public enum SCType: Int, Sendable {
    case confirmable
    case nonConfirmable
    case acknowledgement
    case reset

    public func shortString() -> String {
        switch self {
        case .confirmable: return "CON"
        case .nonConfirmable: return "NON"
        case .acknowledgement: return "ACK"
        case .reset: return "RST"
        }
    }

    public func longString() -> String {
        switch self {
        case .confirmable: return "Confirmable"
        case .nonConfirmable: return "Non Confirmable"
        case .acknowledgement: return "Acknowledgement"
        case .reset: return "Reset"
        }
    }

    public static func fromShortString(_ string: String) -> SCType? {
        switch string.uppercased() {
        case "CON": return .confirmable
        case "NON": return .nonConfirmable
        case "ACK": return .acknowledgement
        case "RST": return .reset
        default: return nil
        }
    }
}

// MARK: - SCOption

public enum SCOption: Int, Sendable {
    case ifMatch = 1
    case uriHost = 3
    case etag = 4
    case ifNoneMatch = 5
    case observe = 6
    case uriPort = 7
    case locationPath = 8
    case uriPath = 11
    case contentFormat = 12
    case maxAge = 14
    case uriQuery = 15
    case accept = 17
    case locationQuery = 20
    case block2 = 23
    case block1 = 27
    case size2 = 28
    case proxyUri = 35
    case proxyScheme = 39
    case size1 = 60

    public static let allValues: [SCOption] = [
        .ifMatch, .uriHost, .etag, .ifNoneMatch, .observe, .uriPort, .locationPath,
        .uriPath, .contentFormat, .maxAge, .uriQuery, .accept, .locationQuery, .block2,
        .block1, .size2, .proxyUri, .proxyScheme, .size1
    ]

    public enum Format: Int, Sendable {
        case empty, opaque, uInt, string
    }

    public func toString() -> String {
        switch self {
        case .ifMatch: return "If_Match"
        case .uriHost: return "URI_Host"
        case .etag: return "ETAG"
        case .ifNoneMatch: return "If_None_Match"
        case .observe: return "Observe"
        case .uriPort: return "URI_Port"
        case .locationPath: return "Location_Path"
        case .uriPath: return "URI_Path"
        case .contentFormat: return "Content_Format"
        case .maxAge: return "Max_Age"
        case .uriQuery: return "URI_Query"
        case .accept: return "Accept"
        case .locationQuery: return "Location_Query"
        case .block2: return "Block2"
        case .block1: return "Block1"
        case .size2: return "Size2"
        case .proxyUri: return "Proxy_URI"
        case .proxyScheme: return "Proxy_Scheme"
        case .size1: return "Size1"
        }
    }

    public static func isNumberCritical(_ optionNo: Int) -> Bool { optionNo % 2 == 1 }
    public func isCritical() -> Bool { SCOption.isNumberCritical(rawValue) }

    public static func isNumberUnsafe(_ optionNo: Int) -> Bool { optionNo & 0b10 == 0b10 }
    public func isUnsafe() -> Bool { SCOption.isNumberUnsafe(rawValue) }

    public static func isNumberNoCacheKey(_ optionNo: Int) -> Bool { optionNo & 0b11110 == 0b11100 }
    public func isNoCacheKey() -> Bool { SCOption.isNumberNoCacheKey(rawValue) }

    public static func isNumberRepeatable(_ optionNo: Int) -> Bool {
        switch optionNo {
        case SCOption.ifMatch.rawValue,
             SCOption.etag.rawValue,
             SCOption.locationPath.rawValue,
             SCOption.uriPath.rawValue,
             SCOption.uriQuery.rawValue,
             SCOption.locationQuery.rawValue:
            return true
        default:
            return false
        }
    }

    public func isRepeatable() -> Bool { SCOption.isNumberRepeatable(rawValue) }

    public func format() -> Format {
        switch self {
        case .ifNoneMatch: return .empty
        case .ifMatch, .etag: return .opaque
        case .uriHost, .locationPath, .uriPath, .uriQuery, .locationQuery, .proxyUri, .proxyScheme:
            return .string
        default:
            return .uInt
        }
    }

    public func dataForValueString(_ valueString: String) -> Data? {
        SCOption.dataForOptionValueString(valueString, format: format())
    }

    public static func dataForOptionValueString(_ valueString: String, format: Format) -> Data? {
        switch format {
        case .empty:
            return nil
        case .opaque:
            return Data.fromOpaqueString(valueString)
        case .string:
            return valueString.data(using: .utf8)
        case .uInt:
            if let number = UInt(valueString) {
                var byteArray = number.toByteArray()
                return Data(bytes: &byteArray, count: byteArray.count)
            }
            return nil
        }
    }

    public func displayStringForData(_ data: Data?) -> String {
        SCOption.displayStringForFormat(format(), data: data)
    }

    public static func displayStringForFormat(_ format: Format, data: Data?) -> String {
        switch format {
        case .empty:
            return "< Empty >"
        case .opaque:
            if let valueData = data {
                return String.toHexFromData(valueData)
            }
            return "0x0"
        case .uInt:
            if let valueData = data {
                return String(UInt.fromData(valueData))
            }
            return "0"
        case .string:
            if let valueData = data,
               let string = String(data: valueData, encoding: .utf8) {
                return string
            }
            return "<<Format Error>>"
        }
    }
}

// MARK: - SCCodeSample

public enum SCCodeSample: Int, Sendable {
    case empty = 0
    case get = 1
    case post = 2
    case put = 3
    case delete = 4
    case created = 65
    case deleted = 66
    case valid = 67
    case changed = 68
    case content = 69
    case `continue` = 95
    case badRequest = 128
    case unauthorized = 129
    case badOption = 130
    case forbidden = 131
    case notFound = 132
    case methodNotAllowed = 133
    case notAcceptable = 134
    case requestEntityIncomplete = 136
    case preconditionFailed = 140
    case requestEntityTooLarge = 141
    case unsupportedContentFormat = 143
    case internalServerError = 160
    case notImplemented = 161
    case badGateway = 162
    case serviceUnavailable = 163
    case gatewayTimeout = 164
    case proxyingNotSupported = 165

    public func codeValue() -> SCCodeValue {
        SCCodeValue.fromCodeSample(self)
    }

    public func toString() -> String {
        switch self {
        case .empty: return "Empty"
        case .get: return "Get"
        case .post: return "Post"
        case .put: return "Put"
        case .delete: return "Delete"
        case .created: return "Created"
        case .deleted: return "Deleted"
        case .valid: return "Valid"
        case .changed: return "Changed"
        case .content: return "Content"
        case .continue: return "Continue"
        case .badRequest: return "Bad Request"
        case .unauthorized: return "Unauthorized"
        case .badOption: return "Bad Option"
        case .forbidden: return "Forbidden"
        case .notFound: return "Not Found"
        case .methodNotAllowed: return "Method Not Allowed"
        case .notAcceptable: return "Not Acceptable"
        case .requestEntityIncomplete: return "Request Entity Incomplete"
        case .preconditionFailed: return "Precondition Failed"
        case .requestEntityTooLarge: return "Request Entity Too Large"
        case .unsupportedContentFormat: return "Unsupported Content Format"
        case .internalServerError: return "Internal Server Error"
        case .notImplemented: return "Not Implemented"
        case .badGateway: return "Bad Gateway"
        case .serviceUnavailable: return "Service Unavailable"
        case .gatewayTimeout: return "Gateway Timeout"
        case .proxyingNotSupported: return "Proxying Not Supported"
        }
    }

    public static func stringFromCodeValue(_ codeValue: SCCodeValue) -> String? {
        codeValue.toCodeSample()?.toString()
    }
}

// MARK: - SCContentFormat

public enum SCContentFormat: UInt, Sendable {
    case plain = 0
    case linkFormat = 40
    case xml = 41
    case octetStream = 42
    case exi = 47
    case json = 50
    case cbor = 60

    public func needsStringUTF8Conversion() -> Bool {
        switch self {
        case .octetStream, .exi, .cbor: return false
        default: return true
        }
    }

    public func toString() -> String {
        switch self {
        case .plain: return "Plain"
        case .linkFormat: return "Link Format"
        case .xml: return "XML"
        case .octetStream: return "Octet Stream"
        case .exi: return "EXI"
        case .json: return "JSON"
        case .cbor: return "CBOR"
        }
    }
}

// MARK: - SCCodeValue

public struct SCCodeValue: Equatable, Hashable, Sendable {
    public let classValue: UInt8
    public let detailValue: UInt8

    public init(rawValue: UInt8) {
        self.classValue = rawValue >> 5
        self.detailValue = rawValue & 0b00011111
    }

    /// - Parameters:
    ///   - classValue: Must not be larger than 7.
    ///   - detailValue: Must not be larger than 31.
    public init?(classValue: UInt8, detailValue: UInt8) {
        guard classValue <= 0b111, detailValue <= 0b11111 else { return nil }
        self.classValue = classValue
        self.detailValue = detailValue
    }

    public func toRawValue() -> UInt8 {
        (classValue << 5) + detailValue
    }

    public func toCodeSample() -> SCCodeSample? {
        SCCodeSample(rawValue: Int(toRawValue()))
    }

    public static func fromCodeSample(_ code: SCCodeSample) -> SCCodeValue {
        SCCodeValue(rawValue: UInt8(code.rawValue))
    }

    public func toString() -> String {
        String(format: "%i.%02d", classValue, detailValue)
    }

    public func requestString() -> String? {
        switch self {
        case SCCodeValue(classValue: 0, detailValue: 1)!: return "GET"
        case SCCodeValue(classValue: 0, detailValue: 2)!: return "POST"
        case SCCodeValue(classValue: 0, detailValue: 3)!: return "PUT"
        case SCCodeValue(classValue: 0, detailValue: 4)!: return "DELETE"
        default: return nil
        }
    }
}

// MARK: - Extensions on primitive types

public extension UInt {
    func toByteArray() -> [UInt8] {
        let byteLength = UInt(ceil(log2(Double(self + 1)) / 8))
        var byteArray: [UInt8] = []
        for i: UInt in 0 ..< byteLength {
            byteArray.append(UInt8(((self) >> ((byteLength - i - 1) * 8)) & 0xFF))
        }
        return byteArray
    }

    static func fromData(_ data: Data) -> UInt {
        let bytes = [UInt8](data)
        var actualValue: UInt = 0
        for i in 0 ..< bytes.count {
            actualValue += UInt(bytes[i]) << ((UInt(bytes.count) - UInt(i + 1)) * 8)
        }
        return actualValue
    }
}

public extension String {
    static func toHexFromData(_ data: Data) -> String {
        "0x" + data.map { String(format: "%02x", $0) }.joined()
    }
}

public extension Data {
    static func fromOpaqueString(_ string: String) -> Data? {
        let comps = string.components(separatedBy: "x")
        if let lastString = comps.last,
           let number = UInt(lastString, radix: 16),
           comps.count <= 2 {
            var byteArray = number.toByteArray()
            return Data(bytes: &byteArray, count: byteArray.count)
        }
        return nil
    }
}

// MARK: - SCAllowedRoute

public enum SCAllowedRoute: UInt, Sendable {
    case get = 0b0001
    case post = 0b0010
    case put = 0b0100
    case delete = 0b1000

    public init?(codeValue: SCCodeValue) {
        switch codeValue {
        case SCCodeValue(classValue: 0, detailValue: 1)!: self = .get
        case SCCodeValue(classValue: 0, detailValue: 2)!: self = .post
        case SCCodeValue(classValue: 0, detailValue: 3)!: self = .put
        case SCCodeValue(classValue: 0, detailValue: 4)!: self = .delete
        default: return nil
        }
    }
}

// MARK: - SCResourceModel (used by SCServer)

open class SCResourceModel: NSObject, @unchecked Sendable {
    public let name: String
    public let allowedRoutes: UInt
    public var maxAgeValue: UInt?
    public fileprivate(set) var etag: Data?
    public var dataRepresentation: Data? {
        didSet {
            if var hashInt = dataRepresentation?.hashValue {
                etag = Data(bytes: &hashInt, count: MemoryLayout<Int>.size)
            } else {
                etag = nil
            }
        }
    }
    public var observable = false

    public init(name: String, allowedRoutes: UInt) {
        self.name = name
        self.allowedRoutes = allowedRoutes
    }

    open func willHandleDataAsynchronouslyForRoute(
        _ route: SCAllowedRoute,
        queryDictionary: [String: String],
        options: [Int: [Data]],
        originalMessage: SCMessage
    ) -> Bool { false }

    open func dataForGet(
        queryDictionary: [String: String],
        options: [Int: [Data]]
    ) -> (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?)? { nil }

    open func dataForPost(
        queryDictionary: [String: String],
        options: [Int: [Data]],
        requestData: Data?
    ) -> (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?, locationUri: String?)? { nil }

    open func dataForPut(
        queryDictionary: [String: String],
        options: [Int: [Data]],
        requestData: Data?
    ) -> (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?, locationUri: String?)? { nil }

    open func dataForDelete(
        queryDictionary: [String: String],
        options: [Int: [Data]]
    ) -> (statusCode: SCCodeValue, payloadData: Data?, contentFormat: SCContentFormat?)? { nil }
}

// MARK: - SCMessage

public final class SCMessage: NSObject, @unchecked Sendable {
    // MARK: Constants

    public static let kCoapVersion = 0b01
    public static let kProxyCoAPTypeKey = "COAP_TYPE"

    public static let kCoapErrorDomain = "SwiftCoapErrorDomain"
    public static let kAckTimeout = 2.0
    public static let kAckRandomFactor = 1.5
    public static let kMaxRetransmit = 4
    public static let kMaxTransmitWait = 93.0

    public let kDefaultMaxAgeValue: UInt = 60
    public let kOptionOneByteExtraValue: UInt8 = 13
    public let kOptionTwoBytesExtraValue: UInt8 = 14

    // MARK: Public Properties

    public var code: SCCodeValue = SCCodeValue(classValue: 0, detailValue: 0)!
    public var type: SCType = .confirmable
    public var payload: Data?
    public lazy var options = [Int: [Data]]()

    public var blockBody: Data?
    public var hostName: String?
    public var port: UInt16?
    public var resourceForConfirmableResponse: SCResourceModel?
    public var messageId: UInt16 = 0
    public var token: UInt64 = 0
    public var timeStamp: Date?

    // MARK: Initializers

    public override init() {
        super.init()
    }

    public convenience init(code: SCCodeValue, type: SCType, payload: Data?) {
        self.init()
        self.code = code
        self.type = type
        self.payload = payload
    }

    // MARK: Caching helpers

    public func equalForCachingWithMessage(_ message: SCMessage) -> Bool {
        guard code == message.code, hostName == message.hostName, port == message.port else {
            return false
        }
        let firstSet = Set(options.keys)
        let secondSet = Set(message.options.keys)
        let exOr = firstSet.symmetricDifference(secondSet)

        for optNo in exOr where !SCOption.isNumberNoCacheKey(optNo) {
            return false
        }

        let interSect = firstSet.intersection(secondSet)
        for optNo in interSect where !SCOption.isNumberNoCacheKey(optNo)
        && !SCMessage.compareOptionValueArrays(options[optNo]!, second: message.options[optNo]!) {
            return false
        }
        return true
    }

    public static func compareOptionValueArrays(_ first: [Data], second: [Data]) -> Bool {
        guard first.count == second.count else { return false }
        for i in 0 ..< first.count where first[i] != second[i] {
            return false
        }
        return true
    }

    public static func copyFromMessage(_ message: SCMessage) -> SCMessage {
        let copy = SCMessage(code: message.code, type: message.type, payload: message.payload)
        copy.options = message.options
        copy.hostName = message.hostName
        copy.port = message.port
        copy.messageId = message.messageId
        copy.token = message.token
        copy.timeStamp = message.timeStamp
        return copy
    }

    public func isFresh() -> Bool {
        func validateMaxAge(_ value: UInt) -> Bool {
            if let tStamp = timeStamp {
                let expirationDate = tStamp.addingTimeInterval(Double(value))
                return Date().compare(expirationDate) != .orderedDescending
            }
            return false
        }

        if let maxAgeValues = options[SCOption.maxAge.rawValue], let firstData = maxAgeValues.first {
            return validateMaxAge(UInt.fromData(firstData))
        }
        return validateMaxAge(kDefaultMaxAgeValue)
    }

    public func addOption(_ option: Int, data: Data) {
        if var currentOptionValue = options[option] {
            currentOptionValue.append(data)
            options[option] = currentOptionValue
        } else {
            options[option] = [data]
        }
    }

    // MARK: Serialization

    public func toData() -> Data? {
        var resultData = Data()

        let tokenLength = Int(ceil(log2(Double(token + 1)) / 8))
        if tokenLength > 8 { return nil }

        let codeRawValue = code.toRawValue()
        let firstByte = UInt8((SCMessage.kCoapVersion << 6) | (type.rawValue << 4) | tokenLength)
        let header: [UInt8] = [
            firstByte,
            codeRawValue,
            UInt8(messageId >> 8),
            UInt8(messageId & 0xFF)
        ]
        resultData.append(contentsOf: header)

        if tokenLength > 0 {
            for i in 0 ..< tokenLength {
                resultData.append(UInt8((token >> UInt64((tokenLength - i - 1) * 8)) & 0xFF))
            }
        }

        let sortedOptions = options.sorted { $0.0 < $1.0 }

        var previousDelta = 0
        for (key, valueArray) in sortedOptions {
            for value in valueArray {
                let optionDelta = key - previousDelta
                previousDelta += optionDelta

                var optionFirstByte: UInt8
                var extendedDelta: Data?
                var extendedLength: Data?

                if optionDelta >= Int(kOptionTwoBytesExtraValue) + 0xFF {
                    optionFirstByte = kOptionTwoBytesExtraValue << 4
                    let extendedDeltaValue = UInt16(optionDelta) - (UInt16(kOptionTwoBytesExtraValue) + 0xFF)
                    extendedDelta = Data([UInt8(extendedDeltaValue >> 8), UInt8(extendedDeltaValue & 0xFF)])
                } else if optionDelta >= Int(kOptionOneByteExtraValue) {
                    optionFirstByte = kOptionOneByteExtraValue << 4
                    let extendedDeltaValue = UInt8(optionDelta) - kOptionOneByteExtraValue
                    extendedDelta = Data([extendedDeltaValue])
                } else {
                    optionFirstByte = UInt8(optionDelta) << 4
                }

                if value.count >= Int(kOptionTwoBytesExtraValue) + 0xFF {
                    optionFirstByte += kOptionTwoBytesExtraValue
                    let extendedLengthValue = UInt16(value.count) - (UInt16(kOptionTwoBytesExtraValue) + 0xFF)
                    extendedLength = Data([UInt8(extendedLengthValue >> 8), UInt8(extendedLengthValue & 0xFF)])
                } else if value.count >= Int(kOptionOneByteExtraValue) {
                    optionFirstByte += kOptionOneByteExtraValue
                    let extendedLengthValue = UInt8(value.count) - kOptionOneByteExtraValue
                    extendedLength = Data([extendedLengthValue])
                } else {
                    optionFirstByte += UInt8(value.count)
                }

                resultData.append(optionFirstByte)
                if let extDelta = extendedDelta { resultData.append(extDelta) }
                if let extLength = extendedLength { resultData.append(extLength) }
                resultData.append(value)
            }
        }

        if let p = payload {
            resultData.append(0xFF)
            resultData.append(p)
        }
        return resultData
    }

    public static func fromData(_ data: Data) -> SCMessage? {
        guard data.count >= 4 else { return nil }

        var parserIndex = 4
        let headerBytes = [UInt8](data.prefix(4))

        var firstByte = headerBytes[0]
        let tokenLength = Int(firstByte) & 0xF
        firstByte >>= 4
        let typeValue = Int(firstByte) & 0b11
        let type = SCType(rawValue: typeValue)
        firstByte >>= 2
        guard tokenLength <= 8, let messageType = type, firstByte == UInt8(kCoapVersion) else {
            return nil
        }

        let message = SCMessage()
        message.type = messageType
        message.code = SCCodeValue(rawValue: headerBytes[1])
        message.messageId = (UInt16(headerBytes[2]) << 8) + UInt16(headerBytes[3])

        if tokenLength > 0 {
            let tokenBytes = [UInt8](data[4 ..< (4 + tokenLength)])
            for i in 0 ..< tokenBytes.count {
                message.token += UInt64(tokenBytes[i]) << ((UInt64(tokenBytes.count) - UInt64(i + 1)) * 8)
            }
        }
        parserIndex += tokenLength

        var currentOptDelta = 0
        while parserIndex < data.count {
            var nextByte = data[parserIndex]
            parserIndex += 1

            if nextByte == 0xFF {
                message.payload = data.subdata(in: parserIndex ..< data.count)
                break
            }

            let optLength = nextByte & 0xF
            nextByte >>= 4
            if nextByte == 0xF || optLength == 0xF { return nil }

            var finalDelta = 0
            switch nextByte {
            case 13:
                guard parserIndex < data.count else { return nil }
                finalDelta = Int(data[parserIndex]) + 13
                parserIndex += 1
            case 14:
                guard parserIndex + 1 < data.count else { return nil }
                finalDelta = (Int(data[parserIndex]) << 8) + Int(data[parserIndex + 1]) + (14 + 0xFF)
                parserIndex += 2
            default:
                finalDelta = Int(nextByte)
            }
            finalDelta += currentOptDelta
            currentOptDelta = finalDelta

            var finalLength = 0
            switch optLength {
            case 13:
                guard parserIndex < data.count else { return nil }
                finalLength = Int(data[parserIndex]) + 13
                parserIndex += 1
            case 14:
                guard parserIndex + 1 < data.count else { return nil }
                finalLength = (Int(data[parserIndex]) << 8) + Int(data[parserIndex + 1]) + (14 + 0xFF)
                parserIndex += 2
            default:
                finalLength = Int(optLength)
            }

            var optValue = Data()
            if finalLength > 0 {
                guard parserIndex + finalLength <= data.count else { return nil }
                optValue = data.subdata(in: parserIndex ..< parserIndex + finalLength)
                parserIndex += finalLength
            }
            message.addOption(finalDelta, data: optValue)
        }

        return message
    }

    // MARK: HTTP proxying helpers

    public func toHttpUrlRequest() -> URLRequest {
        var urlRequest = URLRequest(url: URL(string: "http://localhost")!)
        if code != SCCodeSample.get.codeValue() {
            urlRequest.httpMethod = code.requestString()
        }
        for (key, valueArray) in options {
            for value in valueArray {
                if let option = SCOption(rawValue: key) {
                    urlRequest.addValue(
                        option.displayStringForData(value),
                        forHTTPHeaderField: option.toString().uppercased()
                    )
                }
            }
        }
        urlRequest.httpBody = payload
        return urlRequest
    }

    public static func fromHttpUrlResponse(_ urlResponse: HTTPURLResponse, data: Data?) -> SCMessage {
        let message = SCMessage()
        message.payload = data
        message.code = SCCodeValue(rawValue: UInt8(urlResponse.statusCode & 0xff))
        if let typeString = urlResponse.allHeaderFields[SCMessage.kProxyCoAPTypeKey] as? String,
           let type = SCType.fromShortString(typeString) {
            message.type = type
        } else {
            message.type = .acknowledgement
        }

        for opt in SCOption.allValues {
            if let optValue = urlResponse.allHeaderFields["HTTP_\(opt.toString().uppercased())"] as? String {
                let optValueData = opt.dataForValueString(optValue) ?? Data()
                message.options[opt.rawValue] = [optValueData]
            }
        }
        return message
    }

    // MARK: Convenience accessors

    public func completeUriPath() -> String {
        var finalPathString = ""
        if let pathDataArray = options[SCOption.uriPath.rawValue] {
            for i in 0 ..< pathDataArray.count {
                if let pathString = String(data: pathDataArray[i], encoding: .utf8) {
                    if i > 0 { finalPathString += "/" }
                    finalPathString += pathString
                }
            }
        }
        return finalPathString
    }

    public func uriQueryDictionary() -> [String: String] {
        var resultDict: [String: String] = [:]
        if let queryDataArray = options[SCOption.uriQuery.rawValue] {
            for queryData in queryDataArray {
                if let queryString = String(data: queryData, encoding: .utf8) {
                    let splitArray = queryString.components(separatedBy: "=")
                    if splitArray.count == 2 {
                        resultDict[splitArray.first!] = splitArray.last!
                    }
                }
            }
        }
        return resultDict
    }

    public static func getPathAndQueryDataArrayFromUriString(
        _ uriString: String
    ) -> (pathDataArray: [Data], queryDataArray: [Data])? {
        func dataArrayFromString(_ string: String?, withSeparator separator: String) -> [Data] {
            guard let s = string else { return [] }
            return s.components(separatedBy: separator).compactMap { $0.data(using: .utf8) }
        }

        let splitArray = uriString.components(separatedBy: "?")
        guard splitArray.count <= 2 else { return nil }
        let resultPathDataArray = dataArrayFromString(splitArray.first, withSeparator: "/")
        let resultQueryDataArray = splitArray.count == 2
            ? dataArrayFromString(splitArray.last, withSeparator: "&")
            : []
        return (resultPathDataArray, resultQueryDataArray)
    }

    public func inferredContentFormat() -> SCContentFormat {
        guard let array = options[SCOption.contentFormat.rawValue],
              let contentFormatData = array.first,
              let contentFormat = SCContentFormat(rawValue: UInt.fromData(contentFormatData)) else {
            return .plain
        }
        return contentFormat
    }

    public func payloadRepresentationString() -> String {
        guard let payloadData = payload else { return "" }
        return SCMessage.payloadRepresentationStringForData(payloadData, contentFormat: inferredContentFormat())
    }

    public static func payloadRepresentationStringForData(
        _ data: Data,
        contentFormat: SCContentFormat
    ) -> String {
        if contentFormat.needsStringUTF8Conversion() {
            return String(data: data, encoding: .utf8) ?? "Format Error"
        }
        return String.toHexFromData(data)
    }
}
